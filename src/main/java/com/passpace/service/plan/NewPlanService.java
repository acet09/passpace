package com.passpace.service.plan;

import com.passpace.controller.MultiGoalPlannerController.CatalogResponse;
import com.passpace.controller.MultiGoalPlannerController.ChatPlanPreviewResponse;
import com.passpace.controller.MultiGoalPlannerController.GoalCatalog;
import com.passpace.controller.MultiGoalPlannerController.SubjectCatalog;
import com.passpace.error.ErrorCode;
import com.passpace.error.exception.ChatException;
import com.passpace.jwt.JwtPrincipal;
import com.passpace.repository.ChatPlanStore;
import com.passpace.repository.ChatRepository;
import com.passpace.service.MultiGoalPlanCalculator;
import com.passpace.service.MultiGoalPlanCalculator.PlanRequest;
import com.passpace.service.MultiGoalPlanCalculator.PlanResponse;
import com.passpace.util.KoreaClock;
import org.springframework.stereotype.Service;

import java.time.LocalDate;
import java.util.ArrayList;
import java.util.HashMap;
import java.util.List;
import java.util.Map;

/**
 * [동건] 새 계획 만들기: 미리보기 → (쓰던 계획과 비교) → 저장.
 * 직접 짜기 화면과 상담의 계획 카드가 같은 길을 쓴다.
 *
 *   앱의 요청 → PlanCatalogService.withServerHours (검증 + 서버 기준시간) → MultiGoalPlanCalculator → 저장/응답
 *
 * 앱이 보낸 계산 결과는 믿지 않는다: 저장할 때도 같은 요청으로 다시 계산한다.
 * [12-06] ReviewBasedPlannerController 안에 있던 코드를 그대로 옮겼다 (컨트롤러는 요청만 받는다).
 */
@Service
public class NewPlanService {

    private final PlanCatalogService catalogs;
    private final ChatRepository chatRepository;
    private final ChatPlanStore planStore;
    private final MultiGoalPlanCalculator calculator = new MultiGoalPlanCalculator();

    public NewPlanService(PlanCatalogService catalogs, ChatRepository chatRepository, ChatPlanStore planStore) {
        this.catalogs = catalogs;
        this.chatRepository = chatRepository;
        this.planStore = planStore;
    }

    /** 미리보기: 계산한 계획 + 지금 쓰는 계획과의 차이 (앱이 두 계획을 직접 맞대지 않는다). */
    public PlanResponse preview(JwtPrincipal loginUser, PlanRequest plan) {
        LocalDate today = KoreaClock.today();
        PlanResponse result = calculate(plan, catalogs.catalog(loginUser), today);
        return result.withComparison(compare(planStore.findActive(loginUser.getUserId()), result, today));
    }

    /** 상담의 계획 카드 미리보기: 계산한 계획의 요약을 대화방에도 남긴다. */
    public ChatPlanPreviewResponse previewForChat(JwtPrincipal loginUser, long conId, PlanRequest plan) {
        if (!chatRepository.isOwner(conId, loginUser.getUserId()))
            throw new ChatException(ErrorCode.FORBIDDEN_ACCESS, "본인 대화방만 수정할 수 있습니다.");
        CatalogResponse catalog = catalogs.catalog(loginUser);
        PlanResponse result = calculate(plan, catalog, KoreaClock.today());
        String answer = summarize(result, catalog.goals());
        chatRepository.insertMessage(conId, "assistant", answer);
        return new ChatPlanPreviewResponse(result, answer);
    }

    /**
     * 저장: 같은 요청으로 다시 계산해서 저장한다.
     *
     * @param activate true 면 바로 사용하고 쓰던 계획은 목록에 보관, false 면 목록에만 추가
     * @param manual   "학습계획 만들기" 화면에서 직접 짠 계획인가
     * @param compared 미리보기에서 비교한 계획(comparison.token). 바로 사용할 때 그사이 쓰던 계획이 바뀌었으면
     *                 저장하지 않고 다시 확인하게 한다. null 이면 검사하지 않는다.
     */
    public Map<String, Object> save(JwtPrincipal loginUser, PlanRequest plan, boolean activate, boolean manual,
                                    String name, String compared) {
        CatalogResponse catalog = catalogs.catalog(loginUser);
        PlanResponse result = calculate(plan, catalog, KoreaClock.today());
        // [12-06] 시험일까지 다 넣지 못하는 계획은 저장하지 않는다 (못 넣은 과목이 소리 없이 빠지지 않게).
        String infeasible = infeasibleReason(result);
        if (infeasible != null) throw new ChatException(ErrorCode.INVALID_REQUEST, infeasible);
        Map<String, Long> subjectIds = new HashMap<>();
        for (GoalCatalog g : catalog.goals())
            for (SubjectCatalog s : g.subjects())
                if (s.subjectId() != null) subjectIds.put(g.key() + "|" + s.name(), s.subjectId());
        // 요일별 가능시간을 계획과 함께 남긴다 (밀렸을 때 같은 요일·같은 시간으로 다시 짜기 위해).
        Map<Integer, Integer> dayCaps = result.weekdayMinutes();
        if (dayCaps == null) {
            dayCaps = new java.util.TreeMap<>();
            for (int day : plan.studyWeekdays() == null ? List.of(1, 2, 3, 4, 5, 6, 7) : plan.studyWeekdays())
                dayCaps.put(day, result.dailyMinutes());
        }
        long planId;
        try {
            // [12-05] 비교한 계획이 그대로인지는 저장과 같은 잠금 안에서 확인한다 (확인과 저장 사이에 끼어들지 못하게).
            planId = planStore.save(loginUser.getUserId(), result, subjectIds, activate, dayCaps, manual, name, compared);
        } catch (ChatPlanStore.PlanChangedException e) {
            throw new ChatException(ErrorCode.DATA_INTEGRITY_VIOLATION, e.getMessage());
        }
        return Map.of("planId", planId, "days", result.days().size(),
                "totalMinutes", result.totalRemainingMinutes() - result.totalShortfallMinutes(),
                "active", activate);
    }

    /** 요청 검증 + 서버 기준시간으로 바꾼 뒤 계산한다. 계산 중 넘침은 잘못된 요청으로 알린다. */
    private PlanResponse calculate(PlanRequest plan, CatalogResponse catalog, LocalDate today) {
        try {
            return calculator.calculate(PlanCatalogService.withServerHours(plan, catalog.goals()), today);
        } catch (ArithmeticException e) {
            throw new ChatException(ErrorCode.INVALID_REQUEST, e.getMessage());
        }
    }

    /**
     * 저장하면 안 되는 계획이면 그 이유(안내 문장), 저장해도 되면 null.
     * 시간이 모자라 시험일 전까지 배정하지 못한 분량이 있으면 저장하지 않는다.
     */
    public static String infeasibleReason(PlanResponse result) {
        if (result.feasible()) return null;
        StringBuilder text = new StringBuilder("이 시간으로는 시험일 전까지 모든 과목을 배정할 수 없어 저장하지 않았어요. ")
                .append("하루 공부시간을 늘리거나, 공부 기간·시험일을 조정하거나, 함께 할 자격증을 줄여 주세요.");
        if (result.shortageAdvice() != null) text.append('\n').append(result.shortageAdvice());
        return text.toString();
    }

    /** 지금 쓰는 계획(없으면 null)과 새 계획(null 이면 빈 계획)을 날짜·자격증·과목별로 맞댄다. */
    public static MultiGoalPlanCalculator.ScheduleComparison compare(ChatPlanStore.SavedPlan saved, PlanResponse next) {
        return compare(saved, next, null);
    }

    /**
     * @param today 이 날짜 전의 칸은 "변경 상세"에 넣지 않는다 (새 계획은 오늘부터라, 쓰던 계획의 지난 날짜가
     *              전부 "제외"로 나오던 것을 막는다). 합계(before)에는 그대로 들어간다. null 이면 전부 넣는다.
     */
    public static MultiGoalPlanCalculator.ScheduleComparison compare(ChatPlanStore.SavedPlan saved, PlanResponse next,
                                                                    LocalDate today) {
        record Key(LocalDate date, String certificationName, String subjectName) { }
        java.util.Comparator<Key> order = java.util.Comparator.comparing(Key::date)
                .thenComparing(Key::certificationName).thenComparing(Key::subjectName);
        java.util.TreeMap<Key, int[]> cells = new java.util.TreeMap<>(order);
        int before = 0, after = 0;
        if (saved != null)
            for (ChatPlanStore.Task t : saved.tasks()) {
                before += t.minutes();
                // 날짜가 없는 할 일과 지난 날짜는 날짜별 비교에 넣지 않는다.
                if (t.date() == null || (today != null && t.date().isBefore(today))) continue;
                cells.computeIfAbsent(new Key(t.date(), t.certificationName() == null ? "" : t.certificationName(),
                        t.subjectName() == null ? "" : t.subjectName()), k -> new int[2])[0] += t.minutes();
            }
        if (next != null)
            for (MultiGoalPlanCalculator.DaySchedule day : next.days())
                for (MultiGoalPlanCalculator.Allocation a : day.allocations()) {
                    cells.computeIfAbsent(new Key(day.date(), a.certificationName() == null ? "" : a.certificationName(),
                            a.subjectName() == null ? "" : a.subjectName()), k -> new int[2])[1] += a.minutes();
                    after += a.minutes();
                }
        List<MultiGoalPlanCalculator.ScheduleChange> changes = new ArrayList<>();
        int added = 0, removed = 0;
        for (Map.Entry<Key, int[]> cell : cells.entrySet()) {
            int was = cell.getValue()[0], now = cell.getValue()[1];
            if (was == now) continue;
            if (was == 0) added++;
            else if (now == 0) removed++;
            changes.add(new MultiGoalPlanCalculator.ScheduleChange(cell.getKey().date(),
                    cell.getKey().certificationName(), cell.getKey().subjectName(), was, now));
        }
        return new MultiGoalPlanCalculator.ScheduleComparison(saved == null ? null : saved.planId(),
                saved == null ? null : saved.versionNo(), before, after, added, removed,
                changes.size() - added - removed, List.copyOf(changes));
    }

    /** 상담 대화방에 남기는 계획 요약 (자격증별 기간·남은 시간·기준시간의 근거) */
    public static String summarize(PlanResponse result, List<GoalCatalog> catalog) {
        Map<String, GoalCatalog> byKey = new HashMap<>();
        for (GoalCatalog g : catalog) byKey.put(g.key(), g);
        StringBuilder sb = new StringBuilder("다중 자격증 자동 학습계획 (Java 계산)\n");
        sb.append(result.weekdayMinutes() == null ? "하루 총 " + result.dailyMinutes() + "분"
                        : "요일별 " + MultiGoalPlanCalculator.weekdayMinutesLabel(result.weekdayMinutes()))
                .append(" / 남은 학습량 ")
                .append(PlanCatalogService.hoursText(result.totalRemainingMinutes() / 60.0)).append("시간\n");
        for (var goal : result.goals()) {
            GoalCatalog known = byKey.get(goal.key());
            boolean fromReviews = known != null && PlanCatalogService.isReviewBased(known);
            sb.append(goal.certificationName()).append(" / 시작일 ").append(goal.startDate())
                    .append(" / 목표일 ").append(goal.examDate())
                    .append(" / 남은 ").append(PlanCatalogService.hoursText(goal.remainingMinutes() / 60.0)).append("시간")
                    .append(goal.dailyMinutes() == null ? "" : " / 하루 최대 " + goal.dailyMinutes() + "분")
                    .append(" / 기준시간: ")
                    .append(fromReviews
                            ? PlanCatalogService.groupLabel(known) + " 합격 후기 " + known.evidence().baselineAuthors()
                            + "건 실측 평균 " + PlanCatalogService.hoursText(known.evidence().referenceTotalHours()) + "시간"
                            : "소수 후기 기반 잠정 추정치")
                    .append("\n");
            // 과목별 평균 학습시간 × 이해도 가중치 = 계획에 넣은 시간
            for (var subject : goal.subjects()) {
                sb.append("  · ").append(subject.name()).append(": ")
                        .append(fromReviews ? "후기 평균 " : "잠정 ")
                        .append(PlanCatalogService.hoursText(subject.baseHours()))
                        .append("시간 × 이해도 ").append(subject.weight()).append(" → 30분 단위로 올려 ")
                        .append(PlanCatalogService.hoursText(subject.remainingMinutes() / 60.0)).append("시간\n");
            }
        }
        if (!result.feasible()) sb.append("현재 가능시간으로 모두 완료하기 어려워 일정 조정이 필요합니다.\n");
        sb.append("2027년 목표일은 2026년 공고의 월/일을 옮긴 가상 날짜일 수 있으며 공식 시험일이 아닙니다. ")
                .append("과목별 시간은 총 평균을 잠정 과목 비율로 나눈 값입니다.");
        return sb.toString();
    }
}
