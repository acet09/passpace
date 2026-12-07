package com.passpace.controller;

import com.passpace.dto.auth.LoginUserRequestDto;
import com.passpace.dto.auth.SignupRequestDto;
import com.passpace.jwt.JwtPrincipal;
import com.passpace.service.AuthService;
import com.passpace.util.ResponseUtil;
import io.swagger.v3.oas.annotations.Operation;
import io.swagger.v3.oas.annotations.responses.ApiResponse;
import io.swagger.v3.oas.annotations.responses.ApiResponses;
import io.swagger.v3.oas.annotations.security.SecurityRequirements;
import io.swagger.v3.oas.annotations.tags.Tag;
import jakarta.validation.Valid;
import lombok.RequiredArgsConstructor;
import org.springframework.http.ResponseEntity;
import org.springframework.security.core.annotation.AuthenticationPrincipal;
import org.springframework.web.bind.annotation.GetMapping;
import org.springframework.web.bind.annotation.PostMapping;
import org.springframework.web.bind.annotation.RequestBody;
import org.springframework.web.bind.annotation.RequestMapping;
import org.springframework.web.bind.annotation.RestController;

/**
 * 인증 API — 강의안 12주차 AuthController 와 같은 주소·모양.
 *
 *   POST /auth/signup     누구나          → data: { userId }
 *   POST /auth/login      누구나          → data: { accessToken, expiresInSeconds }
 *   GET  /auth/user-info  로그인(토큰)    → data: { userId, loginId, nickname, email, majorType, role, ... }
 *
 * 로그아웃 API 는 없다: 토큰 방식은 "화면(앱)이 저장한 토큰을 지우면 로그아웃" 이다 (static/js/auth.js 의 logout).
 * [passpace] 예전 세션 방식 AuthController(화면 + 세션 저장)를 이 JSON API 로 바꿨다.
 *            로그인·회원가입 "화면"은 PageController 가 돌려준다.
 */
@Tag(name = "인증 (Auth)", description = "회원가입 · 로그인(JWT 발급) · 내 정보")
@RestController
@RequiredArgsConstructor
@RequestMapping("/auth")
public class AuthController {

    private final AuthService authService;

    @Operation(summary = "회원가입", description = "일반 사용자(USER)로 가입합니다. **인증 불필요**")
    @ApiResponses({
            @ApiResponse(responseCode = "200", description = "data: { userId }"),
            @ApiResponse(responseCode = "400", description = "INVALID_REQUEST (입력 규칙 위반, 비밀번호 확인 불일치) · EMAIL_NOT_VERIFIED (이메일 인증이 켜진 서버에서 인증 토큰 없음·만료·다른 이메일)"),
            @ApiResponse(responseCode = "409", description = "DUPLICATED_LOGIN_ID · DUPLICATED_EMAIL · DUPLICATED_NICKNAME")
    })
    @SecurityRequirements            // Swagger 에서 이 API 는 자물쇠(토큰) 없이 표시
    @PostMapping("/signup")
    public ResponseEntity<?> signup(@Valid @RequestBody SignupRequestDto request) {
        return ResponseUtil.SUCCESS(authService.signup(request));
    }

    @Operation(summary = "로그인", description = """
            아이디·비밀번호가 맞으면 JWT 를 발급합니다. **인증 불필요**

            받은 `accessToken` 을 이후 요청 헤더에 `Authorization: Bearer {accessToken}` 으로 넣습니다.
            """)
    @ApiResponses({
            @ApiResponse(responseCode = "200", description = "data: { accessToken, expiresInSeconds }"),
            @ApiResponse(responseCode = "400", description = "FAILURE_LOGIN (아이디 없음·비밀번호 틀림을 구분하지 않음)")
    })
    @SecurityRequirements
    @PostMapping("/login")
    public ResponseEntity<?> login(@Valid @RequestBody LoginUserRequestDto request) {
        return ResponseUtil.SUCCESS(authService.login(request));
    }

    @Operation(summary = "내 정보", description = "토큰의 userId 로 내 정보를 조회합니다. 화면 위쪽 '닉네임 님' 표시에도 씁니다.")
    @ApiResponses({
            @ApiResponse(responseCode = "200", description = "data: { userId, loginId, nickname, email, majorType, role, createdAt }"),
            @ApiResponse(responseCode = "401", description = "토큰 없음·만료·변조")
    })
    @GetMapping("/user-info")
    public ResponseEntity<?> userInfo(@AuthenticationPrincipal JwtPrincipal loginUser) {
        // loginUser 는 JwtFilter 가 토큰을 풀어 넣어 둔 값 — 세션을 보지 않는다
        return ResponseUtil.SUCCESS(authService.findOneUser(loginUser));
    }

    // ------------------------------------------------------------------
    // [동건 · 12-02] 기획안 미구현 #8 인증 부가 기능
    // ------------------------------------------------------------------

    @Operation(summary = "아이디 중복 확인", description = "가입 화면에서 아이디를 쓸 수 있는지 미리 확인합니다. **인증 불필요**")
    @SecurityRequirements
    @GetMapping("/check-id")
    public ResponseEntity<?> checkId(@org.springframework.web.bind.annotation.RequestParam(required = false) String loginId) {
        return ResponseUtil.SUCCESS(authService.checkLoginId(loginId));
    }

    @Operation(summary = "닉네임 중복 확인",
            description = "가입 화면에서 닉네임을 쓸 수 있는지 미리 확인합니다. 앞뒤 공백은 빼고 비교합니다. **인증 불필요**")
    @SecurityRequirements
    @GetMapping("/check-nickname")
    public ResponseEntity<?> checkNickname(@org.springframework.web.bind.annotation.RequestParam(required = false) String nickname) {
        // [용성 · 12-05] 가입 전이라 토큰이 없다 → 본인 제외 없이 확인
        return ResponseUtil.SUCCESS(authService.checkNickname(nickname, null));
    }

    // ------------------------------------------------------------------
    // [용성 · 12-06] 이메일 인증 (가입 전, 토큰 불필요)
    // ------------------------------------------------------------------

    public record EmailCodeRequest(
            @jakarta.validation.constraints.NotBlank(message = "이메일을 입력해 주세요.")
            @jakarta.validation.constraints.Email(message = "올바른 이메일 형식으로 입력해 주세요.")
            String email) {
    }

    public record EmailVerifyRequest(
            @jakarta.validation.constraints.NotBlank(message = "이메일을 입력해 주세요.")
            @jakarta.validation.constraints.Email(message = "올바른 이메일 형식으로 입력해 주세요.")
            String email,
            @jakarta.validation.constraints.NotBlank(message = "인증코드를 입력해 주세요.")
            @jakarta.validation.constraints.Pattern(regexp = "^\\s*\\d{6}\\s*$", message = "인증코드는 숫자 6자리입니다.")
            String code) {
    }

    @Operation(summary = "이메일 인증코드 보내기", description = """
            가입할 이메일로 6자리 인증코드를 보냅니다 (5분 유효). **인증 불필요**

            - 60초 안에는 다시 보낼 수 없고, 같은 이메일은 하루 10번까지입니다.
            - 이 서버에서 이메일 인증이 꺼져 있으면 메일을 보내지 않고 `required: false` 를 돌려줍니다 (인증 없이 가입 가능).
            """)
    @ApiResponses({
            @ApiResponse(responseCode = "200", description = "data: { email, required, expiresInSeconds, resendAfterSeconds }"),
            @ApiResponse(responseCode = "400", description = "INVALID_REQUEST (이메일 형식)"),
            @ApiResponse(responseCode = "409", description = "DUPLICATED_EMAIL (이미 가입된 이메일)"),
            @ApiResponse(responseCode = "429", description = "TOO_MANY_REQUESTS (60초 안 재요청, 하루 10번 초과)"),
            @ApiResponse(responseCode = "503", description = "MAIL_UNAVAILABLE (메일 서버 설정 없음·발송 실패)")
    })
    @SecurityRequirements
    @PostMapping("/email/send-code")
    public ResponseEntity<?> sendEmailCode(@Valid @RequestBody EmailCodeRequest request) {
        return ResponseUtil.SUCCESS(authService.sendEmailCode(request.email()));
    }

    @Operation(summary = "이메일 인증코드 확인", description = """
            받은 6자리 코드를 확인합니다. 맞으면 `emailVerifyToken`(30분 유효)을 주고, 회원가입 요청에 그대로 넣습니다. **인증 불필요**

            5번 틀리면 코드가 무효가 되어 다시 받아야 합니다.
            """)
    @ApiResponses({
            @ApiResponse(responseCode = "200", description = "data: { email, verified, emailVerifyToken, expiresInSeconds }"),
            @ApiResponse(responseCode = "400", description = "EMAIL_CODE_MISMATCH (detail: 남은 시도) · EMAIL_CODE_EXPIRED · INVALID_REQUEST")
    })
    @SecurityRequirements
    @PostMapping("/email/verify")
    public ResponseEntity<?> verifyEmailCode(@Valid @RequestBody EmailVerifyRequest request) {
        return ResponseUtil.SUCCESS(authService.verifyEmailCode(request.email(), request.code().strip()));
    }

    @Operation(summary = "토큰 재발급", description = """
            아직 유효한 토큰으로 새 토큰을 받습니다 (만료 시간이 다시 처음부터 시작).
            앱을 켤 때 호출하면 쓰는 동안에는 다시 로그인하지 않아도 됩니다. 이미 만료된 토큰으로는 받을 수 없습니다.
            """)
    @PostMapping("/refresh")
    public ResponseEntity<?> refresh(@AuthenticationPrincipal JwtPrincipal loginUser) {
        return ResponseUtil.SUCCESS(authService.reissueToken(loginUser.getUserId()));
    }

    @Operation(summary = "로그아웃", description = """
            서버는 토큰을 저장하지 않으므로(무상태 JWT) 지울 것이 없습니다. 성공을 돌려주면 앱·웹이 가진 토큰을 지웁니다.
            """)
    @PostMapping("/logout")
    public ResponseEntity<?> logout(@AuthenticationPrincipal JwtPrincipal loginUser) {
        return ResponseUtil.SUCCESS(java.util.Map.of("loggedOut", true));
    }
}
