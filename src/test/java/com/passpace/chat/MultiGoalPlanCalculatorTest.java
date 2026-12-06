package com.passpace.chat;

import com.passpace.service.MultiGoalPlanCalculator;
import com.passpace.service.MultiGoalPlanCalculator.*;
import org.junit.jupiter.api.Test;

import java.time.LocalDate;
import java.util.List;

import static org.junit.jupiter.api.Assertions.*;

/** [동건] 통합 계획 기능 추가 테스트. 기존 ChatLogicTest는 수정하지 않는다. */
class MultiGoalPlanCalculatorTest {
    private static final LocalDate TODAY = LocalDate.of(2026, 11, 7);
    private final MultiGoalPlanCalculator calculator = new MultiGoalPlanCalculator();

    private SubjectInput sub(String name, double hours, int level, int progress, int spent) {
        return new SubjectInput(name, hours, level, progress, spent);
    }
    private GoalInput goal(String id, int days, SubjectInput... subs) {
        return new GoalInput(id, id, TODAY.plusDays(days), List.of(subs));
    }

    @Test
    void anyNumberOfCertificationsCanBePlannedTogether() {
        // [12-06] 자격증 수는 제한하지 않는다: 20개를 묶어도 계산하고, 시간이 넉넉하면 전부 배정한다.
        List<GoalInput> many = new java.util.ArrayList<>();
        for (int i = 1; i <= 20; i++) many.add(goal("C" + i, 200, sub("s", 5, 2, 0, 0)));
        var roomy = calculator.calculate(new PlanRequest(240, many), TODAY);
        assertTrue(roomy.feasible());
        assertEquals(20, roomy.goals().size());
        assertEquals(0, roomy.totalShortfallMinutes());
        assertTrue(roomy.days().stream().allMatch(d ->
                d.allocations().stream().mapToInt(Allocation::minutes).sum() <= 240));

        // 같은 20개를 하루 30분·한 달로는 끝낼 수 없다: 안 된다고 알리고(feasible=false) 부족분과 안내 문장을 준다.
        List<GoalInput> rushed = new java.util.ArrayList<>();
        for (int i = 1; i <= 20; i++) rushed.add(goal("C" + i, 30, sub("s", 5, 2, 0, 0)));
        var tight = calculator.calculate(new PlanRequest(30, rushed), TODAY);
        assertFalse(tight.feasible());
        assertTrue(tight.totalShortfallMinutes() > 0);
        assertNotNull(tight.shortageAdvice());
    }

    @Test
    void shortageCausedOnlyByRoundingUpIsExplainedInsteadOfRoundingDown() {
        // [12-02] 정확한 필요시간은 3 × 192 = 576분이라 10일 × 60분에 들어가지만, 과목마다 30분 단위로 올리면 630분이 된다.
        //         내리지 않는다: 못 넣은 30분을 그대로 알리고, 올림 때문이라는 것과 하루 시간을 늘리라는 안내를 붙인다.
        var tight = calculator.calculate(new PlanRequest(60, List.of(
                goal("A", 10, sub("x", 3.2, 2, 0, 0), sub("y", 3.2, 2, 0, 0), sub("z", 3.2, 2, 0, 0)))), TODAY);
        assertEquals(54, tight.roundingMinutes());
        assertEquals(630, tight.totalRemainingMinutes());
        assertEquals(30, tight.totalShortfallMinutes());
        assertEquals(90, tight.minimumDailyMinutes());
        assertTrue(tight.notices().stream().anyMatch(n -> n.contains("30분 단위로 올리면서 54분이 늘었고, 그중 30분")));

        // 하루만 더 있으면 올린 양까지 전부 들어간다. 몫이 작다고 쉬었다가 마지막 30분이 자리를 못 찾는 일이 없다.
        for (int days = 11; days <= 14; days++) {
            var roomy = calculator.calculate(new PlanRequest(60, List.of(
                    goal("A", days, sub("x", 3.2, 2, 0, 0), sub("y", 3.2, 2, 0, 0), sub("z", 3.2, 2, 0, 0)))), TODAY);
            assertEquals(0, roomy.totalShortfallMinutes(), "days=" + days);
            assertTrue(roomy.notices().stream().noneMatch(n -> n.contains("30분 단위로 올리면서")));
        }

        // 사용자가 동의하면(stretch) 못 넣은 30분을 마지막 날에 얹는다: 그날만 하루 상한보다 30분 많다.
        var stretched = calculator.calculate(new PlanRequest(60, List.of(
                goal("A", 10, sub("x", 3.2, 2, 0, 0), sub("y", 3.2, 2, 0, 0), sub("z", 3.2, 2, 0, 0))),
                null, null, true), TODAY);
        assertEquals(0, stretched.totalShortfallMinutes());
        assertTrue(stretched.feasible());
        assertEquals(30, stretched.stretchMinutes());
        assertEquals(List.of(TODAY.plusDays(9)), stretched.stretchedDates());
        var lastDay = stretched.days().get(stretched.days().size() - 1);
        assertEquals(90, lastDay.allocatedMinutes());
        assertEquals(90, lastDay.availableMinutes());
        assertEquals(630, stretched.days().stream().mapToInt(d -> d.allocatedMinutes()).sum());
        assertTrue(stretched.days().stream().allMatch(d -> d.allocatedMinutes() % 30 == 0));

        // 한참 모자란 일정은 올림 때문이 아니므로 동의했더라도 상한을 넘겨 배정하지 않는다.
        var farStretched = calculator.calculate(new PlanRequest(60, List.of(
                goal("A", 5, sub("x", 3.2, 2, 0, 0), sub("y", 3.2, 2, 0, 0), sub("z", 3.2, 2, 0, 0))),
                null, null, true), TODAY);
        assertEquals(0, farStretched.stretchMinutes());
        assertTrue(farStretched.totalShortfallMinutes() > 0);

        // 한참 모자란 일정은 올림 때문이 아니므로 올림 안내를 붙이지 않는다.
        var far = calculator.calculate(new PlanRequest(60, List.of(
                goal("A", 5, sub("x", 3.2, 2, 0, 0), sub("y", 3.2, 2, 0, 0), sub("z", 3.2, 2, 0, 0)))), TODAY);
        assertTrue(far.totalShortfallMinutes() > far.roundingMinutes());
        assertTrue(far.notices().stream().noneMatch(n -> n.contains("30분 단위로 올리면서")));
    }

    @Test
    void everyAllocationIsInThirtyMinuteBlocks() {
        // [12-02] 과목이 넘어가는 날에도 13분 같은 자투리가 없다. 기준시간이 5.98h·7.6h 처럼 애매하고
        // 하루 시간이 100분이어도 과목별 필요시간·하루 배정이 모두 30분 단위다.
        var one = calculator.calculate(new PlanRequest(100, List.of(
                goal("A", 60, sub("가", 5.98, 2, 0, 0), sub("나", 5.98, 1, 0, 0),
                        sub("다", 5.98, 3, 0, 0), sub("라", 5.98, 2, 37, 0)))), TODAY);
        var three = calculator.calculate(new PlanRequest(150, List.of(
                goal("A", 70, sub("가", 7.6, 2, 0, 0), sub("나", 11.4, 1, 0, 0)),
                goal("B", 90, sub("다", 8.74, 2, 0, 0), sub("라", 26.22, 3, 0, 0)),
                goal("C", 100, sub("마", 5.98, 2, 0, 0), sub("바", 5.98, 2, 0, 0))),
                List.of(1, 2, 3, 4, 5)), TODAY);
        var byWeekday = calculator.calculate(new PlanRequest(null, List.of(
                goal("A", 80, sub("가", 7.6, 2, 0, 0), sub("나", 11.4, 1, 0, 0))),
                null, java.util.Map.of(1, 50, 3, 100, 6, 240)), TODAY);
        for (var plan : List.of(one, three, byWeekday)) {
            assertEquals(0, plan.totalShortfallMinutes());
            assertEquals(0, plan.totalRemainingMinutes() % 30);
            assertTrue(plan.goals().stream().flatMap(g -> g.subjects().stream())
                    .allMatch(s -> s.remainingMinutes() % 30 == 0));
            for (var day : plan.days()) {
                assertTrue(day.allocatedMinutes() <= day.availableMinutes());
                for (var a : day.allocations())
                    assertEquals(0, a.minutes() % 30, day.date() + " " + a.subjectName() + " " + a.minutes() + "분");
            }
        }
        // 5.98h = 358.8분 → 360분, 이해도 낮음 466.4분 → 480분, 높음 251.2분 → 270분, 진도 37% 226.04분 → 240분
        assertEquals(java.util.Map.of("가", 360, "나", 480, "다", 270, "라", 240),
                one.goals().get(0).subjects().stream().collect(java.util.stream.Collectors.toMap(
                        s -> s.name(), s -> s.remainingMinutes())));
        // 하루 100분은 90분까지만 쓴다
        assertTrue(one.days().stream().allMatch(d -> d.allocatedMinutes() <= 90));
    }

    @Test
    void differentDeadlinesSharedDailyCapacity() {
        var plan = calculator.calculate(new PlanRequest(180, List.of(
                goal("정보처리기사", 10, sub("개발", 10, 1, 0, 0), sub("DB", 10, 3, 0, 0)),
                goal("SQLD", 15, sub("모델링", 5, 2, 0, 0)))), TODAY);
        assertEquals(1500, plan.totalRemainingMinutes());
        assertTrue(plan.feasible());
        assertEquals(10, plan.goals().get(0).remainingDays());
        assertEquals(15, plan.goals().get(1).remainingDays());
        assertTrue(plan.days().stream().allMatch(day -> day.allocatedMinutes() <= day.availableMinutes()));
        assertTrue(plan.days().stream().anyMatch(day -> day.allocations().stream()
                .map(Allocation::goalKey).distinct().count() == 2));
    }

    @Test
    void familiarityIsExplicitAndAppliesExactWeights() {
        var plan = calculator.calculate(new PlanRequest(180, List.of(
                goal("A", 10, sub("낮음", 10, 1, 0, 0),
                        sub("보통", 10, 2, 0, 0), sub("높음", 10, 3, 0, 0)))), TODAY);
        assertEquals(1800, plan.totalRemainingMinutes()); // (13 + 10 + 7) hours
        assertEquals(1.3, plan.goals().get(0).subjects().get(0).weight());
        assertEquals(0.7, plan.goals().get(0).subjects().get(2).weight());
    }

    @Test
    void shortageHasActionableDailyIncrease() {
        var plan = calculator.calculate(new PlanRequest(30, List.of(
                goal("A", 5, sub("a", 10, 2, 0, 0)),
                goal("B", 10, sub("b", 10, 2, 0, 0)))), TODAY);
        assertFalse(plan.feasible());
        assertTrue(plan.totalShortfallMinutes() > 0);
        assertTrue(plan.minimumDailyMinutes() > 30);
        assertEquals(plan.minimumDailyMinutes() - 30, plan.additionalDailyMinutes());
    }

    @Test
    void slowerLearningRaisesRemainingForecast() {
        var baseline = calculator.calculate(new PlanRequest(180, List.of(
                goal("A", 15, sub("a", 10, 1, 50, 0)))), TODAY);
        var slower = calculator.calculate(new PlanRequest(180, List.of(
                goal("A", 15, sub("a", 10, 1, 50, 600)))), TODAY);
        assertTrue(slower.totalRemainingMinutes() > baseline.totalRemainingMinutes());
    }

    @Test
    void fasterLearningLowersRemainingForecast() {
        var baseline = calculator.calculate(new PlanRequest(180, List.of(
                goal("A", 15, sub("a", 10, 1, 50, 0)))), TODAY);
        var faster = calculator.calculate(new PlanRequest(180, List.of(
                goal("A", 15, sub("a", 10, 1, 50, 180)))), TODAY);
        assertTrue(faster.totalRemainingMinutes() < baseline.totalRemainingMinutes());
    }

    @Test
    void daysPassedWithoutProgressRecalculateDeadline() {
        var req = new PlanRequest(120, List.of(goal("A", 7, sub("a", 12, 1, 0, 0))));
        var before = calculator.calculate(req, TODAY);
        var later = calculator.calculate(req, TODAY.plusDays(3));
        assertEquals(before.goals().get(0).remainingDays() - 3,
                later.goals().get(0).remainingDays());
    }

    @Test
    void notSelectedFamiliarityCannotBeInferred() {
        var request = new PlanRequest(120, List.of(
                goal("A", 10, new SubjectInput("a", 10.0, null, 0, 0))));
        assertThrows(IllegalArgumentException.class, () -> calculator.calculate(request, TODAY));
    }

    @Test
    void missingBaseHoursMustNotBeInvented() {
        var request = new PlanRequest(120, List.of(
                goal("A", 10, new SubjectInput("a", null, 2, 0, 0))));
        assertThrows(IllegalArgumentException.class, () -> calculator.calculate(request, TODAY));
    }

    @Test
    void threeCertificationsAreSupportedWithoutOverAllocation() {
        var response = calculator.calculate(new PlanRequest(120, List.of(
                goal("A", 5, sub("a", 2, 1, 0, 0)),
                goal("B", 10, sub("b", 3, 2, 0, 0)),
                goal("C", 15, sub("c", 4, 3, 0, 0)))), TODAY);
        assertEquals(3, response.goals().size());
        assertTrue(response.days().stream().allMatch(day -> day.allocations().stream()
                .mapToInt(Allocation::minutes).sum() <= 120));
    }
    /**
     * 하루 120분에 A·B가 각각 50분대를 쓰면 C 몫은 50분 블록에 못 미치는 자투리만 남는다.
     * 자투리를 버리면 C는 A·B가 끝날 때까지 밀려 마지막에 시간이 모자란다 (총량으로는 충분한 일정인데도).
     */
    @Test
    void threeOverlappingCertificationsAllFinishWhenTotalTimeIsEnough() {
        var response = calculator.calculate(new PlanRequest(120, List.of(
                goal("A", 40, sub("a", 30, 2, 0, 0)),
                goal("B", 40, sub("b", 30, 2, 0, 0)),
                goal("C", 40, sub("c", 12, 2, 0, 0)))), TODAY);
        assertEquals(4320, response.totalRemainingMinutes());   // 40일 × 120분 = 4800분 안에 들어간다
        assertTrue(response.minimumDailyMinutes() <= 120);
        assertEquals(0, response.totalShortfallMinutes());
        assertTrue(response.feasible());
        assertTrue(response.days().stream().allMatch(d -> d.allocatedMinutes() <= 120));
        // C는 A·B가 끝나기를 기다리지 않고 처음 2주 안에 공부를 시작한다
        assertTrue(response.days().stream().filter(d -> d.date().isBefore(TODAY.plusDays(14)))
                .anyMatch(d -> d.allocations().stream().anyMatch(a -> a.goalKey().equals("C"))));
        // 하루에 같은 자격증·과목이 두 줄로 나뉘지 않고, 마지막 잔여시간이 아니면 50분 이상 블록이다
        java.util.Map<String, Integer> left = new java.util.HashMap<>(
                java.util.Map.of("A", 1800, "B", 1800, "C", 720));
        for (var day : response.days()) {
            assertEquals(day.allocations().size(), day.allocations().stream()
                    .map(a -> a.goalKey() + "|" + a.subjectName()).distinct().count());
            for (var a : day.allocations()) {
                int before = left.get(a.goalKey());
                assertTrue(a.minutes() >= 45 || a.minutes() == before, day.date() + " " + a);
                left.put(a.goalKey(), before - a.minutes());
            }
        }
    }

    @Test
    void perCertificationDailyMinutesCapEachGoal() {
        var request = new PlanRequest(180, List.of(
                new GoalInput("ipe", "정처기", TODAY.plusDays(20),
                        List.of(sub("개발", 30, 2, 0, 0)), TODAY, 120),
                new GoalInput("sql", "SQLD", TODAY.plusDays(20),
                        List.of(sub("SQL", 15, 2, 0, 0)), TODAY, 60)));
        var response = calculator.calculate(request, TODAY);
        assertTrue(response.feasible());
        assertEquals(120, response.goals().get(0).dailyMinutes());
        for (var day : response.days()) {
            int ipe = day.allocations().stream().filter(a -> a.goalKey().equals("ipe"))
                    .mapToInt(Allocation::minutes).sum();
            int sql = day.allocations().stream().filter(a -> a.goalKey().equals("sql"))
                    .mapToInt(Allocation::minutes).sum();
            assertTrue(ipe <= 120, day.date() + " 정처기 " + ipe);
            assertTrue(sql <= 60, day.date() + " SQLD " + sql);
        }
        // 상한이 필요량보다 작으면 남는 학습량과 필요한 최소 시간을 알린다.
        var tight = calculator.calculate(new PlanRequest(180, List.of(
                new GoalInput("sql", "SQLD", TODAY.plusDays(10),
                        List.of(sub("SQL", 15, 2, 0, 0)), TODAY, 60))), TODAY);
        assertFalse(tight.feasible());
        assertEquals(900 - 600, tight.totalShortfallMinutes());
        assertTrue(tight.notices().stream().anyMatch(n -> n.contains("최소 하루 90분")));
        assertThrows(IllegalArgumentException.class, () -> calculator.calculate(new PlanRequest(180, List.of(
                new GoalInput("sql", "SQLD", TODAY.plusDays(10),
                        List.of(sub("SQL", 15, 2, 0, 0)), TODAY, 10))), TODAY));
    }

    @Test
    void eachCertificationMayStartOnDifferentDates() {
        var response = calculator.calculate(new PlanRequest(180, List.of(
                new GoalInput("ipe", "정처기", TODAY.plusDays(80),
                        List.of(sub("개발", 9, 2, 0, 0)), TODAY),
                new GoalInput("sql", "SQLD", TODAY.plusDays(85),
                        List.of(sub("SQL", 9, 2, 0, 0)), TODAY.plusDays(25)))), TODAY);
        assertEquals(0, response.totalShortfallMinutes());
        assertEquals(TODAY.plusDays(25), response.goals().get(1).startDate());
        assertTrue(response.days().stream().filter(d -> d.date().isBefore(TODAY.plusDays(25)))
                .allMatch(d -> d.allocations().stream().noneMatch(a -> a.goalKey().equals("sql"))));
        assertTrue(response.days().stream().anyMatch(d -> d.date().equals(TODAY)
                && d.allocations().stream().anyMatch(a -> a.goalKey().equals("ipe"))));
    }

    @Test
    void spreadStudyTimeInsteadOfExhaustingItImmediately() {
        var response = calculator.calculate(new PlanRequest(200, List.of(
                new GoalInput("ipe", "정처기", TODAY.plusDays(115),
                        List.of(sub("개발", 20, 2, 0, 0)), TODAY),
                new GoalInput("sqld", "SQLD", TODAY.plusDays(120),
                        List.of(sub("SQL", 16, 2, 0, 0)), TODAY))), TODAY);
        assertEquals(0, response.totalShortfallMinutes());
        assertTrue(response.days().get(response.days().size()-1).date().isAfter(TODAY.plusDays(85)));
        assertTrue(response.days().stream().allMatch(d -> d.allocatedMinutes() <= 200));
        assertTrue(response.days().stream().allMatch(d -> {
            java.util.Map<String, Integer> perGoal = new java.util.HashMap<>();
            d.allocations().forEach(a -> perGoal.merge(a.goalKey(), a.minutes(), Integer::sum));
            return perGoal.values().stream().allMatch(minutes -> minutes >= 50);
        }));
    }

    @Test
    void invalidGoalStartDateIsRejected() {
        var bad = new PlanRequest(120, List.of(
                new GoalInput("sqld", "SQLD", TODAY.plusDays(10),
                        List.of(sub("SQL", 4, 2, 0, 0)), TODAY.plusDays(11))));
        assertThrows(IllegalArgumentException.class, () -> calculator.calculate(bad, TODAY));
    }

    @Test
    void thirtyMinuteDailyCapacityCanStillAllocateStudy() {
        var response = calculator.calculate(new PlanRequest(30, List.of(
                new GoalInput("sqld", "SQLD", TODAY.plusDays(14),
                        List.of(sub("SQL", 3, 2, 0, 0)), TODAY))), TODAY);
        assertEquals(0, response.totalShortfallMinutes());
        assertTrue(response.days().stream().allMatch(d -> d.allocatedMinutes() <= 30));
    }

    @Test
    void onlyChosenWeekdaysReceiveAllocations() {
        var response = calculator.calculate(new PlanRequest(180, List.of(
                goal("A", 30, sub("개발", 12, 2, 0, 0)),
                goal("B", 30, sub("SQL", 8, 2, 0, 0))), List.of(1,3,5)), TODAY);
        assertEquals(0, response.totalShortfallMinutes());
        assertTrue(response.days().stream().allMatch(day ->
                List.of(1,3,5).contains(day.date().getDayOfWeek().getValue())));
        assertTrue(response.days().stream().allMatch(day -> day.allocatedMinutes() <= 180));
        assertTrue(response.days().stream().anyMatch(day -> day.date().getDayOfWeek().getValue() == 1));
    }

    @Test
    void delayedStartSkipsUnselectedDatesAndRespectsIndependentGoals() {
        var response = calculator.calculate(new PlanRequest(180, List.of(
                new GoalInput("A", "정처기", TODAY.plusDays(30),
                        List.of(sub("개발", 3, 2, 0, 0)), TODAY),
                new GoalInput("B", "SQLD", TODAY.plusDays(35),
                        List.of(sub("SQL", 3, 2, 0, 0)), TODAY.plusDays(10))),
                List.of(2,4)), TODAY);
        assertEquals(0, response.totalShortfallMinutes());
        assertTrue(response.days().stream().allMatch(day -> List.of(2,4)
                .contains(day.date().getDayOfWeek().getValue())));
        assertTrue(response.days().stream().filter(day -> day.date().isBefore(TODAY.plusDays(10)))
                .allMatch(day -> day.allocations().stream().noneMatch(a -> a.goalKey().equals("B"))));
    }

    @Test
    void oneSelectedDayAndNearDeadlineReportsShortfall() {
        var response = calculator.calculate(new PlanRequest(30, List.of(
                goal("A", 6, sub("개발", 10, 2, 0, 0))), List.of(1)), TODAY);
        assertFalse(response.feasible());
        assertTrue(response.totalShortfallMinutes() > 0);
        assertTrue(response.days().stream().allMatch(d -> d.date().getDayOfWeek().getValue() == 1));
    }

    @Test
    void rejectNoWeekdaysAndInvalidDayNumbers() {
        assertThrows(IllegalArgumentException.class, () -> calculator.calculate(
                new PlanRequest(120, List.of(goal("A", 10, sub("개발", 1, 2, 0, 0))), List.of()), TODAY));
        assertThrows(IllegalArgumentException.class, () -> calculator.calculate(
                new PlanRequest(120, List.of(goal("A", 10, sub("개발", 1, 2, 0, 0))), List.of(0,8)), TODAY));
    }

    @Test
    void oldRequestWithoutWeekdaySelectionStillUsesEveryDay() {
        var response = calculator.calculate(new PlanRequest(120, List.of(
                goal("A", 3, sub("개발", 4, 2, 0, 0)))), TODAY);
        assertTrue(response.days().stream().anyMatch(d -> d.date().equals(TODAY)));
        assertEquals(0, response.totalShortfallMinutes());
        assertNull(response.weekdayMinutes());
    }

    @Test
    void weekdayMinutesLimitEachDayToItsOwnTime() {
        // 월 60분, 토 240분, 나머지 요일은 쉰다. 4주 동안 20시간.
        var response = calculator.calculate(new PlanRequest(null, List.of(
                goal("A", 28, sub("개발", 20, 2, 0, 0))), null, java.util.Map.of(1, 60, 6, 240, 3, 0)), TODAY);
        assertEquals(java.util.Map.of(1, 60, 6, 240), response.weekdayMinutes());
        assertEquals(240, response.dailyMinutes());
        assertFalse(response.days().isEmpty());
        for (var day : response.days()) {
            int weekday = day.date().getDayOfWeek().getValue();
            assertTrue(weekday == 1 || weekday == 6, "쉬는 요일에는 배정하지 않는다: " + day.date());
            assertEquals(weekday == 1 ? 60 : 240, day.availableMinutes());
            assertTrue(day.allocatedMinutes() <= day.availableMinutes());
        }
        assertEquals(0, response.totalShortfallMinutes());
        assertTrue(response.notices().stream().anyMatch(n -> n.contains("월 60분·토 240분")));
    }

    @Test
    void shortWeekdayIsStillUsedWhenTimeIsPlentiful() {
        // 월 60분·토 240분으로 15주에 53시간: 시간이 남아도 짧은 월요일을 통째로 건너뛰지 않는다.
        var response = calculator.calculate(new PlanRequest(null, List.of(
                goal("A", 108, sub("개발", 53, 2, 0, 0))), null, java.util.Map.of(1, 60, 6, 240)), TODAY);
        assertEquals(0, response.totalShortfallMinutes());
        long mondays = response.days().stream().filter(d -> d.date().getDayOfWeek().getValue() == 1).count();
        long saturdays = response.days().stream().filter(d -> d.date().getDayOfWeek().getValue() == 6).count();
        assertTrue(mondays >= saturdays / 2, "월요일 " + mondays + "일, 토요일 " + saturdays + "일");
        assertTrue(response.days().stream().allMatch(d -> d.allocatedMinutes() <= d.availableMinutes()));
    }

    @Test
    void requestJsonWithAndWithoutWeekdayMinutesIsRead() throws Exception {
        var mapper = new com.fasterxml.jackson.databind.ObjectMapper().findAndRegisterModules();
        // 앱이 보내는 모양: 요일 번호가 글자 키로 온다.
        var request = mapper.readValue("""
                {"dailyMinutes":240,"studyWeekdays":[1,6],"weekdayMinutes":{"1":60,"6":240},"goals":[]}
                """, PlanRequest.class);
        assertEquals(java.util.Map.of(1, 60, 6, 240), request.weekdayMinutes());
        // 웹과 예전 앱이 보내는 모양은 그대로 읽힌다.
        var old = mapper.readValue("{\"dailyMinutes\":120,\"studyWeekdays\":[1,2],\"goals\":[]}", PlanRequest.class);
        assertNull(old.weekdayMinutes());
        assertEquals(List.of(1, 2), old.studyWeekdays());
    }

    @Test
    void weekdayMinutesReportShortageAndRejectBadValues() {
        // 일주일에 월요일 30분뿐이면 10시간을 2주 안에 끝낼 수 없다.
        var tight = calculator.calculate(new PlanRequest(null, List.of(
                goal("A", 14, sub("개발", 10, 2, 0, 0))), null, java.util.Map.of(1, 30)), TODAY);
        assertFalse(tight.feasible());
        assertTrue(tight.totalShortfallMinutes() > 0);
        assertTrue(tight.additionalDailyMinutes() > 0);
        assertThrows(IllegalArgumentException.class, () -> calculator.calculate(new PlanRequest(null, List.of(
                goal("A", 14, sub("개발", 1, 2, 0, 0))), null, java.util.Map.of(8, 60)), TODAY));
        assertThrows(IllegalArgumentException.class, () -> calculator.calculate(new PlanRequest(null, List.of(
                goal("A", 14, sub("개발", 1, 2, 0, 0))), null, java.util.Map.of(1, 10)), TODAY));
        assertThrows(IllegalArgumentException.class, () -> calculator.calculate(new PlanRequest(null, List.of(
                goal("A", 14, sub("개발", 1, 2, 0, 0))), null, java.util.Map.of(1, 0)), TODAY));
    }

}
