package com.passpace.repository;

import com.passpace.constant.MajorType;
import com.passpace.dto.user.UserViews.UserAccount;
import com.passpace.dto.user.UserViews.UserProfile;

import java.util.Optional;

/** [한결] USERS 테이블 접근. Service 는 이 인터페이스만 안다. */
public interface UserRepository {

    boolean existsByLoginId(String loginId);

    /** @param excludeUserId 본인 수정 시 본인은 제외 (가입 시 null) */
    boolean existsByEmail(String email, Long excludeUserId);

    /** [용성 · 12-05] 닉네임 중복 확인. @param excludeUserId 본인 수정 시 본인은 제외 (가입 시 null) */
    boolean existsByNickname(String nickname, Long excludeUserId);

    /** @return 새 user_id */
    Long insert(String loginId, String passwordHash, String nickname, String email, MajorType majorType);

    Optional<UserAccount> findAccountByLoginId(String loginId);

    /** [JWT] 토큰 재발급용 (회원정보 수정 직후) */
    Optional<UserAccount> findAccountByUserId(Long userId);

    Optional<UserProfile> findProfile(Long userId);

    void updateProfile(Long userId, String nickname, String email, MajorType majorType);
}
