package com.passpace.controller;

import com.passpace.constant.MajorType;
import com.passpace.controller.MultiGoalPlannerController.ChatPlanPreviewRequest;
import com.passpace.error.ErrorCode;
import com.passpace.error.exception.ChatException;
import com.passpace.jwt.JwtPrincipal;
import com.passpace.repository.ChatPlanStore;
import com.passpace.service.MultiGoalPlanCalculator.PlanRequest;
import com.passpace.service.StudyStrategyAdvisor;
import com.passpace.service.plan.NewPlanService;
import com.passpace.service.plan.PlanCatalogService;
import com.passpace.service.plan.ReplanService;
import com.passpace.util.KoreaClock;
import com.passpace.util.ResponseUtil;
import org.springframework.http.ResponseEntity;
import org.springframework.security.core.annotation.AuthenticationPrincipal;
import org.springframework.web.bind.annotation.DeleteMapping;
import org.springframework.web.bind.annotation.GetMapping;
import org.springframework.web.bind.annotation.PathVariable;
import org.springframework.web.bind.annotation.PostMapping;
import org.springframework.web.bind.annotation.RequestBody;
import org.springframework.web.bind.annotation.RequestMapping;
import org.springframework.web.bind.annotation.RequestParam;
import org.springframework.web.bind.annotation.RestController;

import java.time.LocalDate;
import java.util.HashMap;
import java.util.List;
import java.util.Map;

/**
 * [동건] 학습계획 API. 요청을 받아 서비스에 넘기고 응답만 만든다 (계산·판단은 서비스가 한다).
 *
 *   카탈로그              → PlanCatalogService  (자격증 목록, 후기 기반 과목별 기준시간)
 *   미리보기·저장          → NewPlanService      (검증 → 계산 → 쓰던 계획과 비교 → 저장)
 *   재편성                → ReplanService       (밀렸는지 확인 → 다시 짠 일정 → 수락/거절)
 *   목록·이름·삭제·할 일   → ChatPlanStore       (단순 조회·변경은 저장소를 바로 쓴다)
 *   학습전략              → StudyStrategyAdvisor
 *
 * 응답 모양은 기존 /api/chat/planner/** 와 같다.
 */
@RestController
@RequestMapping("/api/chat/planner/review-based")
public class ReviewBasedPlannerController {

    private final PlanCatalogService catalogs;
    private final NewPlanService newPlans;
    private final ReplanService replans;
    private final ChatPlanStore planStore;
    private final StudyStrategyAdvisor strategyAdvisor;

    public record StrategyRequest(List<StudyStrategyAdvisor.GoalInput> goals) {
    }

    /** reason: BUSY / HARD / CONDITION / OTHER, detail: free text (optional) */
    public record ReplanExplainRequest(String reason, String detail) {
    }

    public ReviewBasedPlannerController(PlanCatalogService catalogs, NewPlanService newPlans, ReplanService replans,
                                        ChatPlanStore planStore, StudyStrategyAdvisor strategyAdvisor) {
        this.catalogs = catalogs;
        this.newPlans = newPlans;
        this.replans = replans;
        this.planStore = planStore;
        this.strategyAdvisor = strategyAdvisor;
    }

    // ---------------------------------------------------------------------
    // 새 계획: 카탈로그 → 미리보기 → 저장
    // ---------------------------------------------------------------------

    @GetMapping("/catalog")
    public ResponseEntity<?> catalog(@AuthenticationPrincipal JwtPrincipal loginUser) {
        return ResponseUtil.SUCCESS(catalogs.catalog(loginUser));
    }

    /** 앱이 보낸 baseHours 는 믿지 않고, catalog 와 같은 서버 값으로 바꿔 계산한다. */
    @PostMapping("/preview")
    public ResponseEntity<?> preview(@RequestBody PlanRequest plan,
                                     @AuthenticationPrincipal JwtPrincipal loginUser) {
        return ResponseUtil.SUCCESS(newPlans.preview(loginUser, plan));
    }

    /** 계산한 계획 요약을 대화방에도 남긴다. */
    @PostMapping("/preview-chat")
    public ResponseEntity<?> previewChat(@RequestBody ChatPlanPreviewRequest body,
                                         @AuthenticationPrincipal JwtPrincipal loginUser) {
        if (body == null || body.conId() == null)
            throw new ChatException(ErrorCode.INVALID_REQUEST, "대화방 ID가 없습니다.");
        return ResponseUtil.SUCCESS(newPlans.previewForChat(loginUser, body.conId(), body.plan()));
    }

    /**
     * 학습계획에 넣기: 앱이 보낸 결과를 믿지 않고 같은 요청으로 다시 계산해서 저장한다.
     * activate=true(기본)면 바로 사용하고 쓰던 계획은 목록에 보관, false 면 목록에만 추가한다.
     * 시간이 모자라 다 넣을 수 없는 계획은 저장하지 않고 이유를 알린다.
     */
    @PostMapping("/save")
    public ResponseEntity<?> save(@RequestBody PlanRequest plan,
                                  @RequestParam(defaultValue = "true") boolean activate,
                                  @RequestParam(defaultValue = "false") boolean manual,
                                  @RequestParam(required = false) String name,
                                  // [12-05] 미리보기에서 비교한 계획(comparison.token). 없으면 검사하지 않는다.
                                  @RequestParam(required = false) String compared,
                                  @AuthenticationPrincipal JwtPrincipal loginUser) {
        return ResponseUtil.SUCCESS(newPlans.save(loginUser, plan, activate, manual, name, compared));
    }

    /**
     * [12-02] AI 맞춤 학습전략: 계획 카드의 시험·과목·이해도를 받아
     * 합격 후기 근거로 과목 공부 순서와 방법을 제안한다. 시간 계산은 하지 않는다.
     */
    @PostMapping("/strategy")
    public ResponseEntity<?> strategy(@RequestBody StrategyRequest body,
                                      @AuthenticationPrincipal JwtPrincipal loginUser) {
        MajorType major = loginUser.getMajorType();
        return ResponseUtil.SUCCESS(strategyAdvisor.advise(body == null ? null : body.goals(),
                major == null ? null : major.name()));
    }

    // ---------------------------------------------------------------------
    // 재편성: 밀린 공부가 계획 전체의 20% 이상이면 남은 양으로 일정을 다시 짜 준다
    // ---------------------------------------------------------------------

    /** 홈 화면이 열릴 때 확인한다. 추천할 것이 없으면 needed = false. */
    @GetMapping("/replan")
    public ResponseEntity<?> replan(@RequestParam(defaultValue = "false") boolean force,
                                    @AuthenticationPrincipal JwtPrincipal loginUser) {
        // [12-02] force = 사용자가 홈의 "밀린 학습" 카드에서 직접 고른 경우: 기준(20%)에 못 미쳐도 밀린 것이 있으면 다시 나눈다.
        return ResponseUtil.SUCCESS(replans.advise(loginUser.getUserId(), KoreaClock.today(), !force, force));
    }

    /** [12-02] 사용자가 밀린 이유를 고르면 AI 가 원인과 다시 짠 일정을 설명한다. */
    @PostMapping("/replan/explain")
    public ResponseEntity<?> explainReplan(@RequestBody(required = false) ReplanExplainRequest body,
                                           @AuthenticationPrincipal JwtPrincipal loginUser) {
        return ResponseUtil.SUCCESS(replans.explain(loginUser.getUserId(), KoreaClock.today(),
                body == null ? null : body.reason(), body == null ? null : body.detail()));
    }

    /** 추천을 받아들인다: 다시 계산한 일정을 새 계획으로 저장해 바로 쓰고, 쓰던 계획은 목록에 보관한다. */
    @PostMapping("/replan/accept")
    public ResponseEntity<?> acceptReplan(@RequestParam(defaultValue = "false") boolean force,
                                          @AuthenticationPrincipal JwtPrincipal loginUser) {
        return ResponseUtil.SUCCESS(replans.accept(loginUser.getUserId(), KoreaClock.today(), force));
    }

    /** 추천을 거절한다: 기록만 남기고 한동안 다시 묻지 않는다. */
    @PostMapping("/replan/dismiss")
    public ResponseEntity<?> dismissReplan(@AuthenticationPrincipal JwtPrincipal loginUser) {
        replans.dismiss(loginUser.getUserId(), KoreaClock.today());
        return ResponseUtil.SUCCESS(Map.of("dismissed", true, "days", ReplanService.DISMISS_DAYS));
    }

    // ---------------------------------------------------------------------
    // 할 일 한 건: 오늘로 가져오기, 조기 완료
    // ---------------------------------------------------------------------

    /** [12-02] 밀린 학습을 오늘로 가져온다 (홈의 "밀린 학습 · 먼저 하기"). */
    @PostMapping("/plans/{planId}/tasks/{taskId}/bring-today")
    public ResponseEntity<?> bringTaskToToday(@PathVariable long planId, @PathVariable long taskId,
                                              @AuthenticationPrincipal JwtPrincipal loginUser) {
        LocalDate today = KoreaClock.today();
        planStore.bringTaskToToday(loginUser.getUserId(), planId, taskId, today);
        return ResponseUtil.SUCCESS(Map.of("planId", planId, "taskId", taskId, "date", today.toString()));
    }

    /**
     * [12-02] 조기 학습 종료: 배정 시간보다 일찍 끝낸 할 일을 완료로 표시한다.
     * 배정 시간도 공부 시간도 바꾸지 않는다 (진행률만 100%로 본다, 통계의 공부 시간은 실제 값 그대로).
     */
    @PostMapping("/plans/{planId}/tasks/{taskId}/complete")
    public ResponseEntity<?> completeTask(@PathVariable long planId, @PathVariable long taskId,
                                          @AuthenticationPrincipal JwtPrincipal loginUser) {
        planStore.markTaskCompleted(loginUser.getUserId(), planId, taskId);
        return ResponseUtil.SUCCESS(Map.of("planId", planId, "taskId", taskId, "completed", true));
    }

    // ---------------------------------------------------------------------
    // 저장한 계획 목록
    // ---------------------------------------------------------------------

    /** 저장한 계획 목록 (지금 쓰는 계획이 맨 위) */
    @GetMapping("/plans")
    public ResponseEntity<?> plans(@AuthenticationPrincipal JwtPrincipal loginUser) {
        return ResponseUtil.SUCCESS(Map.of("plans", planStore.list(loginUser.getUserId())));
    }

    /** 목록의 계획 한 건을 날짜별 할 일까지 */
    @GetMapping("/plans/{planId}")
    public ResponseEntity<?> plan(@PathVariable long planId, @AuthenticationPrincipal JwtPrincipal loginUser) {
        ChatPlanStore.SavedPlan found = planStore.find(loginUser.getUserId(), planId);
        if (found == null) throw new ChatException(ErrorCode.INVALID_REQUEST, "저장한 계획을 찾을 수 없습니다.");
        return ResponseUtil.SUCCESS(Map.of("plan", found));
    }

    /** 목록의 계획을 지금 쓰는 계획으로 바꾼다 (쓰던 계획은 목록에 보관) */
    @PostMapping("/plans/{planId}/activate")
    public ResponseEntity<?> activatePlan(@PathVariable long planId,
                                          @AuthenticationPrincipal JwtPrincipal loginUser) {
        planStore.activate(loginUser.getUserId(), planId);
        return ResponseUtil.SUCCESS(Map.of("planId", planId, "active", true));
    }

    /** [12-02] 계획 이름 바꾸기 */
    @PostMapping("/plans/{planId}/name")
    public ResponseEntity<?> renamePlan(@PathVariable long planId, @RequestBody Map<String, String> body,
                                        @AuthenticationPrincipal JwtPrincipal loginUser) {
        String name = planStore.rename(loginUser.getUserId(), planId, body == null ? null : body.get("name"));
        return ResponseUtil.SUCCESS(Map.of("planId", planId, "planName", name));
    }

    /** 목록에서 계획 삭제 (사용 중·보관 중 상관없이 즉시 삭제, 연결된 학습기록·타이머 기록까지 함께 삭제) */
    @DeleteMapping("/plans/{planId}")
    public ResponseEntity<?> deletePlan(@PathVariable long planId,
                                        @AuthenticationPrincipal JwtPrincipal loginUser) {
        planStore.delete(loginUser.getUserId(), planId);
        return ResponseUtil.SUCCESS(Map.of("planId", planId, "deleted", true));
    }

    /** 마이페이지 표시용: 저장된 챗봇 계획 (없으면 plan = null) */
    @GetMapping("/saved")
    public ResponseEntity<?> saved(@AuthenticationPrincipal JwtPrincipal loginUser) {
        Map<String, Object> body = new HashMap<>();
        body.put("plan", planStore.findActive(loginUser.getUserId()));
        return ResponseUtil.SUCCESS(body);
    }
}
