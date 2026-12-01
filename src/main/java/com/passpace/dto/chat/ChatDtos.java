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
     */
    public record PlanCard(List<PlanCardExam> exams, Integer dailyMinutes, List<Integer> weekdays,
                           Map<String, Integer> weekdayMinutes, Boolean split, Boolean calculated) {
    }

    /** 계획 카드의 시험 한 줄. 날짜는 YYYY-MM-DD (끝낼 날짜를 아직 안 골랐으면 null) */
    public record PlanCardExam(String key, String name, String startDate, String endDate) {
    }

    /**
     * 계획 카드에 반영할 변경. Java 가 범위를 확인한 값만 담는다. 바꾸지 않는 항목은 null.
     *
     * @param weekdayMinutes 요일("1"~"7") → 분. 값이 있으면 요일별 시간으로 바꾼다 (여기 없는 요일은 쉬는 날)
     */
    public record PlanChange(Integer dailyMinutes, List<Integer> weekdays, Map<String, Integer> weekdayMinutes,
                             List<PlanPeriod> periods) {
        public boolean isEmpty() {
            return dailyMinutes == null && weekdays == null && weekdayMinutes == null
                    && (periods == null || periods.isEmpty());
        }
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
     */
    public record ChatResponse(String answer, Long conId, int sampleSize, boolean statsAvailable,
                               String statsCondition, List<String> sources, String notice, boolean llmUsed,
                               PlanChange planChange) {
        public ChatResponse(String answer, Long conId, int sampleSize, boolean statsAvailable,
                            String statsCondition, List<String> sources, String notice, boolean llmUsed) {
            this(answer, conId, sampleSize, statsAvailable, statsCondition, sources, notice, llmUsed, null);
        }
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
