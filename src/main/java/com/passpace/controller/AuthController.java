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
            @ApiResponse(responseCode = "400", description = "INVALID_REQUEST (입력 규칙 위반, 비밀번호 확인 불일치)"),
            @ApiResponse(responseCode = "409", description = "DUPLICATED_LOGIN_ID · DUPLICATED_EMAIL")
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
