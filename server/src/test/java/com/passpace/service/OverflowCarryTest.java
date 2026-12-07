package com.passpace.service;

import com.passpace.repository.ChatPlanStore;
import com.passpace.repository.ChatPlanStore.Task;
import org.junit.jupiter.api.Test;

import java.time.LocalDate;
import java.util.List;

import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.junit.jupiter.api.Assertions.assertNull;
import static org.junit.jupiter.api.Assertions.assertTrue;

/**
 * [12-05 동건] 넘친 공부 시간 넘기기: 배정보다 많이 기록한 시간은 같은 과목의 다른 분량으로 넘어간다.
 * (과목 연결 없이 기록했다가 나중에 한 할 일에 연결해 배정 시간을 넘겨도 진행률이 버려지지 않게.)
 */
class OverflowCarryTest {

    private static final LocalDate D5 = LocalDate.of(2026, 12, 5), D11 = LocalDate.of(2026, 12, 11),
            D15 = LocalDate.of(2026, 12, 15);

    private static Task task(LocalDate date, String subject, int minutes, long id, int done, boolean completed) {
        return new Task(date, "SQLD", subject, minutes, id, null, done, completed);
    }

    @Test
    void excessFlowsToTheNextPortionOfTheSameSubject() {
        List<Task> tasks = ChatPlanStore.withCarry(List.of(
                task(D5, "모델링", 60, 1, 90, false),
                task(D11, "모델링", 90, 2, 0, false),
                task(D15, "모델링", 60, 3, 0, false)));
        assertEquals(List.of(0, 30, 0), tasks.stream().map(Task::carriedInMinutes).toList());
        assertEquals(List.of(60, 30, 0), tasks.stream().map(Task::creditedMinutes).toList());
        assertEquals(90, tasks.get(0).doneMinutes());   // 기록 합은 그대로
        assertEquals(90, ChatPlanStore.credited(tasks, null));
        assertEquals(60, ChatPlanStore.credited(tasks, D11));
    }

    @Test
    void excessFillsEarlierUnfinishedPortionsFirstAndSpillsOn() {
        // 오늘(D15) 분량에 200분 기록 → 밀린 D5(남은 40), D11(남은 60) 순서로 채우고 나머지는 버린다.
        List<Task> tasks = ChatPlanStore.withCarry(List.of(
                task(D5, "모델링", 60, 1, 20, false),
                task(D11, "모델링", 60, 2, 0, false),
                task(D15, "모델링", 60, 3, 200, false)));
        assertEquals(List.of(40, 60, 0), tasks.stream().map(Task::carriedInMinutes).toList());
        assertEquals(180, ChatPlanStore.credited(tasks, null));
        // 다 채워졌으므로 밀린 학습이 없다.
        assertTrue(ChatPlanStore.Overdue.of(tasks, D15).taskIds().isEmpty());
    }

    @Test
    void subjectsAndCertificationsAreNotMixed() {
        List<Task> tasks = ChatPlanStore.withCarry(List.of(
                task(D5, "모델링", 60, 1, 120, false),
                task(D11, "SQL 활용", 60, 2, 0, false),
                new Task(D11, "ADsP", "모델링", 60, 3, null, 0, false)));
        assertEquals(List.of(0, 0, 0), tasks.stream().map(Task::carriedInMinutes).toList());
        assertEquals(60, ChatPlanStore.credited(tasks, null));
    }

    @Test
    void earlyCompletedPortionsReceiveNothingAndGiveOnlyRealExcess() {
        List<Task> tasks = ChatPlanStore.withCarry(List.of(
                task(D5, "모델링", 60, 1, 3, true),      // 조기 완료: 받지 않는다, 줄 것도 없다
                task(D11, "모델링", 60, 2, 80, true),    // 완료 + 20분 넘침: 20분만 내준다
                task(D15, "모델링", 60, 3, 10, false)));
        assertEquals(List.of(0, 0, 20), tasks.stream().map(Task::carriedInMinutes).toList());
        assertEquals(List.of(60, 60, 30), tasks.stream().map(Task::creditedMinutes).toList());
    }

    @Test
    void recordLinkedLaterKeepsWorkingWhenPortionsArePushedOrPulled() {
        // [12-06] 실제 사용 순서: ① 과목 연결 없이 90분 기록 → 진행률에 안 들어감
        LocalDate d6 = D5.plusDays(1);
        List<Task> before = ChatPlanStore.withCarry(List.of(
                task(D5, "모델링", 60, 1, 0, false), task(D11, "모델링", 60, 2, 0, false),
                task(D15, "모델링", 60, 3, 0, false)));
        assertEquals(0, ChatPlanStore.credited(before, null));

        // ② 나중에 그 기록을 D5 분량에 연결 → D5 는 채워지고 넘친 30분은 다음 분량(D11)으로
        List<Task> linked = ChatPlanStore.withCarry(List.of(
                task(D5, "모델링", 60, 1, 90, false), task(D11, "모델링", 60, 2, 0, false),
                task(D15, "모델링", 60, 3, 0, false)));
        assertEquals(List.of(60, 30, 0), linked.stream().map(Task::creditedMinutes).toList());

        // ③ D11 분량을 D15 뒤(12/20)로 미룬다 → 넘친 30분은 이제 날짜가 빠른 D15 분량이 받는다 (버려지지 않는다)
        List<Task> pushed = ChatPlanStore.withCarry(List.of(
                task(D5, "모델링", 60, 1, 90, false), task(D15.plusDays(5), "모델링", 60, 2, 0, false),
                task(D15, "모델링", 60, 3, 0, false)));
        assertEquals(30, pushed.stream().filter(t -> t.taskId() == 3).findFirst().orElseThrow().carriedInMinutes());
        assertEquals(90, ChatPlanStore.credited(pushed, null));

        // ④ D15 분량을 오늘(12/6)로 당겨 40분 더 공부 → 넘어온 30분 + 40분 = 60분 채움, 남는 10분은 다음 분량으로
        List<Task> pulled = ChatPlanStore.withCarry(List.of(
                task(D5, "모델링", 60, 1, 90, false), task(D15.plusDays(5), "모델링", 60, 2, 0, false),
                task(d6, "모델링", 60, 3, 40, false)));
        assertEquals(60, pulled.stream().filter(t -> t.taskId() == 3).findFirst().orElseThrow().creditedMinutes());
        assertEquals(10, pulled.stream().filter(t -> t.taskId() == 2).findFirst().orElseThrow().carriedInMinutes());
        // 기록한 시간(130분)은 어디로 옮겨도 합계 그대로 인정된다.
        assertEquals(130, ChatPlanStore.credited(pulled, null));
    }

    @Test
    void nothingToCarryLeavesTasksAsTheyAre() {
        List<Task> tasks = List.of(task(D5, "모델링", 60, 1, 60, false), task(D11, "모델링", 60, 2, 10, false));
        assertEquals(tasks, ChatPlanStore.withCarry(tasks));
        assertEquals(0, tasks.get(1).carriedInMinutes());
    }

    @Test
    void overdueIgnoresTasksWithoutADateAndCountsCarriedMinutes() {
        List<Task> tasks = ChatPlanStore.withCarry(List.of(
                task(null, "모델링", 60, 9, 0, false),
                task(D5, "모델링", 60, 1, 0, false),
                task(D11, "모델링", 60, 2, 90, false)));
        // [12-06] 목록 순서와 상관없이 날짜가 빠른 분량부터 채운다: 넘친 30분은 D5 가 받고, 날짜 없는 할 일은 맨 뒤.
        assertEquals(List.of(0, 30, 0), tasks.stream().map(Task::carriedInMinutes).toList());
        ChatPlanStore.Overdue overdue = ChatPlanStore.Overdue.of(tasks, D15);
        assertEquals(List.of(1L), overdue.taskIds());
        assertEquals(30, overdue.remainingMinutes());
    }

    @Test
    void jsonCarriesTheNewField() throws Exception {
        String json = new com.fasterxml.jackson.databind.ObjectMapper()
                .registerModule(new com.fasterxml.jackson.datatype.jsr310.JavaTimeModule())
                .writeValueAsString(ChatPlanStore.withCarry(List.of(
                        task(D5, "모델링", 60, 1, 90, false), task(D11, "모델링", 90, 2, 0, false))).get(1));
        assertTrue(json.contains("\"carriedInMinutes\":30"), json);
        assertTrue(json.contains("\"creditedMinutes\":30"), json);
        assertTrue(json.contains("\"doneMinutes\":0"), json);
    }

    @Test
    void feasiblePlanHasNoShortageAdvice() {
        // 30분씩 더 배정해 전부 들어간 일정(shortage 0)에는 하루 최소 시간이 더 크더라도 부족 안내가 없다.
        assertNull(MultiGoalPlanCalculator.shortageAdvice(0, 60, 180, 45, true));
        assertNull(MultiGoalPlanCalculator.shortageAdvice(0, 60, 180, 60, false));
    }
}
