package com.passpace.user;

import com.passpace.constant.MajorType;
import com.passpace.dto.auth.SignupRequestDto;
import com.passpace.dto.user.UpdateUserRequestDto;
import com.passpace.dto.user.UserViews.UserAccount;
import com.passpace.dto.user.UserViews.UserProfile;
import com.passpace.error.exception.UserException;
import com.passpace.repository.UserRepository;
import com.passpace.service.AuthService;
import com.passpace.service.UserServiceImpl;
import org.junit.jupiter.api.Test;
import org.springframework.security.crypto.bcrypt.BCryptPasswordEncoder;

import java.time.LocalDateTime;
import java.util.ArrayList;
import java.util.List;
import java.util.Objects;
import java.util.Optional;

import static org.assertj.core.api.Assertions.assertThat;
import static org.assertj.core.api.Assertions.assertThatThrownBy;

/**
 * [용성 · 12-05] 회원가입·회원정보 수정의 닉네임 중복 확인.
 * DB 없이 메모리 저장소로 AuthService · UserServiceImpl 규칙만 확인한다.
 */
class SignupNicknameTest {

    /** 메모리 회원 저장소 (테스트 전용) */
    static class MemoryUsers implements UserRepository {
        record Row(long id, String loginId, String nickname, String email, MajorType major) {
        }

        final List<Row> rows = new ArrayList<>();

        @Override
        public boolean existsByLoginId(String loginId) {
            return rows.stream().anyMatch(r -> r.loginId().equals(loginId));
        }

        @Override
        public boolean existsByEmail(String email, Long excludeUserId) {
            return rows.stream().anyMatch(r -> r.email().equals(email) && !Objects.equals(r.id(), excludeUserId));
        }

        @Override
        public boolean existsByNickname(String nickname, Long excludeUserId) {
            return rows.stream().anyMatch(r -> r.nickname().equals(nickname) && !Objects.equals(r.id(), excludeUserId));
        }

        @Override
        public Long insert(String loginId, String passwordHash, String nickname, String email, MajorType majorType) {
            long id = rows.size() + 1L;
            rows.add(new Row(id, loginId, nickname, email, majorType));
            return id;
        }

        @Override
        public Optional<UserAccount> findAccountByLoginId(String loginId) {
            return Optional.empty();
        }

        @Override
        public Optional<UserAccount> findAccountByUserId(Long userId) {
            return Optional.empty();
        }

        @Override
        public Optional<UserProfile> findProfile(Long userId) {
            return rows.stream().filter(r -> r.id() == userId).findFirst()
                    .map(r -> new UserProfile(r.id(), r.loginId(), r.nickname(), r.email(), r.major(), LocalDateTime.now()));
        }

        @Override
        public void updateProfile(Long userId, String nickname, String email, MajorType majorType) {
            rows.replaceAll(r -> r.id() == userId ? new Row(r.id(), r.loginId(), nickname, email, majorType) : r);
        }
    }

    private final MemoryUsers users = new MemoryUsers();
    private final AuthService auth = new AuthService(users, new BCryptPasswordEncoder(), null);

    private static SignupRequestDto signup(String loginId, String nickname, String email) {
        return new SignupRequestDto(loginId, "pass1234", "pass1234", nickname, email, MajorType.MAJOR);
    }

    @Test
    void 같은_닉네임으로는_가입할_수_없다() {
        auth.signup(signup("kim_01", "김패스", "kim@example.com"));

        assertThatThrownBy(() -> auth.signup(signup("lee_02", "김패스", "lee@example.com")))
                .isInstanceOf(UserException.class)
                .hasMessage("DUPLICATED_NICKNAME");
        assertThat(users.rows).hasSize(1);
    }

    @Test
    void 앞뒤_공백은_빼고_비교하고_저장한다() {
        auth.signup(signup("kim_01", "  김패스 ", "kim@example.com"));

        assertThat(users.rows.get(0).nickname()).isEqualTo("김패스");
        assertThatThrownBy(() -> auth.signup(signup("lee_02", "김패스", "lee@example.com")))
                .hasMessage("DUPLICATED_NICKNAME");
    }

    @Test
    void 비밀번호_확인이_다르면_가입되지_않는다() {
        assertThatThrownBy(() -> auth.signup(new SignupRequestDto(
                "kim_01", "pass1234", "pass9999", "김패스", "kim@example.com", MajorType.MAJOR)))
                .isInstanceOf(UserException.class)
                .hasMessage("INVALID_REQUEST");
        assertThat(users.rows).isEmpty();
    }

    @Test
    void 닉네임_중복_확인_결과() {
        auth.signup(signup("kim_01", "김패스", "kim@example.com"));

        assertThat(auth.checkNickname("김패스", null).available()).isFalse();
        assertThat(auth.checkNickname(" 김패스 ", null).available()).isFalse();
        assertThat(auth.checkNickname("이패스", null).available()).isTrue();
        assertThat(auth.checkNickname("   ", null).available()).isFalse();
        assertThat(auth.checkNickname(null, null).available()).isFalse();
        assertThat(auth.checkNickname("가".repeat(51), null).available()).isFalse();
        // 본인 닉네임은 본인을 빼고 확인하면 쓸 수 있다
        assertThat(auth.checkNickname("김패스", 1L).available()).isTrue();
    }

    @Test
    void 회원정보_수정에서_다른_회원_닉네임으로는_바꿀_수_없다() {
        auth.signup(signup("kim_01", "김패스", "kim@example.com"));
        auth.signup(signup("lee_02", "이패스", "lee@example.com"));
        UserServiceImpl userService = new UserServiceImpl(users);

        assertThatThrownBy(() -> userService.updateProfile(2L,
                new UpdateUserRequestDto("김패스", "lee@example.com", MajorType.MAJOR)))
                .isInstanceOf(UserException.class)
                .hasMessage("DUPLICATED_NICKNAME");

        // 본인 닉네임 그대로, 또는 아무도 안 쓰는 닉네임은 된다
        userService.updateProfile(2L, new UpdateUserRequestDto("이패스", "lee@example.com", MajorType.NON_MAJOR));
        userService.updateProfile(2L, new UpdateUserRequestDto(" 박패스 ", "lee@example.com", MajorType.NON_MAJOR));
        assertThat(users.rows.get(1).nickname()).isEqualTo("박패스");
    }

    // ── [용성 · 12-06] 이메일 인증이 켜진 서버의 가입 ──

    private AuthService withEmailVerify(java.util.List<String> sentBodies) {
        AuthService a = new AuthService(users, new BCryptPasswordEncoder(), null);
        a.setEmailVerification(new com.passpace.service.EmailVerificationService(true,
                (to, subject, body) -> sentBodies.add(body), java.time.Clock.systemUTC()));
        return a;
    }

    private static String codeIn(String body) {
        var m = java.util.regex.Pattern.compile("(\\d{6})").matcher(body);
        m.find();
        return m.group(1);
    }

    @Test
    void 이메일_인증이_켜지면_인증_토큰이_있어야_가입된다() {
        var bodies = new java.util.ArrayList<String>();
        AuthService a = withEmailVerify(bodies);

        assertThatThrownBy(() -> a.signup(signup("kim_01", "김패스", "kim@example.com")))
                .hasMessage("EMAIL_NOT_VERIFIED");

        a.sendEmailCode("kim@example.com");
        String token = a.verifyEmailCode("kim@example.com", codeIn(bodies.get(0))).emailVerifyToken();
        a.signup(new SignupRequestDto("kim_01", "pass1234", "pass1234", "김패스", "kim@example.com",
                MajorType.MAJOR, token));
        assertThat(users.rows).hasSize(1);
    }

    @Test
    void 이미_가입된_이메일로는_인증코드를_보내지_않는다() {
        var bodies = new java.util.ArrayList<String>();
        auth.signup(signup("kim_01", "김패스", "kim@example.com"));
        AuthService a = withEmailVerify(bodies);
        assertThatThrownBy(() -> a.sendEmailCode("kim@example.com")).hasMessage("DUPLICATED_EMAIL");
        assertThat(bodies).isEmpty();
    }
}
