package com.passpace.dto.chat;

import com.passpace.constant.ExamType;
import com.passpace.constant.MajorType;

import java.time.LocalDate;
import java.util.List;
import java.util.Map;

/** [동건] 챗봇에서 주고받는 값들 (record 모음) */
public final class ChatDtos {

    private ChatDtos() {
    }

    // ------------------------------------------------------------------
    // 화면 ↔ 서버
    // ------------------------------------------------------------------

    /**
     * POST /api/chat 요청 본문. conId 는 같은 대화방에서 이어 물을 때 (처음엔 null)
     *
     * @param plan 앱에 열려 있는 계획 카드의 지금 상태 (없으면 null — 웹 화면과 예전 앱은 보내지 않는다)
     */
    public record ChatRequest(String message, Long conId, PlanCard plan) {
        public ChatRequest(String message, Long conId) {
            this(message, conId, null);
        }
    }

    /**
     * 앱의 계획 카드 상태. "주말은 빼줘" 같은 조정 요청을 이 값에 비추어 읽는다.
     *
     * @param dailyMinutes   하루 공부시간(분). 요일별·자격증별 시간을 쓰는 중이면 null
     * @param weekdays       공부 요일 (1=월 … 7=일)
     * @param weekdayMinutes 요일별 시간을 쓰는 중이면 요일("1"~"7") → 분, 아니면 null
     * @param split          자격증별로 시간을 나눠 쓰는 중인가
     * @param calculated     이미 한 번 계산한 카드인가
     * @param result         계산한 카드면 그 결과 요약 (결과 해설에 쓴다. 예전 앱은 보내지 않는다)
     */
    public record PlanCard(List<PlanCardExam> exams, Integer dailyMinutes, List<Integer> weekdays,
                           Map<String, Integer> weekdayMinutes, Boolean split, Boolean calculated,
                           PlanCardResult result) {
        public PlanCard(List<PlanCardExam> exams, Integer dailyMinutes, List<Integer> weekdays,
                        Map<String, Integer> weekdayMinutes, Boolean split, Boolean calculated) {
            this(exams, dailyMinutes, weekdays, weekdayMinutes, split, calculated, null);
        }
    }

    /**
     * 계획 카드의 시험 한 줄. 날짜는 YYYY-MM-DD (끝낼 날짜를 아직 안 골랐으면 null)
     *
     * @param subjects     과목과 지금 고른 이해도 (예전 앱은 보내지 않는다)
     * @param dailyMinutes 자격증별 시간을 쓰는 중이면 이 시험의 하루 시간(분), 아니면 null
     */
    public record PlanCardExam(String key, String name, String startDate, String endDate,
                               List<PlanCardSubject> subjects, Integer dailyMinutes) {
        public PlanCardExam(String key, String name, String startDate, String endDate) {
            this(key, name, startDate, endDate, null, null);
        }

        public PlanCardExam(String key, String name, String startDate, String endDate, List<PlanCardSubject> subjects) {
            this(key, name, startDate, endDate, subjects, null);
        }
    }

    /** 과목의 사전 이해도: 1=낯섦, 2=보통, 3=익숙함 (아직 안 골랐으면 null) */
    public record PlanCardSubject(String name, Integer level) {
    }

    /**
     * 계획 카드의 계산 결과 요약 (앱이 서버 계산 결과에서 옮겨 적은 값, 단위는 분).
     *
     * @param minimumDailyMinutes    부족하지 않으려면 필요한 하루 시간 (모르면 null)
     * @param additionalDailyMinutes 지금보다 더 필요한 하루 시간
     * @param studyDays              공부가 배정된 날 수
     */
    public record PlanCardResult(Integer requiredMinutes, Integer shortfallMinutes, Boolean feasible,
                                 Integer minimumDailyMinutes, Integer additionalDailyMinutes, Integer studyDays,
                                 List<PlanCardGoalResult> goals) {
    }

    /** 시험별 계산 결과: 필요한 시간, 배정하지 못한 시간 */
    public record PlanCardGoalResult(String key, Integer requiredMinutes, Integer shortfallMinutes) {
    }

    /**
     * 계획 카드에 반영할 변경. Java 가 범위를 확인한 값만 담는다. 바꾸지 않는 항목은 null.
     *
     * @param weekdayMinutes 요일("1"~"7") → 분. 값이 있으면 요일별 시간으로 바꾼다 (여기 없는 요일은 쉬는 날)
     * @param levels         과목별 이해도 변경
     * @param examMinutes    시험 key → 그 시험의 하루 시간(분). 값이 있으면 자격증별 시간으로 바꾼다 (카드의 모든 시험이 들어 있다)
     */
    public record PlanChange(Integer dailyMinutes, List<Integer> weekdays, Map<String, Integer> weekdayMinutes,
                             List<PlanPeriod> periods, List<PlanLevel> levels, Map<String, Integer> examMinutes) {
        public PlanChange(Integer dailyMinutes, List<Integer> weekdays, Map<String, Integer> weekdayMinutes,
                          List<PlanPeriod> periods) {
            this(dailyMinutes, weekdays, weekdayMinutes, periods, null, null);
        }

        public PlanChange(Integer dailyMinutes, List<Integer> weekdays, Map<String, Integer> weekdayMinutes,
                          List<PlanPeriod> periods, List<PlanLevel> levels) {
            this(dailyMinutes, weekdays, weekdayMinutes, periods, levels, null);
        }

        public boolean isEmpty() {
            return dailyMinutes == null && weekdays == null && weekdayMinutes == null
                    && (periods == null || periods.isEmpty()) && (levels == null || levels.isEmpty())
                    && (examMinutes == null || examMinutes.isEmpty());
        }
    }

    /**
     * [12-05] 계획 카드를 열 때 넣어 둘 처음 값. 서버가 질문 글에서 읽은 것이고(ChatPlanQuestion), 말하지 않은 항목은 null.
     * 앱은 이 값을 카드에 넣기만 한다 (질문 글을 직접 읽지 않는다).
     *
     * @param exams          카드를 열 시험 이름 (카탈로그의 certificationName)
     * @param dailyMinutes   하루 총 공부시간(분). 자격증별 시간을 모두 읽었으면 그 합, 요일별 시간이면 가장 긴 요일의 시간
     * @param examMinutes    시험 이름 → 그 시험의 하루 시간(분). 값이 있으면 자격증별 시간으로 연다
     *                       (일부 시험만 들어 있으면 빠진 시험은 카드에서 묻는다)
     * @param weekdays       공부 요일 (1=월 … 7=일)
     * @param weekdayMinutes 요일("1"~"7") → 분. 값이 있으면 요일별 시간으로 연다
     * @param startDate      공부 시작일 YYYY-MM-DD
     * @param endDate        끝낼 날짜 YYYY-MM-DD
     * @param budgetHours    "총 100시간"처럼 말한 전체 공부시간(시간)
     */
    public record PlanSetup(List<String> exams, Integer dailyMinutes, Map<String, Integer> examMinutes,
                            List<Integer> weekdays, Map<String, Integer> weekdayMinutes,
                            String startDate, String endDate, Integer budgetHours,
                            Map<String, PlanPeriod> examPeriods) {
        public PlanSetup(List<String> exams, Integer dailyMinutes, Map<String, Integer> examMinutes,
                         List<Integer> weekdays, Map<String, Integer> weekdayMinutes,
                         String startDate, String endDate, Integer budgetHours) {
            this(exams, dailyMinutes, examMinutes, weekdays, weekdayMinutes, startDate, endDate, budgetHours, null);
        }

        /** [12-07] 시험마다 공부 기간을 따로 정한 사본 (시험 이름 → 기간. 리눅스마스터 2급 "둘 다"의 2단계 계획) */
        public PlanSetup withExamPeriods(Map<String, PlanPeriod> periods) {
            return new PlanSetup(exams, dailyMinutes, examMinutes, weekdays, weekdayMinutes, startDate, endDate,
                    budgetHours, periods == null || periods.isEmpty() ? null : Map.copyOf(periods));
        }
    }

    /** 과목 하나의 이해도 변경 (level: 1=낯섦, 2=보통, 3=익숙함) */
    public record PlanLevel(String key, String subject, int level) {
    }

    /** 시험 하나의 공부 기간 변경. 바꾸지 않는 쪽 날짜는 null */
    public record PlanPeriod(String key, String startDate, String endDate) {
    }

    /**
     * POST /api/chat 응답 본문
     *
     * @param answer         사용자에게 보여 줄 답변
     * @param conId          대화방 ID (다음 질문 때 그대로 보내면 앞 질문의 조건을 이어 쓴다)
     * @param sampleSize     통계에 쓴 합격 후기 수
     * @param statsAvailable 표본이 기준(10건) 이상이라 통계를 썼는지
     * @param statsCondition 통계를 낸 조건 설명 (조건을 넓혔으면 그 단계)
     * @param sources        근거로 쓴 후기 출처 URL (최대 3개)
     * @param notice         안내 문구 (LLM 연결 실패, 표본 부족 등)
     * @param llmUsed        LLM 이 쓴 답변인지 (false 면 Java 기본 안내)
     * @param planChange     계획 카드에 반영할 변경 (조정 요청이 아니면 null)
     * @param planGoals      계획 카드를 열 시험 이름 (카탈로그의 certificationName). 상담 도우미가 질문에서 읽은 것이고,
     *                       null 이면 앱이 질문 글에서 직접 자격증을 찾는다
     * @param planGoalMinutes 시험 이름 → 그 시험에 쓸 하루 시간(분). 질문에서 자격증마다 시간을 따로 말했을 때만 (planGoals 의 모든 시험)
     * @param planSetup      [12-05] 계획 카드를 열 때(notice = AUTO_PLAN_SETUP) 넣어 둘 처음 값. 그 밖에는 null
     */
    public record ChatResponse(String answer, Long conId, int sampleSize, boolean statsAvailable,
                               String statsCondition, List<String> sources, String notice, boolean llmUsed,
                               PlanChange planChange, List<String> planGoals,
                               Map<String, Integer> planGoalMinutes, PlanSetup planSetup) {
        public ChatResponse(String answer, Long conId, int sampleSize, boolean statsAvailable,
                            String statsCondition, List<String> sources, String notice, boolean llmUsed,
                            PlanChange planChange, List<String> planGoals, Map<String, Integer> planGoalMinutes) {
            this(answer, conId, sampleSize, statsAvailable, statsCondition, sources, notice, llmUsed, planChange,
                    planGoals, planGoalMinutes, null);
        }

        /** 같은 답에 계획 카드 변경만 붙인다 */
        public ChatResponse withPlanChange(PlanChange change) {
            return new ChatResponse(answer, conId, sampleSize, statsAvailable, statsCondition, sources, notice,
                    llmUsed, change, planGoals, planGoalMinutes, planSetup);
        }

        public ChatResponse(String answer, Long conId, int sampleSize, boolean statsAvailable,
                            String statsCondition, List<String> sources, String notice, boolean llmUsed,
                            PlanChange planChange, List<String> planGoals) {
            this(answer, conId, sampleSize, statsAvailable, statsCondition, sources, notice, llmUsed, planChange,
                    planGoals, null, null);
        }

        public ChatResponse(String answer, Long conId, int sampleSize, boolean statsAvailable,
                            String statsCondition, List<String> sources, String notice, boolean llmUsed,
                            PlanChange planChange) {
            this(answer, conId, sampleSize, statsAvailable, statsCondition, sources, notice, llmUsed, planChange, null);
        }

        public ChatResponse(String answer, Long conId, int sampleSize, boolean statsAvailable,
                            String statsCondition, List<String> sources, String notice, boolean llmUsed) {
            this(answer, conId, sampleSize, statsAvailable, statsCondition, sources, notice, llmUsed, null);
        }
    }

    /** [12-02] Conversation list row (my conversations, newest first) */
    public record ConversationSummary(Long conId, String title, java.time.LocalDateTime createdAt,
                                      java.time.LocalDateTime lastMessageAt, int messageCount) {
    }

    /** [12-02] One stored message of a conversation, oldest first */
    public record ConversationMessage(Long messageId, String role, String content,
                                      java.time.LocalDateTime createdAt) {
    }

    /** 대화방에 저장된 말 한 건 (role: user / assistant) */
    public record ChatTurn(String role, String content) {
    }

    // ------------------------------------------------------------------
    // 처리 단계별 값
    // ------------------------------------------------------------------

    /**
     * ① 질문에서 뽑은 조건 (없으면 null)
     *
     * @param examDatePast 연도까지 적은 시험일이 이미 지났는지 → 사용자에게 다시 물어본다
     */
    public record ExtractedCondition(MajorType majorType, ExamType examType, LocalDate examDate,
                                     boolean examDatePast, Integer dailyMinutes) {

        public ExtractedCondition withMissingFilled(ExtractedCondition other) {
            return new ExtractedCondition(
                    majorType != null ? majorType : other.majorType(),
                    examType != null ? examType : other.examType(),
                    examDate != null ? examDate : other.examDate(),
                    examDatePast,
                    dailyMinutes != null ? dailyMinutes : other.dailyMinutes());
        }
    }

    /** ② Java 가 계산한 계획 숫자 */
    public record PlanNumbers(int remainingDays, int weeks, int dailyMinutes, double totalHours,
                              List<PhasePlan> phases, List<SubjectPlan> subjects) {
    }

    /** 단계 (기초·이론 → 기출 반복 → 마무리) */
    public record PhasePlan(int order, String name, String rangeLabel, int percent, int days, double hours, String focus) {
    }

    /** 과목별 배분 (기획안 3.3: 이해도 1단계 1.3 / 2단계 1.0 / 3단계 0.7) */
    public record SubjectPlan(String subjectName, Integer familiarity, double weight, double hours) {
    }

    /** ③ 유사 집단 통계 */
    public record StatsSummary(boolean available, String conditionLabel, int sampleSize, int totalCount,
                               int passCount, int failCount,
                               Integer avgDailyMinutes, Integer medianDailyMinutes,
                               Integer minDailyMinutes, Integer maxDailyMinutes,
                               Integer avgTotalHours, Integer avgPrepDays,
                               String topMethodCode, int topMethodCount,
                               Integer failAvgDailyMinutes, List<Evidence> evidences) {
    }

    /** 근거 후기 1건 ([근거 n] 으로 LLM 에 전달) */
    public record Evidence(int no, String text, String url, Integer prepDays, Integer dailyMinutes) {
    }

    /** ④ 답변 생성 결과 */
    public record ComposedAnswer(String text, boolean llmUsed, List<String> sources, String notice) {
    }
}
