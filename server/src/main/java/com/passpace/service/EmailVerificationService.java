package com.passpace.service;

import com.passpace.error.ErrorCode;
import com.passpace.error.exception.UserException;
import lombok.extern.slf4j.Slf4j;
import org.springframework.beans.factory.ObjectProvider;
import org.springframework.beans.factory.annotation.Autowired;
import org.springframework.beans.factory.annotation.Value;
import org.springframework.mail.SimpleMailMessage;
import org.springframework.mail.javamail.JavaMailSender;
import org.springframework.stereotype.Service;

import java.security.SecureRandom;
import java.time.Clock;
import java.time.Duration;
import java.time.Instant;
import java.time.LocalDate;
import java.time.ZoneId;
import java.util.Locale;
import java.util.Map;
import java.util.UUID;
import java.util.concurrent.ConcurrentHashMap;

/**
 * [용성 · 12-06] 회원가입 이메일 인증 (6자리 코드 메일 → 코드 확인 → 가입 때 인증 토큰 확인).
 *
 *  - 확인하는 것: 가입하는 사람이 그 메일함을 실제로 쓰는지(소유 확인). 실명 확인은 하지 않는다.
 *  - 저장: 서버 메모리만 쓴다 (DB 표 변경 없음). 서버를 재시작하면 진행 중인 인증은 처음부터 다시 한다.
 *  - 규칙: 코드 5분 유효 · 5번 틀리면 무효 · 60초 안 재발송 금지 · 같은 이메일 하루 10번까지 · 인증 토큰 30분 유효(한 번 쓰면 폐기)
 *  - 꺼짐(passpace.auth.email-verify=false, 기본값): 인증 없이 가입된다 (도커 서버·시연 zip 용).
 */
@Slf4j
@Service
public class EmailVerificationService {

    /** 메일 보내기 (테스트에서는 가짜로 바꾼다) */
    public interface MailGateway {
        void send(String to, String subject, String body);
    }

    static final Duration CODE_TTL = Duration.ofMinutes(5);
    static final Duration TOKEN_TTL = Duration.ofMinutes(30);
    static final Duration RESEND_AFTER = Duration.ofSeconds(60);
    static final int MAX_ATTEMPTS = 5;
    static final int DAILY_LIMIT = 10;
    private static final ZoneId SEOUL = ZoneId.of("Asia/Seoul");

    public record SendResult(String email, boolean required, long expiresInSeconds, long resendAfterSeconds) {
    }

    public record VerifyResult(String email, boolean verified, String emailVerifyToken, long expiresInSeconds) {
    }

    private record CodeEntry(String code, Instant expiresAt, Instant sentAt, int attempts) {
    }

    private record TokenEntry(String email, Instant expiresAt) {
    }

    private record Daily(LocalDate day, int count) {
    }

    private final boolean enabled;
    private final MailGateway mail;
    private final Clock clock;
    private final SecureRandom random = new SecureRandom();
    private final Map<String, CodeEntry> codes = new ConcurrentHashMap<>();
    private final Map<String, TokenEntry> tokens = new ConcurrentHashMap<>();
    private final Map<String, Daily> daily = new ConcurrentHashMap<>();

    @Autowired
    public EmailVerificationService(@Value("${passpace.auth.email-verify:false}") boolean enabled,
                                    ObjectProvider<JavaMailSender> mailSender,
                                    @Value("${spring.mail.username:}") String from) {
        this(enabled, springMail(mailSender.getIfAvailable(), from), Clock.systemUTC());
        if (enabled) {
            log.info("이메일 인증 켜짐 (메일 발송 {})", this.mail == null ? "설정 없음 → 코드 발송 실패" : "준비됨");
        }
    }

    /** 테스트용 (메일·시계를 바꿔 끼운다) */
    public EmailVerificationService(boolean enabled, MailGateway mail, Clock clock) {
        this.enabled = enabled;
        this.mail = mail;
        this.clock = clock;
    }

    private static MailGateway springMail(JavaMailSender sender, String from) {
        if (sender == null) return null;
        return (to, subject, body) -> {
            SimpleMailMessage m = new SimpleMailMessage();
            if (from != null && !from.isBlank()) m.setFrom(from);
            m.setTo(to);
            m.setSubject(subject);
            m.setText(body);
            sender.send(m);
        };
    }

    public boolean isEnabled() {
        return enabled;
    }

    static String key(String email) {
        return email == null ? "" : email.strip().toLowerCase(Locale.ROOT);
    }

    /** 인증코드 메일 보내기. 꺼져 있으면 보내지 않고 required=false */
    public SendResult sendCode(String email) {
        String k = key(email);
        if (!enabled) return new SendResult(k, false, 0, 0);
        if (mail == null) throw new UserException(ErrorCode.MAIL_UNAVAILABLE, "메일 서버 설정(spring.mail)이 없습니다.");
        Instant now = clock.instant();
        CodeEntry old = codes.get(k);
        if (old != null && old.sentAt().plus(RESEND_AFTER).isAfter(now)) {
            long wait = Duration.between(now, old.sentAt().plus(RESEND_AFTER)).toSeconds() + 1;
            throw new UserException(ErrorCode.TOO_MANY_REQUESTS, wait + "초 뒤에 다시 받을 수 있습니다.");
        }
        LocalDate today = LocalDate.ofInstant(now, SEOUL);
        Daily d = daily.get(k);
        int count = d != null && d.day().equals(today) ? d.count() : 0;
        if (count >= DAILY_LIMIT) {
            throw new UserException(ErrorCode.TOO_MANY_REQUESTS, "같은 이메일로는 하루 " + DAILY_LIMIT + "번까지 받을 수 있습니다.");
        }
        String code = String.format("%06d", random.nextInt(1_000_000));
        try {
            mail.send(email.strip(), "[PASS PACE] 이메일 인증코드",
                    "PASS PACE 회원가입 인증코드는 " + code + " 입니다.\n"
                            + "앱에 입력해 주세요. " + CODE_TTL.toMinutes() + "분 동안 유효합니다.\n\n"
                            + "본인이 요청하지 않았다면 이 메일을 무시해 주세요.");
        } catch (RuntimeException e) {
            log.warn("인증 메일 발송 실패: {}", e.getMessage());
            throw new UserException(ErrorCode.MAIL_UNAVAILABLE, "인증 메일을 보내지 못했습니다.");
        }
        codes.put(k, new CodeEntry(code, now.plus(CODE_TTL), now, 0));
        daily.put(k, new Daily(today, count + 1));
        return new SendResult(k, true, CODE_TTL.toSeconds(), RESEND_AFTER.toSeconds());
    }

    /** 코드 확인 → 맞으면 인증 토큰 발급 */
    public VerifyResult verify(String email, String code) {
        String k = key(email);
        if (!enabled) return new VerifyResult(k, true, null, 0);
        Instant now = clock.instant();
        CodeEntry e = codes.get(k);
        if (e == null || !e.expiresAt().isAfter(now) || e.attempts() >= MAX_ATTEMPTS) {
            codes.remove(k);
            throw new UserException(ErrorCode.EMAIL_CODE_EXPIRED, "인증코드를 다시 받아 주세요.");
        }
        if (code == null || !e.code().equals(code.strip())) {
            int used = e.attempts() + 1;
            if (used >= MAX_ATTEMPTS) {
                codes.remove(k);
                throw new UserException(ErrorCode.EMAIL_CODE_EXPIRED, MAX_ATTEMPTS + "번 틀려 코드가 무효가 됐습니다. 다시 받아 주세요.");
            }
            codes.put(k, new CodeEntry(e.code(), e.expiresAt(), e.sentAt(), used));
            throw new UserException(ErrorCode.EMAIL_CODE_MISMATCH, "인증코드가 맞지 않습니다. 남은 시도 " + (MAX_ATTEMPTS - used) + "회");
        }
        codes.remove(k);
        String token = UUID.randomUUID().toString().replace("-", "");
        tokens.put(token, new TokenEntry(k, now.plus(TOKEN_TTL)));
        return new VerifyResult(k, true, token, TOKEN_TTL.toSeconds());
    }

    /** 가입할 때: 토큰이 그 이메일 것이고 아직 유효한지 확인하고 폐기한다. 꺼져 있으면 통과 */
    public void consume(String email, String token) {
        if (!enabled) return;
        TokenEntry t = token == null ? null : tokens.get(token);
        if (t == null || !t.email().equals(key(email)) || !t.expiresAt().isAfter(clock.instant())) {
            throw new UserException(ErrorCode.EMAIL_NOT_VERIFIED);
        }
        tokens.remove(token);
    }
}
