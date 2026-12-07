package com.passpace.service;

import com.passpace.error.ErrorCode;
import com.passpace.error.exception.UserException;
import org.junit.jupiter.api.Test;

import java.time.Clock;
import java.time.Duration;
import java.time.Instant;
import java.time.ZoneOffset;
import java.util.ArrayList;
import java.util.List;
import java.util.regex.Matcher;
import java.util.regex.Pattern;

import static org.assertj.core.api.Assertions.assertThat;
import static org.assertj.core.api.Assertions.assertThatThrownBy;

/** [용성 · 12-06] 이메일 인증 규칙 (메일·시계는 가짜, DB·네트워크 없음) */
class EmailVerificationServiceTest {

    /** 시간을 손으로 옮기는 시계 */
    static final class MovableClock extends Clock {
        Instant now = Instant.parse("2026-12-06T03:00:00Z");

        void plus(Duration d) {
            now = now.plus(d);
        }

        @Override
        public ZoneOffset getZone() {
            return ZoneOffset.UTC;
        }

        @Override
        public Clock withZone(java.time.ZoneId zone) {
            return this;
        }

        @Override
        public Instant instant() {
            return now;
        }
    }

    final List<String[]> sent = new ArrayList<>();
    final MovableClock clock = new MovableClock();
    final EmailVerificationService svc = new EmailVerificationService(true,
            (to, subject, body) -> sent.add(new String[]{to, subject, body}), clock);

    String lastCode() {
        Matcher m = Pattern.compile("(\\d{6})").matcher(sent.get(sent.size() - 1)[2]);
        assertThat(m.find()).isTrue();
        return m.group(1);
    }

    static ErrorCode code(Throwable t) {
        return ((UserException) t).getErrorCode();
    }

    @Test
    void 코드를_보내고_맞게_입력하면_토큰을_받고_가입에_한번_쓸_수_있다() {
        var r = svc.sendCode(" Kim@Example.com ");
        assertThat(r.required()).isTrue();
        assertThat(sent.get(0)[0]).isEqualTo("Kim@Example.com");
        var v = svc.verify("kim@example.com", lastCode());
        assertThat(v.emailVerifyToken()).isNotBlank();
        svc.consume("KIM@example.com", v.emailVerifyToken());        // 대소문자·공백 차이는 같은 이메일
        assertThatThrownBy(() -> svc.consume("kim@example.com", v.emailVerifyToken()))   // 한 번 쓰면 폐기
                .satisfies(t -> assertThat(code(t)).isEqualTo(ErrorCode.EMAIL_NOT_VERIFIED));
    }

    @Test
    void 다른_이메일의_토큰이나_토큰_없이는_가입할_수_없다() {
        svc.sendCode("a@example.com");
        String token = svc.verify("a@example.com", lastCode()).emailVerifyToken();
        assertThatThrownBy(() -> svc.consume("b@example.com", token))
                .satisfies(t -> assertThat(code(t)).isEqualTo(ErrorCode.EMAIL_NOT_VERIFIED));
        assertThatThrownBy(() -> svc.consume("a@example.com", null))
                .satisfies(t -> assertThat(code(t)).isEqualTo(ErrorCode.EMAIL_NOT_VERIFIED));
    }

    @Test
    void 틀리면_남은_횟수를_알려주고_5번_틀리면_무효() {
        svc.sendCode("a@example.com");
        String right = lastCode();
        String wrong = right.equals("000000") ? "111111" : "000000";
        for (int i = 1; i <= 4; i++) {
            assertThatThrownBy(() -> svc.verify("a@example.com", wrong))
                    .satisfies(t -> assertThat(code(t)).isEqualTo(ErrorCode.EMAIL_CODE_MISMATCH));
        }
        assertThatThrownBy(() -> svc.verify("a@example.com", wrong))
                .satisfies(t -> assertThat(code(t)).isEqualTo(ErrorCode.EMAIL_CODE_EXPIRED));
        assertThatThrownBy(() -> svc.verify("a@example.com", right))     // 무효가 된 뒤에는 맞는 코드도 안 됨
                .satisfies(t -> assertThat(code(t)).isEqualTo(ErrorCode.EMAIL_CODE_EXPIRED));
    }

    @Test
    void 코드는_5분_토큰은_30분이_지나면_만료() {
        svc.sendCode("a@example.com");
        String c = lastCode();
        clock.plus(Duration.ofMinutes(5).plusSeconds(1));
        assertThatThrownBy(() -> svc.verify("a@example.com", c))
                .satisfies(t -> assertThat(code(t)).isEqualTo(ErrorCode.EMAIL_CODE_EXPIRED));

        svc.sendCode("a@example.com");
        String token = svc.verify("a@example.com", lastCode()).emailVerifyToken();
        clock.plus(Duration.ofMinutes(31));
        assertThatThrownBy(() -> svc.consume("a@example.com", token))
                .satisfies(t -> assertThat(code(t)).isEqualTo(ErrorCode.EMAIL_NOT_VERIFIED));
    }

    @Test
    void 재발송은_60초_뒤부터_하루_10번까지() {
        svc.sendCode("a@example.com");
        assertThatThrownBy(() -> svc.sendCode("a@example.com"))
                .satisfies(t -> assertThat(code(t)).isEqualTo(ErrorCode.TOO_MANY_REQUESTS));
        for (int i = 2; i <= 10; i++) {
            clock.plus(Duration.ofSeconds(61));
            svc.sendCode("a@example.com");
        }
        clock.plus(Duration.ofSeconds(61));
        assertThatThrownBy(() -> svc.sendCode("a@example.com"))
                .satisfies(t -> assertThat(code(t)).isEqualTo(ErrorCode.TOO_MANY_REQUESTS));
        assertThat(sent).hasSize(10);
    }

    @Test
    void 꺼져_있으면_메일없이_통과하고_메일설정이_없으면_503() {
        var off = new EmailVerificationService(false, null, clock);
        assertThat(off.sendCode("a@example.com").required()).isFalse();
        off.consume("a@example.com", null);

        var noMail = new EmailVerificationService(true, null, clock);
        assertThatThrownBy(() -> noMail.sendCode("a@example.com"))
                .satisfies(t -> assertThat(code(t)).isEqualTo(ErrorCode.MAIL_UNAVAILABLE));

        var broken = new EmailVerificationService(true, (to, s, b) -> { throw new IllegalStateException("smtp down"); }, clock);
        assertThatThrownBy(() -> broken.sendCode("a@example.com"))
                .satisfies(t -> assertThat(code(t)).isEqualTo(ErrorCode.MAIL_UNAVAILABLE));
    }
}
