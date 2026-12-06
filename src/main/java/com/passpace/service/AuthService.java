package com.passpace.service;

import com.passpace.constant.Role;
import com.passpace.dto.auth.FindOneUsersResponseDto;
import com.passpace.dto.auth.LoginUserRequestDto;
import com.passpace.dto.auth.LoginUserResponseDto;
import com.passpace.dto.auth.SignupRequestDto;
import com.passpace.dto.auth.SignupResponseDto;
import com.passpace.dto.user.UserViews.UserAccount;
import com.passpace.error.ErrorCode;
import com.passpace.error.exception.AuthException;
import com.passpace.error.exception.UserException;
import com.passpace.jwt.JwtPrincipal;
import com.passpace.jwt.JwtUtil;
import com.passpace.repository.UserRepository;
import lombok.RequiredArgsConstructor;
import lombok.extern.slf4j.Slf4j;
import org.springframework.security.crypto.bcrypt.BCryptPasswordEncoder;
import org.springframework.stereotype.Service;
import org.springframework.transaction.annotation.Transactional;

import java.nio.charset.StandardCharsets;

/**
 * 회원가입 · 로그인(JWT 발급) · 내 정보.  — 강의안 12주차 AuthService 와 같은 모양
 *
 * 로그인 흐름 (강의안 p.32)
 *   ① 아이디로 회원 찾기 → ② BCrypt 로 비밀번호 비교 → ③ 맞으면 JwtUtil 로 토큰 만들기
 *
 * [passpace] 예전 UserServiceImpl 의 회원가입·로그인 코드를 옮겨 왔다.
 *   (이메일 대신 아이디 로그인, 비밀번호 72바이트 제한, 비밀번호 확인 칸은 그대로)
 */
@Slf4j
@Service
@RequiredArgsConstructor
@Transactional(readOnly = true)   // 기본은 읽기 전용, 저장하는 메서드에만 @Transactional 을 다시 붙인다
public class AuthService {

    /** BCrypt 는 앞 72바이트까지만 비교한다 → 더 긴 비밀번호는 뒷부분이 무시되므로 처음부터 막는다 */
    private static final int BCRYPT_MAX_BYTES = 72;

    private final UserRepository userRepository;
    private final BCryptPasswordEncoder encoder;   // SecurityConfig 의 @Bean
    private final JwtUtil jwtUtil;

    /** [용성 · 12-06] 이메일 인증. 없으면(테스트 등) 인증 없이 가입 */
    private EmailVerificationService emailVerification;

    @org.springframework.beans.factory.annotation.Autowired(required = false)
    public void setEmailVerification(EmailVerificationService emailVerification) {
        this.emailVerification = emailVerification;
    }

    /** [용성 · 12-06] 인증코드 메일 보내기: 이미 가입된 이메일이면 보내지 않는다 */
    public EmailVerificationService.SendResult sendEmailCode(String email) {
        if (userRepository.existsByEmail(email.strip(), null)) {
            throw new UserException(ErrorCode.DUPLICATED_EMAIL);
        }
        if (emailVerification == null) return new EmailVerificationService.SendResult(email.strip(), false, 0, 0);
        return emailVerification.sendCode(email);
    }

    /** [용성 · 12-06] 인증코드 확인 → 가입에 쓸 인증 토큰 */
    public EmailVerificationService.VerifyResult verifyEmailCode(String email, String code) {
        if (emailVerification == null) return new EmailVerificationService.VerifyResult(email.strip(), true, null, 0);
        return emailVerification.verify(email, code);
    }

    /** 회원가입: 항상 일반 사용자(USER)로 만든다. 비밀번호는 BCrypt 로 바꿔 저장 */
    @Transactional
    public SignupResponseDto signup(SignupRequestDto request) {
        if (request.password().getBytes(StandardCharsets.UTF_8).length > BCRYPT_MAX_BYTES) {
            throw new UserException(ErrorCode.INVALID_REQUEST,
                    "password: 비밀번호는 72바이트 이하여야 합니다. 한글만 입력하면 최대 24자입니다.");
        }
        if (!request.password().equals(request.passwordConfirm())) {
            throw new UserException(ErrorCode.INVALID_REQUEST, "passwordConfirm: 비밀번호가 일치하지 않습니다.");
        }
        if (userRepository.existsByLoginId(request.loginId())) {
            throw new UserException(ErrorCode.DUPLICATED_LOGIN_ID);
        }
        if (userRepository.existsByEmail(request.email(), null)) {
            throw new UserException(ErrorCode.DUPLICATED_EMAIL);
        }
        // [용성 · 12-05] 닉네임도 중복 불가 (앞뒤 공백은 빼고 비교·저장)
        String nickname = request.nickname().strip();
        if (nickname.isEmpty()) {
            throw new UserException(ErrorCode.INVALID_REQUEST, "nickname: 닉네임을 입력해 주세요.");
        }
        if (userRepository.existsByNickname(nickname, null)) {
            throw new UserException(ErrorCode.DUPLICATED_NICKNAME);
        }
        // [용성 · 12-06] 이메일 인증이 켜진 서버면, 인증한 그 이메일의 토큰이어야 가입된다 (한 번 쓰면 폐기)
        if (emailVerification != null) {
            emailVerification.consume(request.email(), request.emailVerifyToken());
        }

        Long userId = userRepository.insert(
                request.loginId(),
                encoder.encode(request.password()),
                nickname,
                request.email(),
                request.majorType());
        // role 은 DB 기본값 'USER' 로 들어간다 (USERS.role) — 회원가입으로 ADMIN 을 만들 수 없다
        return new SignupResponseDto(userId);
    }

    /**
     * 로그인: 아이디로 찾고 → 비밀번호 비교 → 토큰 발급.
     * "아이디가 없음"과 "비밀번호 틀림"을 같은 오류로 응답한다 — 어떤 아이디가 가입돼 있는지 알려 주지 않으려고.
     */
    public LoginUserResponseDto login(LoginUserRequestDto request) {
        UserAccount account = userRepository.findAccountByLoginId(request.loginId()).orElse(null);
        if (account == null || !encoder.matches(request.password(), account.passwordHash())) {
            throw new AuthException(ErrorCode.FAILURE_LOGIN);
        }
        log.info("로그인 | userId={}, role={}", account.userId(), account.role());
        return createToken(account);
    }

    /**
     * 토큰 다시 만들기. 마이페이지에서 닉네임·전공을 바꾸면 토큰 안의 값도 바뀌어야 해서 쓴다.
     * (토큰은 한 번 만들면 내용을 고칠 수 없다 → 새로 발급)
     */
    public LoginUserResponseDto reissueToken(Long userId) {
        UserAccount account = userRepository.findAccountByUserId(userId)
                .orElseThrow(() -> new UserException(ErrorCode.NOT_FOUND_USER));
        return createToken(account);
    }

    /** 내 정보: 토큰의 userId 로 DB 에서 다시 읽는다 (role 은 토큰 값 사용) */
    public FindOneUsersResponseDto findOneUser(JwtPrincipal loginUser) {
        return userRepository.findProfile(loginUser.getUserId())
                .map(profile -> new FindOneUsersResponseDto(profile, loginUser.getRole()))
                .orElseThrow(() -> new UserException(ErrorCode.NOT_FOUND_USER));
    }

    private LoginUserResponseDto createToken(UserAccount account) {
        // role 칸이 비어 있으면(예전 DB) 일반 사용자로 본다
        String role = account.role() == null ? Role.USER.name() : account.role();
        JwtPrincipal principal = new JwtPrincipal(
                account.userId(), account.loginId(), account.nickname(), account.majorType(), role);
        return new LoginUserResponseDto(jwtUtil.createToken(principal), jwtUtil.getAccessTokenValidityInSeconds());
    }

    /** [동건 · 12-02] 아이디 중복 확인 결과. available = 지금 가입에 쓸 수 있는가 */
    public record LoginIdCheck(String loginId, boolean available, String message) {
    }

    private static final java.util.regex.Pattern LOGIN_ID = java.util.regex.Pattern.compile("^[a-zA-Z0-9_]{4,20}$");

    /** 가입 규칙(영문·숫자·밑줄 4~20자)에 맞고 아직 쓰는 사람이 없으면 사용할 수 있다 */
    public LoginIdCheck checkLoginId(String loginId) {
        String id = loginId == null ? "" : loginId.trim();
        if (!LOGIN_ID.matcher(id).matches())
            return new LoginIdCheck(id, false, "아이디는 영문, 숫자, 밑줄(_)로 4~20자여야 합니다.");
        boolean taken = userRepository.existsByLoginId(id);
        return new LoginIdCheck(id, !taken, taken ? "이미 사용 중인 아이디입니다." : "사용할 수 있는 아이디입니다.");
    }

    /** [용성 · 12-05] 닉네임 중복 확인 결과. available = 지금 가입(또는 변경)에 쓸 수 있는가 */
    public record NicknameCheck(String nickname, boolean available, String message) {
    }

    /**
     * 비어 있지 않고 50자 이하이며 다른 회원이 쓰지 않으면 사용할 수 있다.
     * @param excludeUserId 마이페이지에서 본인 닉네임을 다시 확인할 때 본인은 제외 (가입 화면은 null)
     */
    public NicknameCheck checkNickname(String nickname, Long excludeUserId) {
        String name = nickname == null ? "" : nickname.strip();
        if (name.isEmpty()) return new NicknameCheck(name, false, "닉네임을 입력해 주세요.");
        if (name.length() > 50) return new NicknameCheck(name, false, "닉네임은 50자 이하여야 합니다.");
        boolean taken = userRepository.existsByNickname(name, excludeUserId);
        return new NicknameCheck(name, !taken, taken ? "이미 사용 중인 닉네임입니다." : "사용할 수 있는 닉네임입니다.");
    }
}
