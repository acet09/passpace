package com.passpace.service;

import com.passpace.service.PlanReplanner.PlannedTask;

import java.time.LocalDate;
import java.time.format.TextStyle;
import java.util.ArrayList;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Locale;
import java.util.Map;
import java.util.TreeMap;

/**
 * [동건] 상담 도우미에 보여 줄 "내 학습 현황" 글 (순수 계산, DB 없음).
 *
 * 지금 쓰는 계획과 학습기록에서 얼마나 했고 얼마나 밀렸는지를 Java 가 계산해 글로 적는다.
 * LLM 은 이 글의 숫자만 말할 수 있다 (NumberGuard). 그래서 LLM 이 다시 계산하지 않아도 되게
 * 합계·비율·"하루 평균 얼마"까지 여기서 계산해 둔다.
 *
 * 밀린 시간의 기준은 홈 화면의 재편성 추천({@link PlanReplanner#status})과 같다.
 */
public final class StudyProgressBrief {

    /** 요일별 빠진 날을 볼 기간(일) */
    static final int PATTERN_DAYS = 28;
    private static final int RECENT_DAYS = 7;
    private static final int MAX_SUBJECTS = 12;

    private StudyProgressBrief() {
    }

    /**
     * @param planName      지금 쓰는 계획 이름 (계획이 없으면 null)
     * @param tasks         그 계획의 할 일 (계획이 없으면 빈 목록)
     * @param doneBeforeToday 어제까지 배정된 할 일에서 진행한 것으로 인정하는 시간(분).
     *                        할 일마다 배정 시간까지만, 조기 완료는 배정 시간만큼 (ChatPlanStore.creditedMinutes)
     * @param doneBySubject "자격증|과목" → 그 과목 할 일에 연결해 기록한 시간(분)
     * @param doneByDay     날짜 → 그날 기록한 시간(분). 최근 {@value #PATTERN_DAYS}일과 오늘
     */
    public static String describe(String planName, List<PlannedTask> tasks, int doneBeforeToday,
                                  Map<String, Integer> doneBySubject, Map<LocalDate, Integer> doneByDay,
                                  LocalDate today) {
        StringBuilder sb = new StringBuilder();
        TreeMap<LocalDate, Integer> plannedByDay = new TreeMap<>();
        for (PlannedTask t : tasks) plannedByDay.merge(t.date(), t.minutes(), Integer::sum);

        if (planName == null || tasks.isEmpty()) {
            sb.append("지금 쓰는 학습계획: 없음 (계획 카드에서 계산한 뒤 \"이 계획을 학습계획에 넣기\"로 저장해야 진행 상황을 볼 수 있음)\n");
        } else {
            LocalDate first = plannedByDay.firstKey(), last = plannedByDay.lastKey();
            PlanReplanner.Status status = PlanReplanner.status(tasks, doneBeforeToday, today);
            sb.append("지금 쓰는 학습계획: ").append(planName).append("\n")
                    .append("계획 기간: ").append(first).append(" ~ ").append(last).append("\n")
                    .append("전체 계획 ").append(minutes(status.totalMinutes()))
                    .append(" / 어제까지 배정 ").append(minutes(status.dueMinutes()))
                    .append(" / 어제까지 진행 ").append(minutes(status.doneMinutes()))
                    .append(" / 밀린 시간 ").append(minutes(status.behindMinutes()))
                    .append(" (전체 계획의 ").append(status.behindPercent()).append("%)\n");
            if (last.isBefore(today)) {
                sb.append("계획 기간이 끝남\n");
            } else {
                sb.append("재편성 추천: ").append(status.needed()
                        ? "해당 (밀린 시간이 전체의 " + status.thresholdPercent()
                        + "% 이상. 홈 화면에 \"계획이 밀렸어요. 일정을 다시 짤까요?\" 카드가 뜨고, \"다시 짠 일정 보기\"로 남은 양을 다시 나눌 수 있음)"
                        : "해당 없음 (밀린 시간이 전체의 " + status.thresholdPercent() + "% 이상일 때 홈 화면에 뜸)")
                        .append("\n");
                int leftDays = 0, leftPlanned = 0;
                for (Map.Entry<LocalDate, Integer> e : plannedByDay.entrySet())
                    if (!e.getKey().isBefore(today)) {
                        leftDays++;
                        leftPlanned += e.getValue();
                    }
                if (leftDays > 0) {
                    int remaining = Math.max(0, status.totalMinutes() - status.doneMinutes());
                    sb.append("남은 공부일 ").append(leftDays).append("일 (오늘 포함). 그날들에 원래 배정된 양 ")
                            .append(minutes(leftPlanned)).append(", 하루 평균 ").append(minutes(ceil(leftPlanned, leftDays)))
                            .append(". 밀린 양까지 남은 공부량 ").append(minutes(remaining))
                            .append("을 같은 날들에 나누면 하루 평균 ").append(minutes(ceil(remaining, leftDays))).append("\n");
                }
            }
            sb.append("오늘 배정: ").append(todayTasks(tasks, today))
                    .append(" / 오늘 기록 ").append(minutes(doneByDay.getOrDefault(today, 0))).append("\n");
            sb.append(subjects(tasks, doneBySubject));
        }

        // 최근 7일 (어제까지)
        int plannedSum = 0, doneSum = 0, studiedDays = 0;
        StringBuilder recent = new StringBuilder();
        for (int i = RECENT_DAYS; i >= 1; i--) {
            LocalDate day = today.minusDays(i);
            int planned = plannedByDay.getOrDefault(day, 0), done = doneByDay.getOrDefault(day, 0);
            plannedSum += planned;
            doneSum += done;
            if (done > 0) studiedDays++;
            recent.append("- ").append(day.getMonthValue()).append("월 ").append(day.getDayOfMonth()).append("일(")
                    .append(dayName(day)).append("): 계획 ").append(planned).append("분 / 기록 ").append(done).append("분\n");
        }
        if (plannedSum == 0 && doneSum == 0) {
            sb.append("최근 7일(어제까지): 계획도 학습기록도 없음\n");
        } else {
            sb.append("최근 7일(어제까지) 날짜별:\n").append(recent)
                    .append("최근 7일 합계: 계획 ").append(minutes(plannedSum)).append(" / 기록 ").append(minutes(doneSum))
                    .append(" / 기록한 날 ").append(studiedDays).append("일");
            if (plannedSum > 0)
                sb.append(" / 계획 대비 ").append((int) Math.floor(doneSum * 100.0 / plannedSum)).append("%");
            sb.append("\n");
        }
        sb.append(missedWeekdays(plannedByDay, doneByDay, today));
        sb.append("주의: 기록이 없는 날은 공부를 안 한 날일 수도, 기록만 안 한 날일 수도 있음\n");
        return sb.toString();
    }

    /** Reads the active plan and study records of a user and describes them. Returns null when it cannot be read. */
    public static String read(com.passpace.repository.ChatPlanStore store, long userId, LocalDate today) {
        try {
            com.passpace.repository.ChatPlanStore.ReplanSource plan = store.findActiveForReplan(userId);
            Map<LocalDate, Integer> doneByDay = store.doneByDay(userId, today.minusDays(PATTERN_DAYS), today);
            if (plan == null || plan.tasks().isEmpty())
                return describe(null, List.of(), 0, Map.of(), doneByDay, today);
            // [12-03] 앱의 진행률과 같은 규칙: 할 일마다 배정 시간까지만, 조기 완료는 배정 시간만큼 인정한다.
            return describe(plan.planName(), plan.tasks(),
                    store.creditedMinutes(userId, plan.planId(), today),
                    store.doneBySubject(userId, plan.planId()), doneByDay, today);
        } catch (org.springframework.dao.DataAccessException e) {
            return null;
        }
    }

    private static String todayTasks(List<PlannedTask> tasks, LocalDate today) {
        List<String> items = new ArrayList<>();
        for (PlannedTask t : tasks)
            if (t.date().equals(today))
                items.add(t.certificationName() + " · " + t.subjectName() + " " + t.minutes() + "분");
        return items.isEmpty() ? "없음" : String.join(", ", items);
    }

    /** 과목별 계획한 시간과 그 과목 할 일에 연결해 기록한 시간 */
    private static String subjects(List<PlannedTask> tasks, Map<String, Integer> doneBySubject) {
        Map<String, Integer> planned = new LinkedHashMap<>();
        for (PlannedTask t : tasks) planned.merge(t.certificationName() + "|" + t.subjectName(), t.minutes(), Integer::sum);
        StringBuilder sb = new StringBuilder("과목별 (전체 계획 / 그 과목 할 일에 연결한 기록):\n");
        int shown = 0;
        for (Map.Entry<String, Integer> e : planned.entrySet()) {
            if (shown++ == MAX_SUBJECTS) break;
            sb.append("- ").append(e.getKey().replace("|", " · ")).append(": 계획 ").append(minutes(e.getValue()))
                    .append(" / 기록 ").append(minutes(doneBySubject.getOrDefault(e.getKey(), 0))).append("\n");
        }
        return sb.toString();
    }

    /** 최근 4주 동안 계획이 있던 날 가운데 기록이 없던 날을 요일별로 센다 (어느 요일에 자주 빠지는지) */
    private static String missedWeekdays(Map<LocalDate, Integer> plannedByDay, Map<LocalDate, Integer> doneByDay,
                                         LocalDate today) {
        int[] planned = new int[8], missed = new int[8];
        for (int i = PATTERN_DAYS; i >= 1; i--) {
            LocalDate day = today.minusDays(i);
            if (plannedByDay.getOrDefault(day, 0) <= 0) continue;
            int weekday = day.getDayOfWeek().getValue();
            planned[weekday]++;
            if (doneByDay.getOrDefault(day, 0) <= 0) missed[weekday]++;
        }
        List<String> items = new ArrayList<>();
        String names = "월화수목금토일";
        for (int d = 1; d <= 7; d++)
            if (planned[d] > 0)
                items.add(names.charAt(d - 1) + "요일 " + planned[d] + "일 중 " + missed[d] + "일");
        return items.isEmpty() ? "" : "최근 4주 요일별 (계획이 있던 날 중 기록이 없던 날): " + String.join(", ", items) + "\n";
    }

    private static int ceil(int total, int parts) {
        return parts <= 0 ? 0 : (total + parts - 1) / parts;
    }

    private static String dayName(LocalDate day) {
        return day.getDayOfWeek().getDisplayName(TextStyle.SHORT, Locale.KOREAN);
    }

    /** 150 → "150분(2시간 30분)", 120 → "120분(2시간)", 45 → "45분" */
    static String minutes(int minutes) {
        if (minutes < 60) return minutes + "분";
        return minutes + "분(" + (minutes / 60) + "시간" + (minutes % 60 == 0 ? "" : " " + (minutes % 60) + "분") + ")";
    }
}
