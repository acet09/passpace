package com.passpace.service.plan;

import com.passpace.error.ErrorCode;
import com.passpace.error.exception.ChatException;
import com.passpace.repository.ChatPlanStore;
import com.passpace.service.MultiGoalPlanCalculator;
import com.passpace.service.MultiGoalPlanCalculator.PlanRequest;
import com.passpace.service.MultiGoalPlanCalculator.PlanResponse;
import com.passpace.service.PlanReplanner;
import com.passpace.service.ReplanAdvisor;
import com.passpace.service.StudyProgressBrief;
import org.slf4j.Logger;
import org.slf4j.LoggerFactory;
import org.springframework.stereotype.Service;

import java.time.LocalDate;
import java.util.HashMap;
import java.util.List;
import java.util.Map;

/**
 * [동건] 일정 재편성: 밀린 공부가 계획 전체의 20% 이상이면 남은 양으로 일정을 다시 짜 준다.
 *
 *   advise  — 지금 계획이 밀렸는지 + 다시 짠 일정 미리보기 (홈 화면이 열릴 때)
 *   explain — 사용자가 고른 밀린 이유로 AI 가 원인과 새 일정을 설명 (숫자는 Java 계산값)
 *   accept  — 다시 짠 일정을 새 계획으로 저장해 바로 쓰고, 쓰던 계획은 목록에 보관
 *   dismiss — 거절 기록만 남기고 {@link #DISMISS_DAYS}일 동안 다시 묻지 않음
 *
 * 오늘 배정된 할 일이 있으면 오늘 분량(과 오늘 한 기록)은 그대로 두고 내일부터 다시 나눈다.
 * [12-06] ReviewBasedPlannerController 안에 있던 코드를 그대로 옮겼다 (컨트롤러는 요청만 받는다).
 */
@Service
public class ReplanService {

    /** 거절한 뒤 다시 묻지 않는 기간(일) */
    public static final int DISMISS_DAYS = 7;

    private static final Logger log = LoggerFactory.getLogger(ReplanService.class);

    private final ChatPlanStore planStore;
    private final ReplanAdvisor replanAdvisor;
    private final MultiGoalPlanCalculator calculator = new MultiGoalPlanCalculator();

    /** 사용자 → 마지막으로 보여 준 AI 설명 (수락·거절할 때 추천 기록에 이유와 설명을 함께 남기려고 둔다) */
    private final Map<Long, ShownAdvice> shownAdvice = new java.util.concurrent.ConcurrentHashMap<>();

    private record ShownAdvice(long planId, ReplanAdvisor.Advice advice) {
    }

    /** 지금 계획이 밀렸는지, 밀렸다면 다시 짠 일정 미리보기까지 */
    public record ReplanAdvice(boolean needed, Long planId, String planName, PlanReplanner.Status status,
                               PlanResponse proposal, boolean keepsToday) {
        public ReplanAdvice(boolean needed, Long planId, String planName, PlanReplanner.Status status,
                            PlanResponse proposal) {
            this(needed, planId, planName, status, proposal, false);
        }
    }

    public ReplanService(ChatPlanStore planStore, ReplanAdvisor replanAdvisor) {
        this.planStore = planStore;
        this.replanAdvisor = replanAdvisor;
    }

    /**
     * @param respectDismissal true 면 최근에 거절한 계획은 추천하지 않는다
     * @param force            밀린 양이 기준(전체의 20%)에 못 미쳐도, 밀린 것이 조금이라도 있으면 다시 나눈다
     *                         (사용자가 홈의 "밀린 학습" 카드에서 직접 고른 경우)
     */
    public ReplanAdvice advise(long userId, LocalDate today, boolean respectDismissal, boolean force) {
        ChatPlanStore.ReplanSource source = planStore.findActiveForReplan(userId);
        if (source == null || source.tasks().isEmpty() || source.startDate() == null)
            return new ReplanAdvice(false, null, null, null, null);
        // [12-05] 할 일은 한 번만 읽는다. 넘친 시간 넘기기까지 적용된 목록이라 앱의 진행률과 같은 값이 나온다.
        List<ChatPlanStore.Task> current = planStore.tasksOf(userId, source.planId());
        PlanReplanner.Status status = PlanReplanner.status(source.tasks(),
                // [12-03] 앱의 진행률과 같은 규칙: 할 일마다 배정 시간까지만, 조기 완료는 배정 시간만큼 인정
                ChatPlanStore.credited(current, today), today);
        boolean wanted = status.needed() || (force && status.behindMinutes() > 0);
        if (!wanted || (respectDismissal && planStore.dismissedRecently(userId, source.planId(), DISMISS_DAYS)))
            return new ReplanAdvice(false, source.planId(), source.planName(), status, null);
        Map<Integer, Integer> dayCaps =
                PlanReplanner.dayCaps(source.weekdayMinutesJson(), source.planName(), source.tasks());
        // [12-02] 오늘 배정된 할 일이 있으면 오늘 분량(과 오늘 한 기록)은 그대로 두고 내일부터 다시 나눈다.
        //         → 오늘 공부한 것이 새 계획에서 0%로 돌아가거나, 이미 한 날에 또 한 블록이 배정되지 않는다.
        Map<String, Integer> reserved = reservedToday(current, today);
        if (!reserved.isEmpty()) {
            try {
                // [12-06] 오늘 할 일은 기록과 함께 새 계획으로 옮겨져 새 계획에서 다시 withCarry 된다.
                //         → 다시 나눌 양 = 계획 − 오늘이 아닌 할 일에서 한 양 − 오늘 할 일의 배정 시간 전부.
                //         (오늘 넘친 시간을 여기서도 빼면 새 계획에서 또 넘어가 두 번 센다.)
                PlanRequest later = PlanReplanner.request(source.tasks(), creditBySubject(current, today), dayCaps,
                        today, today.plusDays(1), reserved);
                if (later != null) {
                    PlanResponse proposal = calculator.calculate(later, today);
                    if (!proposal.days().isEmpty())
                        return new ReplanAdvice(true, source.planId(), source.planName(), status, proposal, true);
                }
            } catch (IllegalArgumentException | ArithmeticException e) {
                log.warn("오늘 분량을 둔 재편성 계산 실패, 오늘부터 다시 나눕니다 (plan {}): {}", source.planId(),
                        e.getMessage());
            }
        }
        PlanRequest request = PlanReplanner.request(source.tasks(), creditBySubject(current, null), dayCaps, today);
        if (request == null) return new ReplanAdvice(false, source.planId(), source.planName(), status, null);
        try {
            PlanResponse proposal = calculator.calculate(request, today);
            return new ReplanAdvice(!proposal.days().isEmpty(), source.planId(), source.planName(), status, proposal);
        } catch (IllegalArgumentException | ArithmeticException e) {
            // 다시 나눌 수 없는 계획(기간이 너무 짧음 등)은 추천하지 않는다.
            log.warn("재편성 계산 실패 (plan {}): {}", source.planId(), e.getMessage());
            return new ReplanAdvice(false, source.planId(), source.planName(), status, null);
        }
    }

    /**
     * 사용자가 고른 밀린 이유로 AI 가 원인과 다시 짠 일정을 설명한다. 숫자는 Java 계산값이고 NumberGuard 로 확인한다.
     *
     * @param reason BUSY / HARD / CONDITION / OTHER
     * @param detail 자유 입력 (없으면 null)
     */
    public ReplanAdvisor.Advice explain(long userId, LocalDate today, String reason, String detail) {
        ReplanAdvice advice = advise(userId, today, false, false);
        if (!advice.needed() || advice.proposal() == null || advice.planId() == null)
            throw new ChatException(ErrorCode.INVALID_REQUEST, "지금은 다시 짤 일정이 없습니다.");
        var explained = replanAdvisor.advise(ReplanAdvisor.Reason.of(reason), detail, advice.status(),
                advice.proposal(), StudyProgressBrief.read(planStore, userId, today));
        shownAdvice.put(userId, new ShownAdvice(advice.planId(), explained));
        return explained;
    }

    /** 추천을 받아들인다: 다시 계산한 일정을 새 계획으로 저장해 바로 쓰고, 쓰던 계획은 목록에 보관한다. */
    public Map<String, Object> accept(long userId, LocalDate today, boolean force) {
        ChatPlanStore.ReplanSource source = planStore.findActiveForReplan(userId);
        ReplanAdvice advice = advise(userId, today, false, force);
        if (source == null || !advice.needed() || advice.proposal() == null || advice.proposal().days().isEmpty())
            throw new ChatException(ErrorCode.INVALID_REQUEST, "지금은 다시 짤 일정이 없습니다.");
        Map<String, Long> subjectIds = new HashMap<>();
        for (PlanReplanner.PlannedTask t : source.tasks())
            if (t.subjectId() != null)
                subjectIds.put(PlanReplanner.goalKey(t.certificationName()) + "|" + t.subjectName(), t.subjectId());
        PlanResponse proposal = advice.proposal();
        // 다시 나눈 계획은 쓰던 계획의 이름과 구분(AI/직접)을 그대로 이어받는다.
        // [12-02] 오늘 분량과 오늘 한 기록을 새 계획으로 그대로 옮긴다. [12-05] 저장과 한 트랜잭션.
        long planId = planStore.saveReplan(userId, proposal, subjectIds, proposal.weekdayMinutes(),
                planStore.isManual(userId, source.planId()), source.planName(), source.planId(),
                advice.keepsToday() ? today : null);
        // [12-02] 이 계획의 AI 설명을 봤으면 이유와 설명을 함께 남긴다.
        ShownAdvice shown = shownAdvice.remove(userId);
        var explained = shown != null && shown.planId() == source.planId() ? shown.advice() : null;
        String result = "남은 " + proposal.totalRemainingMinutes() + "분을 " + proposal.days().size() + "일에 다시 배정"
                + (proposal.totalShortfallMinutes() > 0
                ? " (" + proposal.totalShortfallMinutes() + "분은 기간 안에 배정하지 못함)" : "");
        if (explained == null) planStore.recordProposal(userId, source.planId(), planId, note(advice.status()), result);
        else planStore.recordProposal(userId, source.planId(), planId,
                "[" + explained.reasonLabel() + (explained.detail() == null ? "" : ": " + explained.detail()) + "] "
                        + note(advice.status()),
                result + "\n" + explained.analysis() + "\n" + explained.plan() + "\n- "
                        + String.join("\n- ", explained.tips()), explained.modelName());
        return Map.of("planId", planId, "days", proposal.days().size());
    }

    /** 추천을 거절한다: 기록만 남기고 한동안 다시 묻지 않는다. */
    public void dismiss(long userId, LocalDate today) {
        ChatPlanStore.ReplanSource source = planStore.findActiveForReplan(userId);
        if (source == null) return;
        PlanReplanner.Status status = PlanReplanner.status(source.tasks(),
                planStore.creditedMinutes(userId, source.planId(), today), today);
        planStore.recordProposal(userId, source.planId(), null, note(status), null);
    }

    /** "자격증|과목" → 오늘 할 일의 배정 시간 합 (오늘 할 일은 새 계획으로 그대로 옮겨진다). */
    public static Map<String, Integer> reservedToday(List<ChatPlanStore.Task> tasks, LocalDate today) {
        Map<String, Integer> reserved = new HashMap<>();
        for (ChatPlanStore.Task t : tasks)
            if (today.equals(t.date()))
                reserved.merge(t.certificationName() + "|" + t.subjectName(), Math.max(0, t.minutes()), Integer::sum);
        return reserved;
    }

    /**
     * "자격증|과목" → 다시 나눌 양에서 뺄 시간: 연결한 기록 전부(넘친 시간 포함) + 조기 완료로 한 것으로 치는 시간.
     *
     * @param skipDate 이 날짜의 할 일은 빼고 센다 (새 계획으로 옮겨지는 오늘 할 일). null 이면 전부.
     */
    public static Map<String, Integer> creditBySubject(List<ChatPlanStore.Task> tasks, LocalDate skipDate) {
        Map<String, Integer> credit = new HashMap<>();
        for (ChatPlanStore.Task t : tasks) {
            if (skipDate != null && skipDate.equals(t.date())) continue;
            int done = Math.max(0, t.doneMinutes());
            int early = t.completed() ? Math.max(0, t.minutes() - done) : 0;
            if (done + early > 0) credit.merge(t.certificationName() + "|" + t.subjectName(), done + early, Integer::sum);
        }
        return credit;
    }

    /** 추천 기록에 남기는 한 줄 (얼마나 밀렸는가) */
    private static String note(PlanReplanner.Status s) {
        return "어제까지 계획 " + s.dueMinutes() + "분 중 " + s.doneMinutes() + "분 진행, " + s.behindMinutes()
                + "분 밀림 (전체 " + s.totalMinutes() + "분의 " + s.behindPercent() + "%, 기준 "
                + s.thresholdPercent() + "%)";
    }
}
