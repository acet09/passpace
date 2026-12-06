package com.passpace.repository;

import com.passpace.service.MultiGoalPlanCalculator.Allocation;
import com.passpace.service.MultiGoalPlanCalculator.DaySchedule;
import com.passpace.service.MultiGoalPlanCalculator.PlanResponse;
import com.passpace.service.PlanReplanner.PlannedTask;
import org.springframework.jdbc.core.JdbcTemplate;
import org.springframework.jdbc.support.GeneratedKeyHolder;
import org.springframework.jdbc.support.KeyHolder;
import org.springframework.stereotype.Repository;
import org.springframework.transaction.annotation.Transactional;
import org.springframework.transaction.annotation.Isolation;

import java.sql.Date;
import java.sql.PreparedStatement;
import java.sql.Statement;
import java.time.LocalDate;
import java.util.ArrayList;
import java.util.List;
import java.util.Map;

/**
 * [동건] 챗봇이 계산한 계획을 마이페이지에서 볼 수 있게 넣어 두는 최소 저장소.
 *
 * 기존 ERD 테이블만 쓴다 (스키마 변경 없음).
 *   STUDY_PLANS         계획 1건  (plan_type = 'CHATBOT', 사용자당 status = 'ACTIVE' 는 1건)
 *   STUDY_PLAN_DETAILS  날짜·과목별 할 일 (created_by = 'CHATBOT')
 * 저장한 계획은 지우기 전까지 목록에 남는다. 그중 "지금 쓰는 계획" 하나만 ACTIVE 이고 나머지는 REPLACED(보관)이다.
 *   - 바로 사용으로 저장하면 쓰던 계획은 REPLACED 로 바뀌고 새 계획이 ACTIVE 가 된다
 *   - 목록에만 추가하면 새 계획이 REPLACED 로 들어가고 쓰던 계획은 그대로다
 *   - 상태 값은 학습기록(한결) 쪽이 읽는 ACTIVE·REPLACED 두 가지만 쓴다
 * 학습 계획·통계 담당 영역이 정식으로 만들어지면 이 클래스는 그쪽 저장 방식으로 교체한다.
 */
@Repository
public class ChatPlanStore {

    public static final String PLAN_TYPE = "CHATBOT";

    /** 마이페이지 표시용 할 일 한 줄 */
    public record Task(LocalDate date, String certificationName, String subjectName, int minutes, long taskId,
                       LocalDate carriedFromDate, int doneMinutes, boolean completed,
                       // [12-05] 같은 과목의 다른 분량에서 넘쳐서 넘어온 시간(분). withCarry(...) 가 채운다.
                       int carriedInMinutes) {
        public Task(LocalDate date, String certificationName, String subjectName, int minutes, long taskId) {
            this(date, certificationName, subjectName, minutes, taskId, null, 0, false, 0);
        }

        public Task(LocalDate date, String certificationName, String subjectName, int minutes, long taskId,
                    LocalDate carriedFromDate, int doneMinutes, boolean completed) {
            this(date, certificationName, subjectName, minutes, taskId, carriedFromDate, doneMinutes, completed, 0);
        }

        /**
         * [12-05] 진행한 것으로 인정하는 시간(분). 앱은 이 값을 그대로 쓴다 (따로 계산하지 않는다).
         * 조기 완료면 배정 시간 전부, 아니면 (이 할 일의 기록 + 같은 과목에서 넘어온 시간)을 배정 시간까지만 센다.
         */
        @com.fasterxml.jackson.annotation.JsonProperty("creditedMinutes")
        public int creditedMinutes() {
            return completed ? minutes : Math.min(minutes, Math.max(0, doneMinutes) + Math.max(0, carriedInMinutes));
        }

        /**
         * [12-05] 다른 날짜에서 옮겨 온 할 일의 종류 (옮기지 않았으면 null).
         *  PULLED_AHEAD    뒤 날짜의 분량을 앞으로 당겨 옴 ("다음 분량 미리 하기")
         *  BROUGHT_FORWARD 앞 날짜의 분량을 뒤로 옮겨 옴 (밀린 분량을 오늘로 가져온 경우 등)
         */
        @com.fasterxml.jackson.annotation.JsonProperty("moveKind")
        public String moveKind() {
            if (carriedFromDate == null || date == null || carriedFromDate.equals(date)) return null;
            return carriedFromDate.isAfter(date) ? "PULLED_AHEAD" : "BROUGHT_FORWARD";
        }
    }

    /**
     * [12-05] 넘친 공부 시간 넘기기. 한 할 일에 배정 시간보다 많이 기록하면(60분 배정에 90분 기록 등),
     * 넘친 시간은 같은 계획·같은 과목(자격증 + 과목 이름)의 아직 다 채우지 못한 다른 할 일로 넘어간다.
     *  - 날짜가 빠른 할 일부터 채운다 (날짜 → 할 일 번호 순, 날짜 없는 할 일은 맨 뒤). 받은 목록의 순서와 상관없다.
     *  - 조기 완료한 할 일은 이미 다 한 것으로 치므로 받지 않는다. 기록이 배정보다 많을 때만 그 차이를 내준다.
     *  - 과목이 다르면 섞지 않는다. 줄 곳이 없어 남은 시간은 버린다 (어느 할 일도 배정 시간을 넘겨 인정하지 않는다).
     * 서버의 모든 합계(밀린 학습·재편성·상담의 학습 현황)와 앱이 이 결과 하나를 쓴다.
     *
     * @return 받은 목록과 같은 순서의 목록 (carriedInMinutes 만 채워진다)
     */
    public static List<Task> withCarry(List<Task> tasks) {
        Map<String, Integer> pool = new java.util.HashMap<>();
        for (Task t : tasks) {
            int excess = Math.max(0, t.doneMinutes()) - Math.max(0, t.minutes());
            if (excess > 0) pool.merge(subjectKey(t), excess, Integer::sum);
        }
        if (pool.isEmpty() && tasks.stream().allMatch(t -> t.carriedInMinutes() == 0)) return tasks;
        // 채우는 순서: 날짜 → 할 일 번호. 미루기·당기기로 날짜가 바뀌어도 늘 "가장 빠른 분량부터" 채운다.
        List<Integer> order = new ArrayList<>();
        for (int i = 0; i < tasks.size(); i++) order.add(i);
        order.sort(java.util.Comparator.comparing((Integer i) -> tasks.get(i).date(),
                        java.util.Comparator.nullsLast(java.util.Comparator.naturalOrder()))
                .thenComparingLong(i -> tasks.get(i).taskId()));
        Task[] result = new Task[tasks.size()];
        for (int i : order) {
            Task t = tasks.get(i);
            int room = t.completed() ? 0 : Math.max(0, t.minutes()) - Math.max(0, t.doneMinutes());
            int left = pool.getOrDefault(subjectKey(t), 0);
            int given = Math.max(0, Math.min(room, left));
            if (given > 0) pool.put(subjectKey(t), left - given);
            result[i] = given == t.carriedInMinutes() ? t : new Task(t.date(), t.certificationName(), t.subjectName(),
                    t.minutes(), t.taskId(), t.carriedFromDate(), t.doneMinutes(), t.completed(), given);
        }
        return List.of(result);
    }

    private static String subjectKey(Task t) {
        return t.certificationName() + "|" + t.subjectName();
    }

    /**
     * [12-05] 진행한 것으로 인정하는 시간(분)의 합. tasks 는 withCarry(...) 를 거친 목록이어야 한다.
     *
     * @param beforeExclusive 이 날짜 전에 배정된 할 일만 (null 이면 전부)
     */
    public static int credited(List<Task> tasks, LocalDate beforeExclusive) {
        int sum = 0;
        for (Task t : tasks) {
            if (t.minutes() <= 0) continue;
            if (beforeExclusive != null && (t.date() == null || !t.date().isBefore(beforeExclusive))) continue;
            sum += t.creditedMinutes();
        }
        return sum;
    }

    /** 밀린 지 이 날수 이상이면 하루에 몰아서 하기 어렵다고 보고 "남은 날에 다시 나누기"를 먼저 권한다. */
    public static final int OVERDUE_STALE_DAYS = 3;

    /**
     * [12-05] 밀린 학습 (예전에는 앱이 계획을 훑어 직접 판단했다).
     *  taskIds          오늘 전에 배정됐는데 다 인정받지 못한 할 일 (오래된 날짜부터)
     *  remainingMinutes 그 할 일들의 남은 시간 합
     *  days             가장 오래 밀린 할 일이 며칠 지났는가
     *  stale            days 가 OVERDUE_STALE_DAYS 이상인가 (다시 나누기 권장)
     */
    public record Overdue(List<Long> taskIds, int remainingMinutes, int days, boolean stale) {
        public static Overdue of(List<Task> tasks, LocalDate today) {
            List<Long> ids = new ArrayList<>();
            int remaining = 0;
            LocalDate oldest = null;
            for (Task t : tasks) {
                if (t.taskId() <= 0 || t.date() == null || !t.date().isBefore(today)
                        || t.creditedMinutes() >= t.minutes()) continue;
                ids.add(t.taskId());
                remaining += t.minutes() - t.creditedMinutes();
                if (oldest == null || t.date().isBefore(oldest)) oldest = t.date();
            }
            int days = oldest == null ? 0 : (int) java.time.temporal.ChronoUnit.DAYS.between(oldest, today);
            return new Overdue(List.copyOf(ids), remaining, days, days >= OVERDUE_STALE_DAYS);
        }
    }

    /**
     * [12-02] "조기 학습 종료" 표시. 배정 시간보다 일찍 끝낸 할 일은 배정 시간도 공부 시간도 바꾸지 않고,
     * 그 할 일의 학습기록(STUDY_SESSIONS)의 소화도 칸(digestion_level, 지금까지 비어 있던 칸)에 100 을 적어 둔다.
     * 완료 판단: 기록 시간 ≥ 배정 시간 이거나, 소화도 100 인 기록이 있다.
     */
    public static final int DIGESTED = 100;

    /**
     * [12-02] 밀린 학습(오늘 전 날짜에 배정된 할 일)을 오늘로 가져온다. 원래 날짜는 carried_from_date 에 남긴다.
     * 일정 수정 화면은 지난 일정을 고칠 수 없게 막고 있어, 밀린 분량만 옮기는 길을 따로 둔다.
     */
    @Transactional
    public void bringTaskToToday(long userId, long planId, long taskId, LocalDate today) {
        requireOwned(userId, planId);
        // [12-05] 이미 다 한 분량(기록·조기 완료·같은 과목에서 넘어온 시간으로 채운 것)은 가져오지 않는다.
        for (Task t : tasksOf(userId, planId))
            if (t.taskId() == taskId && t.minutes() > 0 && t.creditedMinutes() >= t.minutes())
                throw new IllegalArgumentException("이미 끝낸 학습 항목이에요.");
        int rows = jdbc.update("""
                UPDATE STUDY_PLAN_DETAILS
                SET carried_from_date = COALESCE(carried_from_date, scheduled_date), scheduled_date = ?
                WHERE user_id = ? AND plan_id = ? AND task_id = ? AND scheduled_date < ?
                """, Date.valueOf(today), userId, planId, taskId, Date.valueOf(today));
        if (rows != 1) throw new IllegalArgumentException("밀린 학습 항목을 찾을 수 없습니다.");
        jdbc.update("UPDATE STUDY_PLANS SET version_no = version_no + 1 WHERE user_id = ? AND plan_id = ?",
                userId, planId);
    }

    /** 할 일을 조기 완료로 표시한다. 그 할 일에 공부한 기록이 하나는 있어야 한다. */
    @Transactional
    public void markTaskCompleted(long userId, long planId, long taskId) {
        requireOwned(userId, planId);
        Integer found = jdbc.queryForObject(
                "SELECT COUNT(*) FROM STUDY_PLAN_DETAILS WHERE task_id = ? AND plan_id = ? AND user_id = ?",
                Integer.class, taskId, planId, userId);
        if (found == null || found == 0) throw new IllegalArgumentException("학습 항목을 찾을 수 없습니다.");
        Long last = jdbc.queryForObject("SELECT MAX(session_id) FROM STUDY_SESSIONS WHERE task_id = ? AND user_id = ?",
                Long.class, taskId, userId);
        if (last == null) throw new IllegalArgumentException("공부한 기록이 있어야 완료로 표시할 수 있어요.");
        jdbc.update("UPDATE STUDY_SESSIONS SET digestion_level = ? WHERE session_id = ? AND user_id = ?",
                DIGESTED, last, userId);
    }

    /**
     * [12-03] 진행한 것으로 인정하는 시간(분)의 합. 앱의 진행률과 같은 규칙을 쓴다:
     *  - 할 일마다 배정 시간까지만 인정한다 (배정 60분에 120분을 기록해도 60분).
     *  - [12-05] 넘친 시간은 같은 과목의 다른 할 일로 넘어간다 (withCarry).
     *  - 조기 완료한 할 일은 기록 시간과 상관없이 배정 시간만큼 인정한다 (3분만 해도 60분).
     *  - 할 일에 연결하지 않은 기록은 어느 과목의 진행인지 알 수 없어 넣지 않는다.
     * 밀린 시간 = 어제까지 배정된 시간 − 이 값. (예전에는 모든 기록의 합을 써서, 한 과목만 몰아서 하거나
     * 과목 연결 없이 기록하면 앱은 "밀림"인데 서버는 "밀리지 않음"으로 달랐다.)
     *
     * @param beforeExclusive 이 날짜 전에 배정된 할 일만 (null 이면 전부)
     */
    public int creditedMinutes(long userId, long planId, LocalDate beforeExclusive) {
        return credited(tasksOf(userId, planId), beforeExclusive);
    }

    /** 저장된 챗봇 계획 */
    public record SavedPlan(long planId, String planName, int versionNo, LocalDate startDate, LocalDate endDate,
                            List<Task> tasks, boolean ai) {
        /** [12-05] 오늘(한국 날짜) 기준 밀린 학습. 할 일은 날짜순으로 읽어 온다. */
        @com.fasterxml.jackson.annotation.JsonProperty("overdue")
        public Overdue overdue() {
            return Overdue.of(tasks, com.passpace.util.KoreaClock.today());
        }
    }

    /** 계획 목록 한 줄 (할 일은 빼고 요약만) */
    public record PlanSummary(long planId, String planName, int versionNo, LocalDate startDate, LocalDate endDate,
                              boolean active, int days, int totalMinutes, boolean ai) {
    }

    /**
     * [12-02] 계획을 누가 짰는가. 테이블은 바꾸지 않고 할 일의 created_by 로 구분한다:
     * 상담 AI 가 짠 계획은 'CHATBOT', "학습계획 만들기"에서 직접 짠 계획은 'USER'.
     * (이름으로 구분하던 예전 계획 "직접 짠 학습계획 (…)" 도 직접 짠 것으로 본다.)
     */
    private static final String MANUAL_SQL = """
            (p.plan_name LIKE '직접 짠 학습계획%' OR EXISTS (SELECT 1 FROM STUDY_PLAN_DETAILS u
                 WHERE u.plan_id = p.plan_id AND u.user_id = p.user_id AND u.created_by = 'USER'))""";

    public boolean isManual(long userId, long planId) {
        Integer found = jdbc.queryForObject("SELECT COUNT(*) FROM STUDY_PLANS p WHERE p.user_id = ? AND p.plan_id = ? AND "
                + MANUAL_SQL, Integer.class, userId, planId);
        return found != null && found > 0;
    }

    /** 사용자가 붙인 이름을 다듬는다: 앞뒤 공백 제거, 줄바꿈 제거, 40자까지. 비었으면 null. */
    public static String cleanName(String name) {
        if (name == null) return null;
        String text = name.replaceAll("\\s+", " ").trim();
        if (text.isEmpty()) return null;
        return text.length() <= 40 ? text : text.substring(0, 40);
    }

    /** [12-02] 계획 이름 바꾸기 (일정·버전은 그대로). */
    @Transactional
    public String rename(long userId, long planId, String name) {
        String cleaned = cleanName(name);
        if (cleaned == null) throw new IllegalArgumentException("계획 이름을 입력해 주세요.");
        requireOwned(userId, planId);
        // 예전 계획은 이름("직접 짠 학습계획 (…)")으로만 직접 짠 것을 알 수 있다. 이름이 바뀌어도 구분이 남도록 옮겨 적는다.
        boolean manual = isManual(userId, planId);
        jdbc.update("UPDATE STUDY_PLANS SET plan_name = ? WHERE user_id = ? AND plan_id = ?", cleaned, userId, planId);
        if (manual)
            jdbc.update("UPDATE STUDY_PLAN_DETAILS SET created_by = 'USER' WHERE user_id = ? AND plan_id = ?",
                    userId, planId);
        return cleaned;
    }

    private final JdbcTemplate jdbc;

    public ChatPlanStore(JdbcTemplate jdbc) {
        this.jdbc = jdbc;
    }

    /** 새 계획을 저장하고 바로 사용한다 (쓰던 계획은 목록에 보관). */
    @Transactional
    public long replace(long userId, PlanResponse plan, Map<String, Long> subjectIds) {
        return save(userId, plan, subjectIds, true);
    }

    /**
     * @param subjectIds "목표키|과목명" → CERTIFICATION_SUBJECTS ID (모르면 없어도 됨)
     * @param activate   true 면 바로 사용(쓰던 계획은 보관), false 면 목록에만 추가
     * @return 새 계획 ID
     */
    @Transactional
    public long save(long userId, PlanResponse plan, Map<String, Long> subjectIds, boolean activate) {
        return save(userId, plan, subjectIds, activate, plan.weekdayMinutes());
    }

    /**
     * @param dayCaps 요일(1=월 … 7=일) → 그날 쓸 수 있는 시간(분). weekday_minutes 칸에 남겨 두었다가
     *                계획이 밀려 일정을 다시 짤 때 같은 요일·같은 시간으로 계산한다. 모르면 null.
     */
    @Transactional
    public long save(long userId, PlanResponse plan, Map<String, Long> subjectIds, boolean activate,
                     Map<Integer, Integer> dayCaps) {
        return save(userId, plan, subjectIds, activate, dayCaps, false, null);
    }

    @Transactional
    public long save(long userId, PlanResponse plan, Map<String, Long> subjectIds, boolean activate,
                     Map<Integer, Integer> dayCaps, boolean manual) {
        return save(userId, plan, subjectIds, activate, dayCaps, manual, null);
    }

    /** [12-02] 직접 짠 계획의 이름 앞머리. 상담 AI 가 짠 계획은 "AI 학습계획". */
    public static final String MANUAL_NAME = "직접 짠 학습계획";
    public static final String AI_NAME = "AI 학습계획";

    /**
     * @param manual     true = 사용자가 "학습계획 만들기" 화면에서 직접 짠 계획
     * @param customName 사용자가 붙인 이름. 없으면 자격증 이름을 이어 붙인 이름("정보처리기사 필기, SQLD").
     */
    @Transactional
    public long save(long userId, PlanResponse plan, Map<String, Long> subjectIds, boolean activate,
                     Map<Integer, Integer> dayCaps, boolean manual, String customName) {
        return save(userId, plan, subjectIds, activate, dayCaps, manual, customName, null);
    }

    /** 미리보기에서 비교한 "쓰던 계획"이 그사이 바뀌어 저장하지 않았다. */
    public static class PlanChangedException extends RuntimeException {
        public PlanChangedException() {
            super("사용 중인 계획이 바뀌었어요. 최신 변경 내용을 확인한 뒤 다시 저장해 주세요.");
        }
    }

    /**
     * @param compared 미리보기에서 비교한 쓰던 계획("계획번호:판번호", 없었으면 "none"). 바로 사용할 때 지금의
     *                 쓰던 계획과 다르면 저장하지 않는다 (PlanChangedException). 확인은 사용자 잠금 안에서 한다
     *                 → 확인과 저장 사이에 다른 저장이 끼어들지 못한다. null·빈 값이면 확인하지 않는다.
     */
    @Transactional
    public long save(long userId, PlanResponse plan, Map<String, Long> subjectIds, boolean activate,
                     Map<Integer, Integer> dayCaps, boolean manual, String customName, String compared) {
        if (plan.days().isEmpty()) throw new IllegalArgumentException("저장할 날짜별 계획이 없습니다.");
        lockOwner(userId);
        if (activate && compared != null && !compared.isBlank()) {
            List<String> now = jdbc.query("""
                    SELECT CONCAT(plan_id, ':', version_no) FROM STUDY_PLANS
                    WHERE user_id = ? AND plan_type = ? AND status = 'ACTIVE' ORDER BY plan_id DESC LIMIT 1
                    """, (rs, n) -> rs.getString(1), userId, PLAN_TYPE);
            if (!compared.equals(now.isEmpty() ? "none" : now.get(0))) throw new PlanChangedException();
        }
        if (activate)
            jdbc.update("UPDATE STUDY_PLANS SET status = 'REPLACED' WHERE user_id = ? AND plan_type = ? AND status = 'ACTIVE'",
                    userId, PLAN_TYPE);
        Integer version = jdbc.queryForObject(
                "SELECT COALESCE(MAX(version_no), 0) + 1 FROM STUDY_PLANS WHERE user_id = ? AND plan_type = ?",
                Integer.class, userId, PLAN_TYPE);
        LocalDate start = plan.days().get(0).date();
        LocalDate end = plan.days().get(plan.days().size() - 1).date();
        // [12-02] 이름은 사용자가 붙인 것, 없으면 자격증 이름만 ("정보처리기사 필기, SQLD").
        //         AI/직접 구분과 하루 시간은 이름에 넣지 않는다 (앱이 아이콘과 요약으로 보여 준다).
        String cleaned = cleanName(customName);
        String name = cleaned != null ? cleaned : String.join(", ",
                plan.goals().stream().map(g -> g.certificationName()).toList());
        // 요일별 가능시간을 ERD 의 weekday_minutes 칸에 {"1":60,"6":240} 모양으로 남긴다.
        String weekdayJson = dayCaps == null || dayCaps.isEmpty() ? null : "{" + String.join(",",
                new java.util.TreeMap<>(dayCaps).entrySet().stream()
                        .map(e -> "\"" + e.getKey() + "\":" + e.getValue()).toList()) + "}";
        String planName = name.length() <= 200 ? name : name.substring(0, 200);

        KeyHolder key = new GeneratedKeyHolder();
        jdbc.update(con -> {
            PreparedStatement ps = con.prepareStatement("""
                    INSERT INTO STUDY_PLANS (user_id, plan_name, plan_type, version_no, start_date, end_date, status,
                                             weekday_minutes)
                    VALUES (?, ?, ?, ?, ?, ?, ?, ?)
                    """, Statement.RETURN_GENERATED_KEYS);
            ps.setLong(1, userId);
            ps.setString(2, planName);
            ps.setString(3, PLAN_TYPE);
            ps.setInt(4, version == null ? 1 : version);
            ps.setDate(5, Date.valueOf(start));
            ps.setDate(6, Date.valueOf(end));
            ps.setString(7, activate ? "ACTIVE" : "REPLACED");
            ps.setString(8, weekdayJson);
            return ps;
        }, key);
        long planId = key.getKey().longValue();

        List<Object[]> rows = new ArrayList<>();
        for (DaySchedule day : plan.days()) {
            for (Allocation a : day.allocations()) {
                rows.add(new Object[]{userId, planId, subjectIds.get(a.goalKey() + "|" + a.subjectName()),
                        a.certificationName() + " · " + a.subjectName(), a.certificationName(), a.subjectName(),
                        Date.valueOf(day.date()), a.minutes()});
            }
        }
        // study_category 에는 자격증 이름을 넣어 둔다 (주별·월별로 자격증마다 묶어 보기 위한 값)
        jdbc.batchUpdate("""
                INSERT INTO STUDY_PLAN_DETAILS (user_id, plan_id, certification_subject_id, task_title, study_category,
                       subject_name, scheduled_date, estimated_minutes, created_by)
                VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)
                """, rows.stream().map(r -> {
            Object[] withSource = java.util.Arrays.copyOf(r, r.length + 1);
            withSource[r.length] = manual ? "USER" : "CHATBOT";
            return withSource;
        }).toList());
        return planId;
    }

    /** 지금 쓰는 챗봇 계획 (없으면 null) */
    @Transactional(readOnly = true, isolation = Isolation.REPEATABLE_READ)
    public SavedPlan findActive(long userId) {
        return load(userId, "status = 'ACTIVE'");
    }

    /** 목록의 계획 한 건을 할 일까지 (없거나 남의 계획이면 null) */
    @Transactional(readOnly = true, isolation = Isolation.REPEATABLE_READ)
    public SavedPlan find(long userId, long planId) {
        return load(userId, "status IN ('ACTIVE', 'REPLACED') AND plan_id = " + planId);
    }

    /** 저장한 계획 목록: 지금 쓰는 계획이 맨 위, 나머지는 최근에 저장한 순서 */
    public List<PlanSummary> list(long userId) {
        return jdbc.query("""
                SELECT p.plan_id, p.plan_name, p.version_no, p.start_date, p.end_date, p.status,
                       COUNT(DISTINCT t.scheduled_date) AS days, COALESCE(SUM(t.estimated_minutes), 0) AS minutes,
                       """ + MANUAL_SQL + """
                        AS manual
                FROM STUDY_PLANS p
                LEFT JOIN STUDY_PLAN_DETAILS t ON t.plan_id = p.plan_id AND t.user_id = p.user_id
                WHERE p.user_id = ? AND p.plan_type = ? AND p.status IN ('ACTIVE', 'REPLACED')
                GROUP BY p.plan_id, p.plan_name, p.version_no, p.start_date, p.end_date, p.status
                ORDER BY CASE WHEN p.status = 'ACTIVE' THEN 0 ELSE 1 END, p.plan_id DESC
                """, (rs, n) -> new PlanSummary(rs.getLong("plan_id"), rs.getString("plan_name"),
                rs.getInt("version_no"), rs.getObject("start_date", LocalDate.class),
                rs.getObject("end_date", LocalDate.class), "ACTIVE".equals(rs.getString("status")),
                rs.getInt("days"), rs.getInt("minutes"), !rs.getBoolean("manual")), userId, PLAN_TYPE);
    }

    /** 목록의 계획을 지금 쓰는 계획으로 바꾼다. 쓰던 계획은 목록에 보관된다. */
    @Transactional
    public void activate(long userId, long planId) {
        lockOwner(userId);
        requireOwned(userId, planId);
        jdbc.update("UPDATE STUDY_PLANS SET status = 'REPLACED' WHERE user_id = ? AND plan_type = ? AND status = 'ACTIVE'",
                userId, PLAN_TYPE);
        jdbc.update("UPDATE STUDY_PLANS SET status = 'ACTIVE' WHERE plan_id = ? AND user_id = ? AND plan_type = ?",
                planId, userId, PLAN_TYPE);
    }

    /**
     * 목록에서 계획을 지운다 (할 일까지 함께).
     * 학습기록이 이 계획의 할 일에 연결돼 있으면 기록이 끊기므로 지우지 않는다.
     */
    @Transactional
    public void delete(long userId, long planId) {
        lockOwner(userId);
        requireOwned(userId, planId);
        Integer linked = jdbc.queryForObject("""
                SELECT COUNT(*) FROM STUDY_SESSIONS s
                JOIN STUDY_PLAN_DETAILS t ON t.task_id = s.task_id
                WHERE t.plan_id = ? AND t.user_id = ?
                """, Integer.class, planId, userId);
        if (linked != null && linked > 0)
            throw new IllegalArgumentException("이 계획에 연결된 학습기록이 " + linked + "건 있어 삭제할 수 없습니다.");
        // 이 계획에 대한 재편성 추천 기록도 함께 지운다 (남아 있으면 계획을 지울 수 없다).
        jdbc.update("DELETE FROM AI_PLAN_PROPOSALS WHERE user_id = ? AND (current_plan_id = ? OR proposed_plan_id = ?)",
                userId, planId, planId);
        jdbc.update("DELETE FROM STUDY_PLAN_DETAILS WHERE plan_id = ? AND user_id = ?", planId, userId);
        jdbc.update("DELETE FROM STUDY_PLANS WHERE plan_id = ? AND user_id = ? AND plan_type = ?",
                planId, userId, PLAN_TYPE);
    }

    // ---------------------------------------------------------------------
    // 재편성 추천: 지금 쓰는 계획과 학습기록을 읽고, 추천·수락·거절을 AI_PLAN_PROPOSALS 에 남긴다
    // ---------------------------------------------------------------------

    /** 재편성 계산에 쓰는 지금 계획: 요일별 가능시간(없을 수 있음)과 과목 ID 가 붙은 할 일 */
    public record ReplanSource(long planId, String planName, LocalDate startDate, String weekdayMinutesJson,
                               List<PlannedTask> tasks) {
    }

    public static final String REASON_BEHIND = "BEHIND_SCHEDULE";

    /** 지금 쓰는 계획 (없으면 null) */
    public ReplanSource findActiveForReplan(long userId) {
        List<ReplanSource> plans = jdbc.query("""
                SELECT plan_id, plan_name, start_date, weekday_minutes FROM STUDY_PLANS
                WHERE user_id = ? AND plan_type = ? AND status = 'ACTIVE' ORDER BY plan_id DESC LIMIT 1
                """, (rs, n) -> new ReplanSource(rs.getLong("plan_id"), rs.getString("plan_name"),
                rs.getObject("start_date", LocalDate.class), rs.getString("weekday_minutes"), List.of()),
                userId, PLAN_TYPE);
        if (plans.isEmpty()) return null;
        ReplanSource p = plans.get(0);
        List<PlannedTask> tasks = jdbc.query("""
                SELECT scheduled_date, study_category, subject_name, certification_subject_id, estimated_minutes
                FROM STUDY_PLAN_DETAILS
                WHERE plan_id = ? AND user_id = ? AND scheduled_date IS NOT NULL AND estimated_minutes > 0
                ORDER BY scheduled_date, task_id
                """, (rs, n) -> new PlannedTask(rs.getObject("scheduled_date", LocalDate.class),
                rs.getString("study_category"), rs.getString("subject_name"),
                rs.getObject("certification_subject_id", Long.class), rs.getInt("estimated_minutes")),
                p.planId(), userId);
        return new ReplanSource(p.planId(), p.planName(), p.startDate(), p.weekdayMinutesJson(), tasks);
    }

    /** from 부터 beforeExclusive 전날까지 기록한 공부 시간(분). 할 일에 연결하지 않은 기록도 센다. */
    public int doneMinutes(long userId, LocalDate from, LocalDate beforeExclusive) {
        Integer sum = jdbc.queryForObject("""
                SELECT COALESCE(SUM(actual_minutes), 0) FROM STUDY_SESSIONS
                WHERE user_id = ? AND study_date >= ? AND study_date < ?
                """, Integer.class, userId, Date.valueOf(from), Date.valueOf(beforeExclusive));
        return sum == null ? 0 : sum;
    }

    /** 날짜 → 그날 기록한 공부 시간(분). from 부터 to 까지(둘 다 포함), 할 일에 연결하지 않은 기록도 센다. */
    public Map<LocalDate, Integer> doneByDay(long userId, LocalDate from, LocalDate to) {
        Map<LocalDate, Integer> done = new java.util.HashMap<>();
        jdbc.query("""
                SELECT study_date, COALESCE(SUM(actual_minutes), 0) AS minutes FROM STUDY_SESSIONS
                WHERE user_id = ? AND study_date >= ? AND study_date <= ?
                GROUP BY study_date
                """, rs -> {
            done.put(rs.getObject("study_date", LocalDate.class), rs.getInt("minutes"));
        }, userId, Date.valueOf(from), Date.valueOf(to));
        return done;
    }

    /** "자격증|과목" → 이 계획의 그 과목 할 일에 연결해 기록한 시간(분) */
    public Map<String, Integer> doneBySubject(long userId, long planId) {
        Map<String, Integer> done = new java.util.HashMap<>();
        jdbc.query("""
                SELECT t.study_category, t.subject_name, COALESCE(SUM(s.actual_minutes), 0) AS minutes
                FROM STUDY_SESSIONS s
                JOIN STUDY_PLAN_DETAILS t ON t.task_id = s.task_id AND t.user_id = s.user_id
                WHERE s.user_id = ? AND t.plan_id = ?
                GROUP BY t.study_category, t.subject_name
                """, rs -> {
            done.put(rs.getString("study_category") + "|" + rs.getString("subject_name"), rs.getInt("minutes"));
        }, userId, planId);
        return done;
    }

    /**
     * [12-02] 재편성할 때 오늘 분량을 새 계획으로 그대로 옮긴다: 그날의 할 일을 새 계획에 복사하고,
     * 그 할 일에 연결돼 있던 학습기록도 새 할 일로 옮긴다 → 오늘 공부한 것이 새 계획의 오늘 진행률에 그대로 보인다.
     * 새 계획의 시작일도 그날로 당긴다.
     */
    @Transactional
    public int carryTasks(long userId, long fromPlanId, long toPlanId, LocalDate date) {
        requireOwned(userId, toPlanId);
        List<Long> ids = jdbc.queryForList("""
                SELECT task_id FROM STUDY_PLAN_DETAILS
                WHERE user_id = ? AND plan_id = ? AND scheduled_date = ? ORDER BY task_id
                """, Long.class, userId, fromPlanId, Date.valueOf(date));
        for (Long oldId : ids) {
            KeyHolder key = new GeneratedKeyHolder();
            jdbc.update(con -> {
                PreparedStatement ps = con.prepareStatement("""
                        INSERT INTO STUDY_PLAN_DETAILS (user_id, plan_id, goal_id, certification_subject_id, task_title,
                               study_category, subject_name, scheduled_date, carried_from_date, estimated_minutes,
                               created_by)
                        SELECT user_id, ?, goal_id, certification_subject_id, task_title, study_category, subject_name,
                               scheduled_date, carried_from_date, estimated_minutes, created_by
                        FROM STUDY_PLAN_DETAILS WHERE task_id = ? AND user_id = ?
                        """, Statement.RETURN_GENERATED_KEYS);
                ps.setLong(1, toPlanId);
                ps.setLong(2, oldId);
                ps.setLong(3, userId);
                return ps;
            }, key);
            if (key.getKey() == null) continue;
            jdbc.update("UPDATE STUDY_SESSIONS SET task_id = ? WHERE task_id = ? AND user_id = ?",
                    key.getKey().longValue(), oldId, userId);
        }
        if (!ids.isEmpty())
            jdbc.update("UPDATE STUDY_PLANS SET start_date = LEAST(start_date, ?) WHERE plan_id = ? AND user_id = ?",
                    Date.valueOf(date), toPlanId, userId);
        return ids.size();
    }

    /**
     * [12-05] 재편성 수락: 새 계획 저장과 오늘 분량·오늘 기록 옮기기를 한 트랜잭션으로 한다
     * (예전에는 따로 불러서, 옮기기가 실패하면 새 계획만 남고 오늘 한 기록이 예전 계획에 남았다).
     *
     * @param carryDate 그날의 할 일과 기록을 fromPlanId 에서 새 계획으로 옮긴다. null 이면 옮기지 않는다.
     */
    @Transactional
    public long saveReplan(long userId, PlanResponse plan, Map<String, Long> subjectIds, Map<Integer, Integer> dayCaps,
                           boolean manual, String name, long fromPlanId, LocalDate carryDate) {
        long planId = save(userId, plan, subjectIds, true, dayCaps, manual, name, null);
        if (carryDate != null) carryTasks(userId, fromPlanId, planId, carryDate);
        return planId;
    }

    /** 이 계획의 재편성 추천을 최근 days 일 안에 거절했는가 (그동안은 다시 묻지 않는다) */
    public boolean dismissedRecently(long userId, long planId, int days) {
        Integer count = jdbc.queryForObject("""
                SELECT COUNT(*) FROM AI_PLAN_PROPOSALS
                WHERE user_id = ? AND current_plan_id = ? AND delay_reason_type = ?
                  AND acceptance_status = 'REJECTED' AND created_at >= DATE_SUB(NOW(), INTERVAL ? DAY)
                """, Integer.class, userId, planId, REASON_BEHIND, days);
        return count != null && count > 0;
    }

    /** 추천을 수락(proposedPlanId = 새 계획)했거나 거절(proposedPlanId = null)한 기록을 남긴다. */
    public void recordProposal(long userId, long currentPlanId, Long proposedPlanId, String note, String result) {
        recordProposal(userId, currentPlanId, proposedPlanId, note, result, "RULE");
    }

    /** modelName: the model that wrote the explanation shown to the user ("RULE" when it was the fixed text) */
    public void recordProposal(long userId, long currentPlanId, Long proposedPlanId, String note, String result,
                               String modelName) {
        boolean accepted = proposedPlanId != null;
        jdbc.update("""
                INSERT INTO AI_PLAN_PROPOSALS (user_id, current_plan_id, proposed_plan_id, delay_reason_type, delay_note,
                       model_name, proposal_result, acceptance_status, accepted_at)
                VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)
                """, userId, currentPlanId, proposedPlanId, REASON_BEHIND,
                note == null || note.length() <= 500 ? note : note.substring(0, 500),
                modelName == null || modelName.isBlank() ? "RULE"
                        : modelName.length() <= 100 ? modelName : modelName.substring(0, 100), result,
                accepted ? "ACCEPTED" : "REJECTED",
                accepted ? java.sql.Timestamp.valueOf(java.time.LocalDateTime.now()) : null);
    }

    private void lockOwner(long userId) {
        jdbc.queryForObject("SELECT user_id FROM USERS WHERE user_id = ? FOR UPDATE", Long.class, userId);
    }

    private void requireOwned(long userId, long planId) {
        Integer found = jdbc.queryForObject("""
                SELECT COUNT(*) FROM STUDY_PLANS
                WHERE plan_id = ? AND user_id = ? AND plan_type = ? AND status IN ('ACTIVE', 'REPLACED')
                FOR UPDATE
                """, Integer.class, planId, userId, PLAN_TYPE);
        if (found == null || found == 0) throw new IllegalArgumentException("저장한 계획을 찾을 수 없습니다.");
    }

    /** condition 은 이 클래스 안에서 만든 고정 문장만 넘긴다 (사용자 입력 아님). */
    private SavedPlan load(long userId, String condition) {
        List<SavedPlan> plans = jdbc.query("""
                SELECT p.plan_id, p.plan_name, p.version_no, p.start_date, p.end_date,
                       """ + MANUAL_SQL + """
                        AS manual
                FROM STUDY_PLANS p
                WHERE p.user_id = ? AND p.plan_type = ? AND\s""" + condition + """
                 ORDER BY plan_id DESC LIMIT 1
                """, (rs, n) -> new SavedPlan(rs.getLong("plan_id"), rs.getString("plan_name"), rs.getInt("version_no"),
                rs.getObject("start_date", LocalDate.class), rs.getObject("end_date", LocalDate.class), List.of(),
                !rs.getBoolean("manual")),
                userId, PLAN_TYPE);
        if (plans.isEmpty()) return null;
        SavedPlan p = plans.get(0);
        return new SavedPlan(p.planId(), p.planName(), p.versionNo(), p.startDate(), p.endDate(),
                tasksOf(userId, p.planId()), p.ai());
    }

    /** 계획의 할 일 전부 (날짜 → 할 일 번호 순). 넘친 시간 넘기기(withCarry)까지 적용한 목록이다. */
    public List<Task> tasksOf(long userId, long planId) {
        return withCarry(jdbc.query("""
                SELECT t.scheduled_date, t.study_category, t.subject_name, t.estimated_minutes, t.task_id,
                       t.carried_from_date,
                       COALESCE((SELECT SUM(s.actual_minutes) FROM STUDY_SESSIONS s
                                 WHERE s.task_id = t.task_id AND s.user_id = t.user_id), 0) AS done_minutes,
                       EXISTS (SELECT 1 FROM STUDY_SESSIONS d WHERE d.task_id = t.task_id AND d.user_id = t.user_id
                               AND d.digestion_level >= 100) AS completed
                FROM STUDY_PLAN_DETAILS t
                WHERE t.plan_id = ? AND t.user_id = ? ORDER BY t.scheduled_date IS NULL, t.scheduled_date, t.task_id
                """, (rs, n) -> new Task(rs.getObject("scheduled_date", LocalDate.class), rs.getString("study_category"),
                rs.getString("subject_name"), rs.getInt("estimated_minutes"), rs.getLong("task_id"),
                rs.getObject("carried_from_date", LocalDate.class), rs.getInt("done_minutes"),
                rs.getBoolean("completed")), planId, userId));
    }
}
