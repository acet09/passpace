package com.passpace.controller;

import com.passpace.service.MultiGoalPlanCalculator;
import com.passpace.service.MultiGoalPlanCalculator.PlanRequest;
import com.passpace.service.StudyHoursEvidence;
import com.passpace.repository.ChatRepository;
import com.passpace.service.MultiGoalPlanCalculator.PlanResponse;
import com.passpace.error.ErrorCode;
import com.passpace.error.exception.ChatException;
import com.passpace.jwt.JwtPrincipal;
import com.passpace.util.ResponseUtil;
import com.passpace.constant.MajorType;
import com.passpace.service.StudyHoursByMajor;
import com.passpace.service.plan.BasePlanCatalogService;
import org.springframework.security.core.annotation.AuthenticationPrincipal;
import org.springframework.beans.factory.annotation.Autowired;
import org.springframework.http.ResponseEntity;
import org.springframework.jdbc.core.JdbcTemplate;
import org.springframework.web.bind.annotation.GetMapping;
import org.springframework.web.bind.annotation.PostMapping;
import org.springframework.web.bind.annotation.RequestBody;
import org.springframework.web.bind.annotation.RequestMapping;
import org.springframework.web.bind.annotation.RestController;

import java.time.LocalDate;
import java.util.List;

/**
 * [동건] DB/기존 계약을 바꾸지 않는 통합 플래너 미리보기 API.
 * 과목명과 임시 기준시간은 서버의 근거 레지스트리로 결정한다.
 * 브라우저가 보낸 baseHours는 신뢰하지 않고 서버 값으로 교체한다.
 * 카탈로그 조회·조립과 기준시간 교체는 BasePlanCatalogService 가 한다 (여기서는 요청만 받는다).
 *
 * [JWT] 로그인 확인·전공 구분을 세션 대신 토큰(JwtPrincipal)에서 읽는다.
 *  - 토큰이 없으면 JwtFilter 가 먼저 401 → 메서드 안의 "로그인했나?" 검사가 필요 없어졌다
 *  - 실패는 ChatException / IllegalArgumentException 을 던지면 GlobalExceptionHandler 가
 *    {"status":"ERROR","code":400,"data":{"code":"...","detail":"이유"}} 로 바꿔 준다
 */
@RestController
@RequestMapping("/api/chat/planner")
public class MultiGoalPlannerController {

    public record SubjectCatalog(Long subjectId, String name, Double baseHours,
                                 boolean hasReferenceHours, String referenceType,
                                 double directlyRecordedHours, int directAuthorCount,
                                 int matchingSyllabusAuthors, String derivation,
                                 int majorGroupSubjectAuthors, int majorGroupSameSyllabusAuthors) { }
    public record GoalCatalog(String key, String certificationName, String examType,
                              boolean temporaryCatalog, List<SubjectCatalog> subjects,
                              StudyHoursEvidence.CertificateEstimate evidence,
                              StudyHoursByMajor.GroupBaseline majorEvidence,
                              LocalDate suggestedExamDate, String scheduleNotice, String scheduleBasisUrl) {
        /** [12-05] DB 자격증 번호 (key "db-3-WRITTEN" → 3, DB 에 없는 임시 항목은 null). 앱이 key 글자를 풀어 읽지 않게 따로 보낸다. */
        @com.fasterxml.jackson.annotation.JsonProperty("certificationId")
        public Long certificationId() {
            java.util.regex.Matcher m = java.util.regex.Pattern.compile("^db-([0-9]+)-").matcher(key == null ? "" : key);
            return m.find() ? Long.valueOf(m.group(1)) : null;
        }
    }
    public record CatalogResponse(List<GoalCatalog> goals, List<String> notices,
                                  String loginMajor, String loginMajorLabel,
                                  Integer profileDailyMinutes, String dailyTimeSource) { }
    public record ChatPlanPreviewRequest(PlanRequest plan, Long conId) { }
    public record ChatPlanPreviewResponse(PlanResponse plan, String answer) { }

    /** 플래너가 계획을 만들 수 있는 시험 이름 (카탈로그의 certificationName). 상담 도우미가 읽은 자격증을 확인하는 데 쓴다. */
    public static List<String> supportedGoalNames() {
        return BasePlanCatalogService.supportedGoalNames();
    }

    private final BasePlanCatalogService catalogs;
    private final ChatRepository chatRepository;
    private final MultiGoalPlanCalculator calculator = new MultiGoalPlanCalculator();

    @Autowired
    public MultiGoalPlannerController(BasePlanCatalogService catalogs, ChatRepository chatRepository) {
        this.catalogs = catalogs;
        this.chatRepository = chatRepository;
    }

    /** 기존 테스트와의 호환 생성자. Spring에서는 @Autowired 생성자를 사용한다. */
    public MultiGoalPlannerController(JdbcTemplate jdbc) {
        this(new BasePlanCatalogService(jdbc, id -> java.util.Optional.empty()), null);
    }

    @GetMapping("/catalog")
    public ResponseEntity<?> catalog(@AuthenticationPrincipal JwtPrincipal loginUser) {
        return ResponseUtil.SUCCESS(catalogs.catalog(loginUser));
    }

    /** 클라이언트 숫자 변조를 막고 등록된 과목 목록/순서만 계산에 반영한다. */
    @PostMapping("/preview")
    public ResponseEntity<?> preview(@RequestBody PlanRequest plan,
                                     @AuthenticationPrincipal JwtPrincipal loginUser) {
        MajorType major = BasePlanCatalogService.requireMajor(loginUser);
        try {
            return ResponseUtil.SUCCESS(calculator.calculate(catalogs.standardizeServerHours(plan, major), com.passpace.util.KoreaClock.today()));
        } catch (ArithmeticException e) {
            // 계산 중 숫자 범위 초과 등 → 사용자 입력 문제로 보고 400
            throw new ChatException(ErrorCode.INVALID_REQUEST, e.getMessage());
        }
    }


    /** 일반 채팅에서 바로 계산한 계획을 기존 대화방에도 저장한다. */
    @PostMapping("/preview-chat")
    public ResponseEntity<?> previewChat(@RequestBody ChatPlanPreviewRequest body,
                                         @AuthenticationPrincipal JwtPrincipal loginUser) {
        MajorType major = BasePlanCatalogService.requireMajor(loginUser);
        if (body == null || body.conId() == null)
            throw new ChatException(ErrorCode.INVALID_REQUEST, "대화방 ID가 없습니다.");
        // "본인 대화방인가"는 주소 규칙(SecurityConfig)으로 알 수 없어서 DB 를 보고 여기서 검사한다 (강의안 p.9)
        if (!chatRepository.isOwner(body.conId(), loginUser.getUserId()))
            throw new ChatException(ErrorCode.FORBIDDEN_ACCESS, "본인 대화방만 수정할 수 있습니다.");
        try {
            PlanResponse result = calculator.calculate(catalogs.standardizeServerHours(body.plan(), major), com.passpace.util.KoreaClock.today());
            String answer = summarizePlan(result);
            chatRepository.insertMessage(body.conId(), "assistant", answer);
            return ResponseUtil.SUCCESS(new ChatPlanPreviewResponse(result, answer));
        } catch (ArithmeticException e) {
            throw new ChatException(ErrorCode.INVALID_REQUEST, e.getMessage());
        }
    }

    private static String summarizePlan(PlanResponse result) {
        StringBuilder sb = new StringBuilder("다중 자격증 자동 학습계획 (Java 계산)\n");
        sb.append("하루 총 ").append(result.dailyMinutes()).append("분 / 남은 학습량 ")
                .append(String.format(java.util.Locale.ROOT, "%.1f", result.totalRemainingMinutes() / 60.0))
                .append("시간\n");
        for (var goal : result.goals()) {
            sb.append(goal.certificationName()).append(" / 시작일 ").append(goal.startDate())
                    .append(" / 목표일 ").append(goal.examDate())
                    .append(" / 남은 ")
                    .append(String.format(java.util.Locale.ROOT, "%.1f", goal.remainingMinutes() / 60.0))
                    .append("시간")
                    .append(goal.dailyMinutes() == null ? "" : " / 하루 최대 " + goal.dailyMinutes() + "분")
                    .append("\n");
        }
        if (!result.feasible()) sb.append("현재 가능시간으로 모두 완료하기 어려워 일정 조정이 필요합니다.\n");
        sb.append("2027년 목표일은 2026년 공고의 월/일을 옮긴 가상 날짜이며 공식 시험일이 아닙니다. ")
          .append("과목별 기준시간도 소수 후기 기반 잠정 추정치입니다.");
        return sb.toString();
    }
}
