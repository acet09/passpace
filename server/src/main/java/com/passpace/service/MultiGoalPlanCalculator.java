package com.passpace.service;

import java.time.LocalDate;
import java.time.temporal.ChronoUnit;
import java.util.ArrayList;
import java.util.Comparator;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;
import java.util.Objects;
import java.util.Set;
import java.util.HashSet;

/**
 * [동건] 독립 목표 시험일 + 공유 하루 학습시간을 사용한 다중 자격증 계획 미리보기.
 * 순수 Java 계산 엔진. 다른 팀원 소유의 스키마, DTO, 서비스 계약을 변경하지 않는다.
 * 실제 평균 학습시간은 입력으로 주어져야 한다. 없는 값을 임의로 추정하지 않는다.
 */
public class MultiGoalPlanCalculator {

    public record SubjectInput(String name, Double baseHours, Integer familiarity,
                               Integer progressPercent, Integer actualMinutes) {}
    /** dailyMinutes: 이 자격증에 하루에 쓸 수 있는 최대 시간(분). null이면 하루 총 시간만 적용한다. */
    public record GoalInput(String key, String certificationName, LocalDate examDate,
                            List<SubjectInput> subjects, LocalDate startDate, Integer dailyMinutes,
                            // [12-05] true = 시험 전 여유를 다시 두지 않는다. 재편성이 쓴다: 저장된 계획의 마지막 공부일은
                            //         이미 여유를 뺀 날짜라, 또 빼면 재편성할 때마다 기간이 줄어든다.
                            Boolean noBuffer) {
        public GoalInput(String key, String certificationName, LocalDate examDate,
                         List<SubjectInput> subjects, LocalDate startDate, Integer dailyMinutes) {
            this(key, certificationName, examDate, subjects, startDate, dailyMinutes, null);
        }
        public GoalInput(String key, String certificationName, LocalDate examDate,
                         List<SubjectInput> subjects, LocalDate startDate) {
            this(key, certificationName, examDate, subjects, startDate, null, null);
        }
        // 이전 4개 인자 생성 방식 유지: 시작일을 지정하지 않으면 계획 생성일을 사용한다.
        public GoalInput(String key, String certificationName, LocalDate examDate,
                         List<SubjectInput> subjects) {
            this(key, certificationName, examDate, subjects, null, null, null);
        }
    }
    /**
     * 요일 1=월요일, 2=화요일, ... 7=일요일. studyWeekdays 가 null이면 기존 API 호환을 위해 매일로 처리한다.
     * weekdayMinutes: 요일마다 공부 가능시간이 다를 때 요일 → 그날의 최대 시간(분).
     *   값이 있으면 여기에 적힌 요일에만 배정하고(studyWeekdays 는 쓰지 않음), dailyMinutes 는 가장 긴 요일의 시간으로 본다.
     */
    public record PlanRequest(Integer dailyMinutes, List<GoalInput> goals, List<Integer> studyWeekdays,
                              Map<Integer, Integer> weekdayMinutes,
                              // [12-02] true = 과목별 30분 올림 때문에 기간 안에 못 넣은 분량을, 며칠만 하루 30분씩 더 배정해 넣는다.
                              //         사용자가 미리보기에서 동의했을 때만 온다 (기본은 하루 상한을 넘기지 않는다).
                              Boolean stretch) {
        public PlanRequest(Integer dailyMinutes, List<GoalInput> goals, List<Integer> studyWeekdays,
                           Map<Integer, Integer> weekdayMinutes) {
            this(dailyMinutes, goals, studyWeekdays, weekdayMinutes, null);
        }
        public PlanRequest(Integer dailyMinutes, List<GoalInput> goals, List<Integer> studyWeekdays) {
            this(dailyMinutes, goals, studyWeekdays, null, null);
        }
        public PlanRequest(Integer dailyMinutes, List<GoalInput> goals) {
            this(dailyMinutes, goals, null, null, null);
        }
    }
    public record SubjectSummary(String name, int familiarity, double weight,
                                 double baseHours, int progressPercent, int actualMinutes,
                                 double observedSpeedFactor, int remainingMinutes) {}
    public record GoalSummary(String key, String certificationName, LocalDate examDate,
                              LocalDate startDate, int remainingDays, int remainingMinutes, int scheduledMinutes,
                              int shortfallMinutes, LocalDate projectedCompletionDate,
                              List<SubjectSummary> subjects, Integer dailyMinutes) {}
    public record Allocation(String goalKey, String certificationName,
                             String subjectName, int minutes) {}
    public record DaySchedule(LocalDate date, int availableMinutes, int allocatedMinutes,
                              List<Allocation> allocations) {}
    public record Feasibility(LocalDate deadline, int requiredMinutes, int availableMinutes,
                              int shortageMinutes) {}
    public record PlanResponse(LocalDate calculatedOn, int dailyMinutes,
                               int totalRemainingMinutes, int totalShortfallMinutes,
                               int minimumDailyMinutes, int additionalDailyMinutes, boolean feasible, List<GoalSummary> goals,
                               List<Feasibility> deadlineChecks,
                               List<DaySchedule> days, List<String> notices,
                               Map<Integer, Integer> weekdayMinutes,
                               // [12-02] 과목별 필요시간을 30분 단위로 올리면서 늘어난 시간의 합(분).
                               //         부족분이 이 값 이하면 "올림 때문에 생긴 부족"으로 안내한다.
                               int roundingMinutes,
                               // [12-02] 사용자가 동의해서 하루 상한 위로 더 배정한 시간(분)과 그 날짜들.
                               int stretchMinutes, List<LocalDate> stretchedDates,
                               // [12-05] 부족할 때 화면이 그대로 보여 줄 값 (앱이 같은 규칙·문장을 따로 만들지 않게 서버가 정한다).
                               //   shortByRounding   부족분이 전부 30분 올림 때문인가 (올림이 없었다면 기간 안에 들어갔을 일정)
                               //   stretchDaysNeeded 그럴 때 30분씩 더 해야 하는 날 수 (아니면 0)
                               //   shortageAdvice    부족 안내 문장 (부족하지 않으면 null)
                               //   shortageDetails   자격증별 하루 시간을 정했을 때 자격증별 최소 시간 안내
                               boolean shortByRounding, int stretchDaysNeeded, String shortageAdvice,
                               List<String> shortageDetails,
                               // [12-05] 지금 쓰는 계획과의 차이 (계산기는 모른다 → null, 미리보기 API 가 채운다)
                               ScheduleComparison comparison) {
        public PlanResponse withComparison(ScheduleComparison value) {
            return new PlanResponse(calculatedOn, dailyMinutes, totalRemainingMinutes, totalShortfallMinutes,
                    minimumDailyMinutes, additionalDailyMinutes, feasible, goals, deadlineChecks, days, notices,
                    weekdayMinutes, roundingMinutes, stretchMinutes, stretchedDates, shortByRounding,
                    stretchDaysNeeded, shortageAdvice, shortageDetails, value);
        }
    }

    /** 날짜·자격증·과목 한 칸의 배정 시간이 어떻게 바뀌는가 (before 0 = 추가, after 0 = 제외) */
    public record ScheduleChange(LocalDate date, String certificationName, String subjectName, int before, int after) {}

    /**
     * [12-05] 지금 쓰는 계획과 새로 계산한 계획의 차이 (예전에는 앱이 두 계획을 맞대어 계산했다).
     *  planId·versionNo  비교한 "지금 쓰는 계획" (없으면 둘 다 null). 저장할 때 compared 로 돌려보내면
     *                    그사이 계획이 바뀌었는지 서버가 확인한다.
     *  changes           날짜 → 자격증 → 과목 순
     */
    public record ScheduleComparison(Long planId, Integer versionNo, int beforeMinutes, int afterMinutes,
                                     int added, int removed, int adjusted, List<ScheduleChange> changes) {
        /** 저장할 때 돌려보내는 값: "계획번호:판번호", 지금 쓰는 계획이 없으면 "none" */
        @com.fasterxml.jackson.annotation.JsonProperty("token")
        public String token() {
            return planId == null ? "none" : planId + ":" + versionNo;
        }
    }

    private static final int MAX_HORIZON_DAYS = 540;
    // [12-02] 배정 단위. 과목별 필요시간·하루 가능시간·하루 배정량을 모두 이 단위로 맞춘다.
    // 그래서 과목이 넘어가는 날에도 "13분 + 37분"처럼 자투리가 생기지 않고 30분 단위로만 나뉜다.
    //   과목별 필요시간: 올림 (359분 → 360분)   하루 가능시간: 내림 (100분 → 90분)
    static final int BLOCK_MINUTES = 30;
    // 과목을 잘게 찢어 배정하는 일을 막기 위한 목표당 1회 학습량(두 블록).
    // 단, 목표에 남은 전체 학습량이 이보다 작을 때는 마지막 한 블록을 허용한다.
    private static final int MIN_SESSION_MINUTES = 2 * BLOCK_MINUTES;
    // 시험 직전 1주일은 재점검/복습을 위한 여유로 남긴다(해당 시간은 임의 생성하지 않음).
    private static final int MAX_BUFFER_DAYS = 7;
    private static final double MAX_BASE_HOURS = 2000;
    // [12-06] 자격증 수는 제한하지 않는다. 이 값은 잘못된 요청을 막는 안전 한도일 뿐이다
    //         (지원 자격증 전부의 필기·실기를 합쳐도 이보다 적다). 시간이 모자라면 feasible=false 로 알린다.
    private static final int MAX_GOALS = 100;
    private static final int MAX_SUBJECTS = 35;

    /** today는 테스트할 수 있도록 인자로 전달한다. 시험 당일은 학습일에서 제외한다. */
    public PlanResponse calculate(PlanRequest request, LocalDate today) {
        Objects.requireNonNull(today, "오늘 날짜가 필요합니다.");
        if (request == null) throw new IllegalArgumentException("하루 총 공부시간은 30~960분으로 입력해 주세요.");
        // 요일별 시간이 있으면 그 요일에만, 그날의 시간만큼 배정한다. 없으면 모든 공부 요일이 같은 시간이다.
        Map<Integer, Integer> byWeekday = normalizeWeekdayMinutes(request.weekdayMinutes());
        if (byWeekday == null && (request.dailyMinutes() == null ||
                request.dailyMinutes() < 30 || request.dailyMinutes() > 960))
            throw new IllegalArgumentException("하루 총 공부시간은 30~960분으로 입력해 주세요.");
        if (request.goals() == null || request.goals().isEmpty() || request.goals().size() > MAX_GOALS)
            throw new IllegalArgumentException("계획할 자격증을 1개 이상 선택해 주세요.");

        Set<Integer> allowedWeekdays = byWeekday == null
                ? normalizeWeekdays(request.studyWeekdays()) : byWeekday.keySet();
        // 가장 긴 날의 시간. 응답의 dailyMinutes 와 자격증별 상한의 기준으로 쓴다.
        final int longestDay = byWeekday == null ? request.dailyMinutes()
                : byWeekday.values().stream().mapToInt(Integer::intValue).max().orElse(0);
        // caps[요일] = 그 요일에 쓸 수 있는 시간(분). 공부하지 않는 요일은 0.
        final int[] caps = new int[8];
        for (int d : allowedWeekdays) caps[d] = floorBlock(byWeekday == null ? longestDay : byWeekday.get(d));
        Set<String> keys = new HashSet<>();
        List<GoalWork> goals = new ArrayList<>();
        int allMinutes = 0;
        int roundingMinutes = 0;
        for (GoalInput goal : request.goals()) {
            if (goal == null || !safeName(goal.key(), 100) || !safeName(goal.certificationName(), 150)
                    || !keys.add(goal.key()))
                throw new IllegalArgumentException("목표 이름이 비어 있거나 중복되었습니다.");
            if (goal.examDate() == null || !goal.examDate().isAfter(today)
                    || ChronoUnit.DAYS.between(today, goal.examDate()) > MAX_HORIZON_DAYS)
                throw new IllegalArgumentException(goal.certificationName() + ": 시험일은 내일부터 540일 이내로 지정해 주세요.");
            LocalDate start = goal.startDate() == null ? today : goal.startDate();
            LocalDate effectiveStart = start.isBefore(today) ? today : start;
            if (!start.isBefore(goal.examDate()) || effectiveStart.isBefore(today)
                    || ChronoUnit.DAYS.between(today, start) > MAX_HORIZON_DAYS)
                throw new IllegalArgumentException(goal.certificationName()
                        + ": 학습 시작일은 시험일보다 이전이어야 합니다.");
            if (goal.dailyMinutes() != null && (goal.dailyMinutes() < 30 || goal.dailyMinutes() > 960))
                throw new IllegalArgumentException(goal.certificationName()
                        + ": 자격증별 하루 공부시간은 30~960분으로 입력해 주세요.");
            if (goal.subjects() == null || goal.subjects().isEmpty() || goal.subjects().size() > MAX_SUBJECTS)
                throw new IllegalArgumentException(goal.certificationName() + ": 과목을 1~35개 입력해 주세요.");
            List<SubjectWork> subjects = new ArrayList<>();
            Set<String> names = new HashSet<>();
            int goalMinutes = 0;
            for (SubjectInput subject : goal.subjects()) {
                if (subject == null || !safeName(subject.name(), 150) || !names.add(subject.name()))
                    throw new IllegalArgumentException(goal.certificationName() + ": 과목 이름이 비어 있거나 중복되었습니다.");
                if (subject.baseHours() == null || !Double.isFinite(subject.baseHours())
                        || subject.baseHours() <= 0 || subject.baseHours() > MAX_BASE_HOURS)
                    throw new IllegalArgumentException(goal.certificationName() + " / " + subject.name()
                            + ": 검증 가능한 기준시간 또는 명시적인 테스트용 시간을 입력해 주세요.");
                if (subject.familiarity() == null || subject.familiarity() < 1 || subject.familiarity() > 3)
                    throw new IllegalArgumentException(subject.name() + ": 사전 이해도를 직접 선택해 주세요.");
                int progress = subject.progressPercent() == null ? 0 : subject.progressPercent();
                int actual = subject.actualMinutes() == null ? 0 : subject.actualMinutes();
                if (progress < 0 || progress > 100 || actual < 0 || actual > 200_000)
                    throw new IllegalArgumentException(subject.name() + ": 진도율 또는 실제 학습시간이 올바르지 않습니다.");

                double weight = switch (subject.familiarity()) {
                    case 1 -> 1.3;
                    case 2 -> 1.0;
                    default -> 0.7;
                };
                double expectedTotal = subject.baseHours() * 60 * weight;
                double speedFactor = 1.0;
                if (progress > 0 && actual > 0) {
                    double observed = actual / (expectedTotal * progress / 100.0);
                    // 극단적인 초반 진도율은 그대로 외삽하지 않는다. 관측 50%만 반영.
                    speedFactor = Math.max(0.65, Math.min(1.75, (1 + observed) / 2));
                }
                int remaining = (int) Math.ceil(expectedTotal * (100 - progress) / 100.0 * speedFactor);
                // 30분 단위로 올림. 과목마다 최대 29분이 늘지만 일정에 자투리 시간이 생기지 않는다.
                int exact = Math.max(0, remaining);
                remaining = remaining <= 0 ? 0 : ceilBlock(remaining);
                roundingMinutes += remaining - exact;
                goalMinutes = Math.addExact(goalMinutes, remaining);
                subjects.add(new SubjectWork(subject, weight, speedFactor, remaining));
            }
            allMinutes = Math.addExact(allMinutes, goalMinutes);
            // 입문 과목을 먼저 배치하되 각 과목의 필요시간은 입력된 이해도 가중치로 별도 계산
            subjects.sort(Comparator.comparingInt(s -> s.input.familiarity()));
            int studyWindowDays = (int) ChronoUnit.DAYS.between(effectiveStart, goal.examDate());
            // 긴 구간에서만 최대 7일의 시험 전 여유를 둔다. 시작일을 지정한 목표만 그 이후에 시작한다.
            int bufferDays = Boolean.TRUE.equals(goal.noBuffer()) || studyWindowDays < 14 ? 0
                    : Math.min(MAX_BUFFER_DAYS, studyWindowDays / 10);
            LocalDate pacedEnd = goal.examDate().minusDays(bufferDays + 1);
            // 시험 전 여유기간 때문에 실제 선택한 학습 요일이 모두 없어질 경우,
            // 최소한 시험 전날까지는 계획할 수 있게 완화한다.
            if (countStudyDays(effectiveStart, pacedEnd.plusDays(1), allowedWeekdays) == 0)
                pacedEnd = goal.examDate().minusDays(1);
            // 자격증별 하루 상한. 지정하지 않으면 하루 총 시간이 곧 상한이다.
            int dailyCap = floorBlock(goal.dailyMinutes() == null ? longestDay
                    : Math.min(goal.dailyMinutes(), longestDay));
            GoalWork workingGoal = new GoalWork(goal, subjects, goalMinutes,
                    start, effectiveStart, pacedEnd, dailyCap);
            if (goalMinutes == 0) workingGoal.finishedOn = today;
            goals.add(workingGoal);
        }
        goals.sort(Comparator.comparing(g -> g.input.examDate()));
        List<Feasibility> checks = new ArrayList<>();
        int cumulative = 0;
        int minimumDailyMinutes = 0;
        // 누적 마감량은 응답 호환성을 위해 유지한다. 별도로 각 시작/마감 구간의 수요 밀도를 확인한다.
        for (GoalWork g : goals) {
            cumulative = Math.addExact(cumulative, g.originalMinutes);
            int available = sumCapacity(today, g.input.examDate(), caps);
            // 이전 응답 스키마의 마감일까지 누적 총량 점검은 유지한다.
            checks.add(new Feasibility(g.input.examDate(), cumulative, available,
                    Math.max(0, cumulative - available)));
        }
        // 두 자격증의 시험일이 겹치는 경우 한 자격증의 시간만 계산하는 오류 방지.
        // [A,B) 구간에 반드시 포함돼야 하는 목표의 수요 / 해당 구간의 날짜 수.
        boolean hasNoAvailableWindow = false;
        int extraPerDay = 0;   // 요일별 시간일 때: 가장 빠듯한 구간에서 공부하는 날마다 더 필요한 시간
        for (GoalWork first : goals) {
            for (GoalWork last : goals) {
                LocalDate a = first.effectiveStart;
                LocalDate b = last.input.examDate();
                if (!b.isAfter(a)) continue;
                int duration = countStudyDays(a, b, allowedWeekdays);
                int demand = 0;
                for (GoalWork g : goals) {
                    if (!g.effectiveStart.isBefore(a) && !g.input.examDate().isAfter(b))
                        demand = Math.addExact(demand, g.originalMinutes);
                }
                if (duration == 0) {
                    if (demand > 0) hasNoAvailableWindow = true;
                    continue;
                }
                // 하루 시간도 30분 단위로만 쓰므로 필요한 하루 시간도 30분 단위로 올려 안내한다.
                minimumDailyMinutes = Math.max(minimumDailyMinutes,
                        ceilBlock((demand + duration - 1) / duration));
                int lacking = demand - sumCapacity(a, b, caps);
                if (lacking > 0) extraPerDay = Math.max(extraPerDay,
                        ceilBlock((lacking + duration - 1) / duration));
            }
        }

        List<DaySchedule> days = new ArrayList<>();
        LocalDate latest = goals.get(goals.size() - 1).input.examDate();
        for (LocalDate day = today; day.isBefore(latest); day = day.plusDays(1)) {
            if (!allowedWeekdays.contains(day.getDayOfWeek().getValue())) continue;
            final LocalDate scheduledDay = day;
            List<GoalWork> active = goals.stream()
                    .filter(g -> g.remaining > 0 && !scheduledDay.isBefore(g.effectiveStart)
                            && scheduledDay.isBefore(g.input.examDate()))
                    .toList();
            if (active.isEmpty()) continue;
            final int dayCapacity = caps[day.getDayOfWeek().getValue()];
            int capacity = dayCapacity;
            int sessionMin = Math.min(MIN_SESSION_MINUTES, dayCapacity);
            Map<GoalWork, Integer> budgets = new LinkedHashMap<>();
            // 기본 예상학습량을 목표별 [학습 시작일, 시험 직전] 구간에 분산한다.
            // 하루 가능시간은 '매일 무조건 채우는 의무량'이 아니라 상한이다.
            for (GoalWork g : active) {
                int goalSession = Math.min(sessionMin, g.dailyCap);
                int pacedDays = countStudyDays(g.effectiveStart, g.pacedEnd.plusDays(1), allowedWeekdays);
                int elapsed = countStudyDays(g.effectiveStart, day.plusDays(1), allowedWeekdays);
                int targetDone = pacedDays == 0 ? g.originalMinutes :
                        (int) Math.ceil(g.originalMinutes * (double) Math.min(elapsed, pacedDays) / pacedDays);
                int due = Math.max(0, targetDone - g.scheduled);
                // 날짜가 임박한 경우 이전에 못 채운 양을 우선 배정한다.
                int daysLeft = countStudyDays(day, g.input.examDate(), allowedWeekdays);
                int rescue = (g.remaining + daysLeft - 1) / daysLeft;
                if (byWeekday != null) {
                    // 요일마다 시간이 다르면 날짜 수가 아니라 쓸 수 있는 시간에 비례해 나눈다
                    // (긴 날에 더 많이, 짧은 날에 덜). 시간이 모두 같으면 위의 계산과 같은 값이다.
                    int capPaced = sumCapacity(g.effectiveStart, g.pacedEnd.plusDays(1), caps);
                    int capElapsed = sumCapacity(g.effectiveStart, day.plusDays(1), caps);
                    targetDone = capPaced == 0 ? g.originalMinutes : (int) Math.ceil(
                            g.originalMinutes * (double) Math.min(capElapsed, capPaced) / capPaced);
                    due = Math.max(0, targetDone - g.scheduled);
                    // 시간이 짧은 요일은 그날 몫이 1회 학습량(60분)에 조금 못 미쳐 매번 건너뛰고 긴 요일에 몰리기 쉽다.
                    // 몫이 블록의 절반 이상이면 한 블록을 잡아 그 요일에도 공부하게 한다 (다음 긴 날의 몫이 그만큼 준다).
                    if (due * 2 >= goalSession) due = Math.max(due, goalSession);
                    int capLeft = sumCapacity(day, g.input.examDate(), caps);
                    rescue = (int) Math.ceil(g.remaining * (double) dayCapacity / capLeft);
                }
                int demand = Math.max(due, rescue);
                // 선택한 시작일이 실제 첫 학습일이 되도록 첫날에는 한 블록을 잡는다.
                if (day.equals(nextStudyDay(g.effectiveStart, allowedWeekdays)))
                    demand = Math.max(demand, goalSession);
                // [12-02] 몫이 한 블록에 못 미치는 날은 쉬고 다음 날로 넘긴다. 다만 뒤에 남은 날의 시간을 다 써도
                //         남은 양을 못 채우면 쉬지 않는다 (쉬어서 생긴 30분이 끝까지 자리를 못 찾는 일을 막는다).
                if (demand < goalSession && day.isBefore(g.pacedEnd)
                        && g.remaining <= sumCapacity(day.plusDays(1), g.input.examDate(), caps)) {
                    budgets.put(g, 0);
                    continue;
                }
                // 그날 몫은 30분 단위로 내린다. 덜 잡은 만큼은 다음 공부일의 몫(due)에 쌓여 그때 한 블록 더 잡힌다
                // (올리면 매일 조금씩 앞서가서 뒤쪽 날이 비게 된다). 마지막 날은 남은 양 전부가 몫이라 모자라지 않는다.
                int wanted = Math.max(goalSession, floorBlock(demand));
                // 끝부분이 작은 경우 같은 날의 학습 블록에 합쳐 처리한다.
                if (g.remaining > wanted && g.remaining - wanted < goalSession)
                    wanted = g.remaining;
                budgets.put(g, Math.min(Math.min(g.remaining, wanted), g.dailyCap));
            }
            // 마감이 가까운 자격증을 우선하되 다른 자격증에 8분 같은 짧은 몫을 강제하지 않는다.
            List<Allocation> allocations = new ArrayList<>();
            int allocated = 0;
            List<GoalWork> studiedToday = new ArrayList<>();
            Map<GoalWork, Integer> givenToday = new LinkedHashMap<>();
            boolean someoneWaited = false;
            for (GoalWork g : active) {
                int wanted = budgets.getOrDefault(g, 0);
                if (wanted == 0) continue;
                int grant = Math.min(wanted, capacity);
                int goalSession = Math.min(sessionMin, g.dailyCap);
                // 남은 목표가 매우 작을 때만 최소 블록 미만의 '마지막 마무리' 배정을 허용한다.
                if (grant <= 0 || (grant < goalSession && grant != g.remaining)) {
                    someoneWaited = true;   // 오늘 몫이 있었지만 자리가 모자라 블록을 못 받은 목표
                    continue;
                }
                int given = assign(g, grant, allocations, day);
                capacity -= given;
                allocated += given;
                studiedToday.add(g);
                givenToday.put(g, given);
            }
            // 자격증 3개처럼 여럿이 겹치면 뒤 순위 목표가 60분 학습량을 못 받고 자투리 시간만 남는 날이 생긴다.
            // 그 자투리를 버리면 뒤 순위 목표가 매일 밀리므로, 오늘 공부하는 목표(마감 빠른 순)에 얹어 진도를 당긴다.
            // → 다음 날 그 목표의 몫이 줄어 밀린 목표가 온전한 블록을 받는다. 아무도 밀리지 않은 날은 그대로 둔다.
            if (someoneWaited) {
                for (GoalWork g : studiedToday) {
                    if (capacity <= 0) break;
                    // 자투리를 얹을 때도 자격증별 하루 상한은 넘기지 않는다.
                    int room = g.dailyCap - givenToday.getOrDefault(g, 0);
                    if (room <= 0) continue;
                    int given = assign(g, Math.min(Math.min(capacity, g.remaining), room), allocations, day);
                    capacity -= given;
                    allocated += given;
                }
            }
            if (allocated > 0) days.add(new DaySchedule(day, dayCapacity,
                    allocated, List.copyOf(allocations)));
        }

        // [12-02] 올림 때문에 못 넣은 분량: 사용자가 동의했으면 뒤쪽 날짜부터 하루에 한 블록(30분)씩 더 얹는다.
        //         남은 것은 마지막 과목의 끝부분이라 뒤쪽 날짜에 붙여야 과목 순서가 흐트러지지 않는다.
        int stretchMinutes = 0;
        List<LocalDate> stretchedDates = new ArrayList<>();
        int unplaced = goals.stream().mapToInt(g -> g.remaining).sum();
        if (Boolean.TRUE.equals(request.stretch()) && unplaced > 0 && unplaced <= roundingMinutes) {
            for (int i = days.size() - 1; i >= 0 && unplaced > 0; i--) {
                DaySchedule d = days.get(i);
                for (GoalWork g : goals) {
                    if (g.remaining <= 0 || d.date().isBefore(g.effectiveStart)
                            || !d.date().isBefore(g.input.examDate())) continue;
                    List<Allocation> extended = new ArrayList<>(d.allocations());
                    int given = assign(g, Math.min(BLOCK_MINUTES, g.remaining), extended, d.date());
                    if (given <= 0) continue;
                    days.set(i, new DaySchedule(d.date(), d.availableMinutes() + given,
                            d.allocatedMinutes() + given, List.copyOf(extended)));
                    stretchMinutes += given;
                    unplaced -= given;
                    stretchedDates.add(0, d.date());
                    break;
                }
            }
        }

        int shortage = goals.stream().mapToInt(g -> g.remaining).sum();
        List<GoalSummary> summaries = new ArrayList<>();
        for (GoalWork g : goals) {
            List<SubjectSummary> subs = new ArrayList<>();
            for (SubjectWork s : g.subjects) {
                subs.add(new SubjectSummary(s.input.name(), s.input.familiarity(), s.weight,
                        s.input.baseHours(), s.input.progressPercent() == null ? 0 : s.input.progressPercent(),
                        s.input.actualMinutes() == null ? 0 : s.input.actualMinutes(),
                        round(s.speedFactor), s.originalMinutes));
            }
            summaries.add(new GoalSummary(g.input.key(), g.input.certificationName(),
                    g.input.examDate(), g.startDate,
                    (int) ChronoUnit.DAYS.between(today, g.input.examDate()),
                    g.originalMinutes, g.scheduled, g.remaining, g.finishedOn, List.copyOf(subs),
                    g.input.dailyMinutes()));
        }
        List<String> notices = new ArrayList<>();
        notices.add("학습시간은 과목별 입력 기준시간 × 사전 이해도(낮음 1.3 / 보통 1.0 / 높음 0.7)로 계산한 추정치입니다.");
        notices.add("진도와 실제 소요시간이 함께 입력되면 관측 속도를 보수적으로 반영해 남은 시간을 다시 계산합니다.");
        notices.add("각 목표는 독립적인 시작일(기본값 오늘)부터 시험일 전까지 배정하고, 같은 날의 하루 가용시간을 공유합니다.");
        notices.add(byWeekday == null
                ? "공부 요일: " + weekdayLabels(allowedWeekdays) + ". 선택한 요일에만 배정하며, 하루 시간은 선택한 자격증이 함께 씁니다."
                : "요일별 공부시간: " + weekdayMinutesLabel(byWeekday) + ". 적은 요일에만, 그날의 시간까지만 배정합니다.");
        if (goals.size() > 1)
            notices.add("같은 날 여러 자격증이 겹치면 시험일이 빠른 자격증부터 블록을 배정합니다. 블록을 못 받은 자격증이 있는 날은 "
                    + "남는 자투리 시간을 그날 공부하는 자격증에 얹어 진도를 당기고, 밀린 자격증은 이후 학습일에 밀린 만큼 더 배정합니다.");
        notices.add("하루 가용시간은 상한이며 매일 전부 채우지 않습니다. 목표당 1회 학습량은 하루 시간이 60분 이상일 때 60분부터입니다(마지막 30분 제외).");
        notices.add("모든 배정은 30분 단위입니다. 과목별 필요시간은 30분 단위로 올리고, 하루 가능시간은 30분 단위로 내려서 씁니다.");
        notices.add("예상 학습량은 임시 기준시간을 활용합니다. 기출·복습/모의고사 추가 시간을 사실인 것처럼 자동 생성하지 않습니다.");
        // [12-05] 마지막 학습일이 끝낼 날짜보다 며칠 앞서는 이유를 알린다 (저장한 계획의 기간이 미리보기의 끝낼 날짜와 달라 보이던 것).
        for (GoalWork g : goals) {
            long spare = ChronoUnit.DAYS.between(g.pacedEnd, g.input.examDate()) - 1;
            if (spare > 0 && g.scheduled > 0 && g.remaining == 0)
                notices.add(g.input.certificationName() + ": 끝낼 날짜(" + g.input.examDate() + ") 직전 " + spare
                        + "일은 복습 여유로 비워 두어, 배정은 " + g.pacedEnd + "까지입니다. 저장한 계획의 기간도 마지막 배정일까지로 표시됩니다.");
        }
        List<String> shortageDetails = new ArrayList<>();
        for (GoalWork g : goals) {
            if (g.input.dailyMinutes() == null) continue;
            notices.add(g.input.certificationName() + ": 하루 최대 " + g.dailyCap
                    + "분까지만 배정했습니다 (자격증별 하루 시간 지정).");
            int studyDays = countStudyDays(g.effectiveStart, g.input.examDate(), allowedWeekdays);
            if (g.remaining > 0 && studyDays > 0)
                shortageDetails.add(g.input.certificationName() + ": 이 시간으로는 시험 전까지 끝내기 어렵습니다. 최소 하루 "
                        + ceilBlock((g.originalMinutes + studyDays - 1) / studyDays) + "분이 필요합니다.");
        }
        notices.addAll(shortageDetails);
        if (hasNoAvailableWindow)
            notices.add("어떤 목표의 시작일~시험일 사이에 선택한 학습 요일이 없습니다. 요일 또는 시작일·시험일을 조정해 주세요.");
        if (stretchMinutes > 0)
            notices.add("과목별 30분 올림으로 늘어난 " + stretchMinutes + "분은 " + stretchedDates.size()
                    + "일에 하루 30분씩 더 배정했습니다 (하루 가능시간보다 30분 많은 날).");
        // [12-02] 올림을 하지 않았다면 들어갔을 일정: 내리지 않고, 하루 시간을 더 배정하라고 알린다.
        if (shortage > 0 && shortage <= roundingMinutes)
            notices.add("과목별 시간을 30분 단위로 올리면서 " + roundingMinutes + "분이 늘었고, 그중 " + shortage
                    + "분이 기간 안에 들어가지 못했습니다. 하루 시간을 조금 더 배정하면 모두 들어갑니다.");
        if (shortage > 0)
            notices.add("선택한 요일·가능시간·시험일로는 일부 학습량이 남습니다. 요일 추가, 하루 시간 증가 또는 목표일 조정이 필요합니다.");
        int additional = byWeekday == null ? Math.max(0, minimumDailyMinutes - longestDay) : extraPerDay;
        boolean shortByRounding = shortage > 0 && shortage <= roundingMinutes;
        return new PlanResponse(today, longestDay, allMinutes, shortage,
                minimumDailyMinutes, additional,
                shortage == 0, List.copyOf(summaries), List.copyOf(checks),
                List.copyOf(days), List.copyOf(notices), byWeekday, roundingMinutes,
                stretchMinutes, List.copyOf(stretchedDates),
                shortByRounding, shortByRounding ? ceilBlock(shortage) / BLOCK_MINUTES : 0,
                shortageAdvice(shortage, roundingMinutes, minimumDailyMinutes, additional, byWeekday != null),
                List.copyOf(shortageDetails), null);
    }

    /**
     * [12-05] 부족 안내 문장 (예전에는 앱이 같은 조건으로 따로 만들었다). 부족하지 않으면 null.
     * 올림 때문에 모자란 일정은 내리지 않고 하루 시간을 더 배정하도록 권한다.
     */
    static String shortageAdvice(int shortage, int roundingMinutes, int minimumDailyMinutes, int additional,
                                 boolean byWeekday) {
        // 전부 배정됐으면 부족 안내는 없다 (30분씩 더 배정하기로 해서 다 들어간 일정에 "부족"이 뜨던 것을 막는다).
        if (shortage <= 0) return null;
        if (shortage > 0 && shortage <= roundingMinutes)
            return "과목별 시간 30분 단위 올림으로 " + durationLabel(roundingMinutes) + " 증가 · 그중 "
                    + durationLabel(shortage) + " 미배정\n"
                    + (byWeekday && additional > 0 ? "공부하는 날마다 " + durationLabel(additional) + "씩 더 배정 권장"
                    : minimumDailyMinutes > 0 ? "하루 " + durationLabel(minimumDailyMinutes) + "으로 늘리면 전부 배정 가능"
                    : "하루 시간을 30분 더 배정 권장");
        if (additional > 0)
            return byWeekday
                    ? "현재 일정은 학습시간이 부족합니다. 공부하는 날마다 약 " + additional + "분씩 더 필요해요."
                    : "현재 일정은 학습시간이 부족합니다. 하루 합계로 최소 " + minimumDailyMinutes + "분이 필요합니다.";
        if (shortage > 0)
            return "현재 입력으로는 " + durationLabel(shortage)
                    + "을 배정하지 못했어요. 하루 시간을 늘리거나 끝낼 날짜를 조정해 주세요.";
        return null;
    }

    /** "90" → "1시간 30분" (화면에 보여 줄 시간 표기) */
    static String durationLabel(int minutes) {
        if (minutes < 60) return minutes + "분";
        int rest = minutes % 60;
        return minutes / 60 + "시간" + (rest == 0 ? "" : " " + rest + "분");
    }

    /** 요일 → 분. null·빈 값이면 null(요일별 시간 안 씀). 0분인 요일은 쉬는 날로 보고 뺀다. */
    private static Map<Integer, Integer> normalizeWeekdayMinutes(Map<Integer, Integer> requested) {
        if (requested == null || requested.isEmpty()) return null;
        Map<Integer, Integer> minutes = new java.util.TreeMap<>();
        for (Map.Entry<Integer, Integer> e : requested.entrySet()) {
            Integer day = e.getKey(), n = e.getValue();
            if (day == null || day < 1 || day > 7)
                throw new IllegalArgumentException("요일 값은 월=1부터 일=7까지만 입력해 주세요.");
            if (n == null || n == 0) continue;
            if (n < 30 || n > 960)
                throw new IllegalArgumentException("요일별 공부시간은 30~960분으로 입력해 주세요.");
            minutes.put(day, n);
        }
        if (minutes.isEmpty())
            throw new IllegalArgumentException("공부할 요일을 월~일 중 최소 한 개 이상 선택해 주세요.");
        return java.util.Collections.unmodifiableMap(minutes);
    }

    /** start 포함, endExclusive 제외 구간에서 쓸 수 있는 시간의 합(분). */
    private static int sumCapacity(LocalDate start, LocalDate endExclusive, int[] caps) {
        int sum = 0;
        for (LocalDate date = start; date.isBefore(endExclusive); date = date.plusDays(1))
            sum = Math.addExact(sum, caps[date.getDayOfWeek().getValue()]);
        return sum;
    }

    /** "월 60분·토 240분" */
    public static String weekdayMinutesLabel(Map<Integer, Integer> minutes) {
        String[] names = {"월", "화", "수", "목", "금", "토", "일"};
        List<String> parts = new ArrayList<>();
        for (int i = 1; i <= 7; i++)
            if (minutes.get(i) != null) parts.add(names[i - 1] + " " + minutes.get(i) + "분");
        return String.join("·", parts);
    }

    /**
     * 목표 g 에 minutes 분을 과목 순서대로 배정하고 실제 배정한 분을 돌려준다.
     * 같은 날 같은 과목에 다시 배정하면 줄을 새로 만들지 않고 앞 줄에 더한다.
     */
    private static int assign(GoalWork g, int minutes, List<Allocation> allocations, LocalDate day) {
        int budget = minutes;
        for (SubjectWork subject : g.subjects) {
            if (budget <= 0) break;
            if (subject.remaining == 0) continue;
            int part = Math.min(budget, subject.remaining);
            subject.remaining -= part;
            g.remaining -= part;
            g.scheduled += part;
            budget -= part;
            boolean merged = false;
            for (int i = 0; i < allocations.size(); i++) {
                Allocation a = allocations.get(i);
                if (a.goalKey().equals(g.input.key()) && a.subjectName().equals(subject.input.name())) {
                    allocations.set(i, new Allocation(a.goalKey(), a.certificationName(),
                            a.subjectName(), a.minutes() + part));
                    merged = true;
                    break;
                }
            }
            if (!merged) allocations.add(new Allocation(g.input.key(), g.input.certificationName(),
                    subject.input.name(), part));
        }
        if (g.remaining == 0 && g.finishedOn == null) g.finishedOn = day;
        return minutes - budget;
    }

    private static Set<Integer> normalizeWeekdays(List<Integer> requested) {
        if (requested == null) return Set.of(1, 2, 3, 4, 5, 6, 7); // 기존 요청 호환
        if (requested.isEmpty() || requested.size() > 7)
            throw new IllegalArgumentException("공부할 요일을 월~일 중 최소 한 개 이상 선택해 주세요.");
        Set<Integer> days = new HashSet<>();
        for (Integer day : requested) {
            if (day == null || day < 1 || day > 7 || !days.add(day))
                throw new IllegalArgumentException("요일 값은 중복 없이 월=1부터 일=7까지만 입력해 주세요.");
        }
        return days;
    }

    /** start 포함, endExclusive 제외. 시험 당일은 계산에서 제외한다. */
    private static int countStudyDays(LocalDate start, LocalDate endExclusive, Set<Integer> days) {
        int count = 0;
        for (LocalDate date = start; date.isBefore(endExclusive); date = date.plusDays(1))
            if (days.contains(date.getDayOfWeek().getValue())) count++;
        return count;
    }

    private static LocalDate nextStudyDay(LocalDate start, Set<Integer> days) {
        LocalDate date = start;
        for (int i = 0; i < 7; i++, date = date.plusDays(1))
            if (days.contains(date.getDayOfWeek().getValue())) return date;
        throw new IllegalArgumentException("선택한 학습 요일이 없습니다.");
    }

    private static String weekdayLabels(Set<Integer> days) {
        String[] names = {"월", "화", "수", "목", "금", "토", "일"};
        List<String> chosen = new ArrayList<>();
        for (int i = 1; i <= 7; i++) if (days.contains(i)) chosen.add(names[i - 1]);
        return String.join("·", chosen);
    }

    private static boolean safeName(String s, int max) {
        return s != null && !s.isBlank() && s.length() <= max;
    }
    private static boolean dayIsBefore(LocalDate day, LocalDate deadline) {
        return day.isBefore(deadline);
    }
    /** 30분 단위로 올림 */
    static int ceilBlock(int minutes) {
        return (minutes + BLOCK_MINUTES - 1) / BLOCK_MINUTES * BLOCK_MINUTES;
    }
    /** 30분 단위로 내림 */
    static int floorBlock(int minutes) {
        return minutes / BLOCK_MINUTES * BLOCK_MINUTES;
    }
    private static double round(double v) {
        return Math.round(v * 100.0) / 100.0;
    }
    private static final class SubjectWork {
        final SubjectInput input;
        final double weight;
        final double speedFactor;
        final int originalMinutes;
        int remaining;
        SubjectWork(SubjectInput input, double weight, double speedFactor, int minutes) {
            this.input = input;
            this.weight = weight;
            this.speedFactor = speedFactor;
            this.originalMinutes = minutes;
            this.remaining = minutes;
        }
    }
    private static final class GoalWork {
        final GoalInput input;
        final List<SubjectWork> subjects;
        final int originalMinutes;
        final LocalDate startDate;
        final LocalDate effectiveStart;
        final LocalDate pacedEnd;
        final int dailyCap;
        int remaining;
        int scheduled;
        LocalDate finishedOn;
        GoalWork(GoalInput input, List<SubjectWork> subjects, int minutes,
                 LocalDate startDate, LocalDate effectiveStart, LocalDate pacedEnd, int dailyCap) {
            this.dailyCap = dailyCap;
            this.input = input;
            this.subjects = subjects;
            this.originalMinutes = minutes;
            this.remaining = minutes;
            this.startDate = startDate;
            this.effectiveStart = effectiveStart;
            this.pacedEnd = pacedEnd;
        }
    }
}
