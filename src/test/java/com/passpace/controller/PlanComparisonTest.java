package com.passpace.controller;

import com.passpace.repository.ChatPlanStore;
import com.passpace.service.MultiGoalPlanCalculator.Allocation;
import com.passpace.service.MultiGoalPlanCalculator.DaySchedule;
import com.passpace.service.MultiGoalPlanCalculator.PlanResponse;
import com.passpace.service.MultiGoalPlanCalculator.ScheduleComparison;
import com.passpace.service.plan.NewPlanService;
import com.passpace.service.plan.ReplanService;
import org.junit.jupiter.api.Test;

import java.time.LocalDate;
import java.util.List;

import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.junit.jupiter.api.Assertions.assertNull;

/** [12-05 동건] 지금 쓰는 계획과 새 계획의 차이 (예전에는 앱이 계산했다). */
class PlanComparisonTest {

    private static final LocalDate D15 = LocalDate.of(2026, 11, 15), D16 = D15.plusDays(1), D17 = D15.plusDays(2);

    private static PlanResponse next() {
        return new PlanResponse(D15, 120, 200, 10, 0, 0, false, List.of(), List.of(), List.of(
                new DaySchedule(D15, 120, 110, List.of(
                        new Allocation("k", "SQLD", "모델링", 60),
                        new Allocation("k", "SQLD", "SQL 활용", 50))),
                new DaySchedule(D17, 120, 45, List.of(new Allocation("k", "정보처리기사", "소프트웨어", 45)))),
                List.of(), null, 0, 0, List.of(), false, 0, null, List.of(), null);
    }

    @Test
    void sumsDuplicateSubjectsAndTellsAddedRemovedAndAdjustedApart() {
        ChatPlanStore.SavedPlan old = new ChatPlanStore.SavedPlan(1, "기존", 4, D15, D15.plusDays(5), List.of(
                new ChatPlanStore.Task(D15, "SQLD", "모델링", 20, 1),
                new ChatPlanStore.Task(D15, "SQLD", "모델링", 40, 2),
                new ChatPlanStore.Task(D15, "SQLD", "SQL 활용", 30, 3),
                new ChatPlanStore.Task(D16, "정보처리기사", "소프트웨어", 45, 4)), false);
        ScheduleComparison diff = NewPlanService.compare(old, next());
        assertEquals(135, diff.beforeMinutes());
        assertEquals(155, diff.afterMinutes());
        assertEquals(1, diff.added());
        assertEquals(1, diff.removed());
        assertEquals(1, diff.adjusted());
        assertEquals(List.of(D15, D16, D17), diff.changes().stream().map(c -> c.date()).toList());
        assertEquals(30, diff.changes().get(0).before());
        assertEquals(50, diff.changes().get(0).after());
        assertEquals("1:4", diff.token());
    }

    @Test
    void firstPlanHasNothingToCompareWith() {
        ScheduleComparison diff = NewPlanService.compare(null, next());
        assertNull(diff.planId());
        assertEquals("none", diff.token());
        assertEquals(0, diff.beforeMinutes());
        assertEquals(155, diff.afterMinutes());
        assertEquals(3, diff.added());
    }

    @Test
    void pastDaysOfTheOldPlanAreNotListedAsRemoved() {
        ChatPlanStore.SavedPlan old = new ChatPlanStore.SavedPlan(1, "기존", 4, D15.minusDays(3), D17, List.of(
                new ChatPlanStore.Task(D15.minusDays(3), "SQLD", "모델링", 60, 1),
                new ChatPlanStore.Task(D15.minusDays(1), "SQLD", "모델링", 60, 2),
                new ChatPlanStore.Task(null, "SQLD", "모델링", 30, 5),
                new ChatPlanStore.Task(D16, "정보처리기사", null, 45, 4)), false);
        ScheduleComparison diff = NewPlanService.compare(old, next(), D15);
        // 합계에는 지난 날짜도 들어가지만, 변경 상세에는 오늘(D15)부터만 나온다.
        assertEquals(195, diff.beforeMinutes());
        assertEquals(List.of(D15, D15, D16, D17), diff.changes().stream().map(c -> c.date()).toList());
        assertEquals(1, diff.removed());
        assertEquals(3, diff.added());
    }

    /** 오늘 할 일을 새 계획으로 옮기고 내일부터 다시 나눌 때, 내일부터 배정할 양 (과목별). */
    private static java.util.Map<String, Integer> laterMinutes(List<ChatPlanStore.Task> old) {
        var tasks = ChatPlanStore.withCarry(old);
        var credit = ReplanService.creditBySubject(tasks, D15);
        var reserved = ReplanService.reservedToday(tasks, D15);
        java.util.Map<String, Integer> later = new java.util.TreeMap<>();
        for (var t : tasks) later.merge(t.certificationName() + "|" + t.subjectName(), t.minutes(), Integer::sum);
        later.replaceAll((k, v) -> Math.max(0, v - credit.getOrDefault(k, 0) - reserved.getOrDefault(k, 0)));
        return later;
    }

    @Test
    void earlyCompletedTodayTaskIsNotSubtractedTwice() {
        // 오늘 모델링 60분 중 3분 하고 조기 완료 → 새 계획에서도 완료라 내일부터 나눌 모델링은 0.
        // SQL 활용: 오늘 60(20분 함, 새 계획에서 40 남음) + 내일 60 → 내일부터 60.
        assertEquals(java.util.Map.of("SQLD|모델링", 0, "SQLD|SQL 활용", 60), laterMinutes(List.of(
                new ChatPlanStore.Task(D15, "SQLD", "모델링", 60, 1, null, 3, true),
                new ChatPlanStore.Task(D15, "SQLD", "SQL 활용", 60, 2, null, 20, false),
                new ChatPlanStore.Task(D16, "SQLD", "SQL 활용", 60, 3, null, 0, false))));
    }

    @Test
    void timeOverflowingTodayIsCountedOnceAfterReplanning() {
        // 오늘 60분에 90분 함 + 내일 60분. 넘친 30분은 새 계획에서 내일 분량으로 넘어가므로
        // 내일부터 나눌 양은 60 (여기서도 30을 빼면 남은 30분이 사라진다).
        assertEquals(java.util.Map.of("SQLD|모델링", 60), laterMinutes(List.of(
                new ChatPlanStore.Task(D15, "SQLD", "모델링", 60, 1, null, 90, false),
                new ChatPlanStore.Task(D16, "SQLD", "모델링", 60, 2, null, 0, false))));
    }

    @Test
    void timeCarriedIntoTodayFromAnEarlierDayIsNotLost() {
        // 어제 60분에 90분 함(옛 계획에 남음) → 오늘 분량에 30분 넘어옴. 오늘 60 + 내일 60.
        // 실제로 남은 양 = 180 − 90 = 90 = 오늘 60(새 계획에선 넘어온 시간 없음) + 내일부터 30.
        assertEquals(java.util.Map.of("SQLD|모델링", 30), laterMinutes(List.of(
                new ChatPlanStore.Task(D15.minusDays(1), "SQLD", "모델링", 60, 1, null, 90, false),
                new ChatPlanStore.Task(D15, "SQLD", "모델링", 60, 2, null, 0, false),
                new ChatPlanStore.Task(D16, "SQLD", "모델링", 60, 3, null, 0, false))));
    }
}
