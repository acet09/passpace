package com.passpace.service;

import com.passpace.controller.MultiGoalPlannerController.GoalCatalog;
import com.passpace.dto.cert.CertificationViews.CertSummary;
import com.passpace.dto.cert.CertificationViews.NextEvent;
import com.passpace.repository.ChatPlanStore;
import org.junit.jupiter.api.Test;

import java.time.LocalDate;
import java.util.List;

import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.junit.jupiter.api.Assertions.assertFalse;
import static org.junit.jupiter.api.Assertions.assertNull;
import static org.junit.jupiter.api.Assertions.assertTrue;

/** [12-05 동건] 앱에서 서버로 옮긴 규칙들. 앱은 이 값들을 받아 그대로 보여 준다. */
class MovedFromAppRulesTest {

    @Test
    void shortageAdviceCoversEveryCaseTheAppUsedToBuild() {
        // 부족 없음
        assertNull(MultiGoalPlanCalculator.shortageAdvice(0, 60, 120, 0, false));
        // 올림 때문에 모자람: 요일별 시간 / 하루 최소 시간을 아는 경우 / 모르는 경우
        assertEquals("과목별 시간 30분 단위 올림으로 1시간 30분 증가 · 그중 30분 미배정\n공부하는 날마다 30분씩 더 배정 권장",
                MultiGoalPlanCalculator.shortageAdvice(30, 90, 150, 30, true));
        assertEquals("과목별 시간 30분 단위 올림으로 1시간 증가 · 그중 1시간 미배정\n하루 2시간 30분으로 늘리면 전부 배정 가능",
                MultiGoalPlanCalculator.shortageAdvice(60, 60, 150, 30, false));
        assertTrue(MultiGoalPlanCalculator.shortageAdvice(30, 60, 0, 0, false).endsWith("하루 시간을 30분 더 배정 권장"));
        // 올림과 상관없이 모자람
        assertEquals("현재 일정은 학습시간이 부족합니다. 공부하는 날마다 약 45분씩 더 필요해요.",
                MultiGoalPlanCalculator.shortageAdvice(600, 60, 180, 45, true));
        assertEquals("현재 일정은 학습시간이 부족합니다. 하루 합계로 최소 180분이 필요합니다.",
                MultiGoalPlanCalculator.shortageAdvice(600, 60, 180, 60, false));
        assertEquals("현재 입력으로는 10시간을 배정하지 못했어요. 하루 시간을 늘리거나 끝낼 날짜를 조정해 주세요.",
                MultiGoalPlanCalculator.shortageAdvice(600, 60, 0, 0, false));
    }

    @Test
    void creditedMinutesCapsAtAllocationAndCountsEarlyCompletionInFull() {
        LocalDate day = LocalDate.of(2026, 12, 5);
        assertEquals(20, new ChatPlanStore.Task(day, "SQLD", "SQL 기본", 60, 1, null, 20, false).creditedMinutes());
        assertEquals(60, new ChatPlanStore.Task(day, "SQLD", "SQL 기본", 60, 1, null, 120, false).creditedMinutes());
        assertEquals(60, new ChatPlanStore.Task(day, "SQLD", "SQL 기본", 60, 1, null, 3, true).creditedMinutes());
        assertEquals(0, new ChatPlanStore.Task(day, "SQLD", "SQL 기본", 60, 1).creditedMinutes());
    }

    @Test
    void certificateTypeLabelDoesNotCallEveryPrivateCertificateNationallyRecognized() {
        assertEquals("국가기술", label("국가기술자격(기사)"));
        assertEquals("국가기술", label("국가기술자격(기능사)"));
        assertEquals("국가공인", label("국가공인 민간자격"));
        assertEquals("국제", label("국제 자격(민간)"));
        assertEquals("민간", label("등록 민간자격"));
        assertNull(label(null));
    }

    @Test
    void registrationWithinAWeekIsUrgentButExamsAreNot() {
        assertTrue(event("REG_OPEN", 7).urgent());
        assertTrue(event("REG_START", 0).urgent());
        assertFalse(event("REG_START", 8).urgent());
        assertFalse(event("EXAM", 1).urgent());
    }

    @Test
    void catalogCarriesTheCertificateNumberOnlyForDatabaseEntries() {
        assertEquals(3L, catalog("db-3-WRITTEN").certificationId());
        assertEquals(12L, catalog("db-12-PRACTICAL").certificationId());
        assertNull(catalog("demo-SQLD-WRITTEN").certificationId());
    }

    @Test
    void overdueListsUnfinishedPastTasksAndTurnsStaleOnTheThirdDay() {
        LocalDate today = LocalDate.of(2026, 12, 5);
        List<ChatPlanStore.Task> tasks = List.of(
                new ChatPlanStore.Task(today.minusDays(2), "SQLD", "모델링", 60, 1, null, 20, false),   // 40분 남음
                new ChatPlanStore.Task(today.minusDays(2), "SQLD", "SQL 기본", 60, 2, null, 90, false), // 다 함
                new ChatPlanStore.Task(today.minusDays(1), "SQLD", "SQL 활용", 60, 3, null, 3, true),   // 조기 완료
                new ChatPlanStore.Task(today.minusDays(1), "SQLD", "튜닝", 30, 4, null, 0, false),      // 30분 남음
                new ChatPlanStore.Task(today, "SQLD", "오늘", 60, 5, null, 0, false));                   // 오늘 것은 밀린 게 아님
        ChatPlanStore.Overdue late = ChatPlanStore.Overdue.of(tasks, today);
        assertEquals(List.of(1L, 4L), late.taskIds());
        assertEquals(70, late.remainingMinutes());
        assertEquals(2, late.days());
        assertFalse(late.stale());
        assertTrue(ChatPlanStore.Overdue.of(tasks, today.plusDays(1)).stale());
        assertEquals(List.of(), ChatPlanStore.Overdue.of(List.of(), today).taskIds());
    }

    @Test
    void movedTasksAreClassifiedByDirection() {
        LocalDate day = LocalDate.of(2026, 12, 5);
        assertEquals("PULLED_AHEAD",
                new ChatPlanStore.Task(day, "SQLD", "모델링", 60, 1, day.plusDays(2), 0, false).moveKind());
        assertEquals("BROUGHT_FORWARD",
                new ChatPlanStore.Task(day, "SQLD", "모델링", 60, 1, day.minusDays(2), 0, false).moveKind());
        assertNull(new ChatPlanStore.Task(day, "SQLD", "모델링", 60, 1).moveKind());
    }

    /** 위 값들은 레코드의 칸이 아니라 계산해서 붙이는 값이라, 응답 JSON 에 실제로 실리는지 따로 확인한다 */
    @Test
    void derivedValuesAreWrittenIntoTheResponseJson() throws Exception {
        com.fasterxml.jackson.databind.ObjectMapper json = new com.fasterxml.jackson.databind.ObjectMapper()
                .findAndRegisterModules();
        assertTrue(json.writeValueAsString(new ChatPlanStore.Task(LocalDate.of(2026, 12, 5), "SQLD", "SQL 기본", 60, 1,
                null, 20, false)).contains("\"creditedMinutes\":20"));
        assertTrue(json.writeValueAsString(event("REG_OPEN", 3)).contains("\"urgent\":true"));
        assertTrue(json.writeValueAsString(catalog("db-3-WRITTEN")).contains("\"certificationId\":3"));
        String summary = json.writeValueAsString(new CertSummary(1, "이름", "등록 민간자격", null, null, null, null,
                List.of(), false, null));
        assertTrue(summary.contains("\"certTypeLabel\":\"민간\""), summary);
    }

    private static String label(String type) {
        return new CertSummary(1, "이름", type, null, null, null, null, List.of(), false, null).certTypeLabel();
    }

    private static NextEvent event(String kind, long dDay) {
        return new NextEvent(kind, "", LocalDate.of(2027, 1, 1), dDay, "WRITTEN", 2027, 1, false);
    }

    private static GoalCatalog catalog(String key) {
        return new GoalCatalog(key, "이름", "WRITTEN", false, List.of(), null, null, null, null, null);
    }
}
