package com.passpace.service;

import com.fasterxml.jackson.core.JsonProcessingException;
import com.fasterxml.jackson.databind.JsonNode;
import com.fasterxml.jackson.databind.ObjectMapper;
import com.passpace.client.ClaudeClient;
import com.passpace.error.exception.LlmUnavailableException;
import com.passpace.service.MultiGoalPlanCalculator.DaySchedule;
import com.passpace.service.MultiGoalPlanCalculator.GoalSummary;
import com.passpace.service.MultiGoalPlanCalculator.PlanResponse;
import com.passpace.service.MultiGoalPlanCalculator.SubjectSummary;
import org.slf4j.Logger;
import org.slf4j.LoggerFactory;
import org.springframework.core.io.ClassPathResource;
import org.springframework.stereotype.Service;

import java.io.IOException;
import java.nio.charset.StandardCharsets;
import java.util.ArrayList;
import java.util.List;
import java.util.Map;
import java.util.Set;

/**
 * [동건 · 12-02] AI 재편성 + 지연 원인 분석 (기획안 미구현 #2).
 *
 * 일정을 다시 나누는 계산은 지금처럼 Java({@link PlanReplanner} → {@link MultiGoalPlanCalculator})가 한다.
 * 여기서는 사용자가 고른 지연 사유와 Java 가 계산한 값(밀린 정도·다시 짠 일정·내 학습 현황)을 LLM 에 주고
 * 원인 분석·일정 설명·실천 방법을 문장으로 받는다.
 *   - 문장 속 숫자가 자료에 없으면 한 번 다시 요청하고, 그래도 있으면 버린다 (NumberGuard)
 *   - LLM 을 쓸 수 없거나 검증에 실패하면 사유별 기본 문장으로 대신한다 (llmUsed = false)
 */
@Service
public class ReplanAdvisor {

    /** 지연 사유. 앱의 선택지와 같다. */
    public enum Reason {
        BUSY("바빠서 공부할 시간이 없었어요"),
        HARD("과목이 어려워서 진도가 느렸어요"),
        CONDITION("컨디션·건강이 좋지 않았어요"),
        OTHER("기타");

        private final String label;

        Reason(String label) {
            this.label = label;
        }

        public String label() {
            return label;
        }

        public static Reason of(String code) {
            if (code != null) for (Reason r : values()) if (r.name().equalsIgnoreCase(code.trim())) return r;
            return OTHER;
        }
    }

    /**
     * @param analysis  왜 밀렸는지
     * @param plan      다시 짠 일정이 어떻게 바뀌는지
     * @param tips      남은 기간에 지킬 방법
     * @param modelName 문장을 쓴 모델 (기본 문장이면 "RULE")
     */
    public record Advice(String reason, String reasonLabel, String detail, String analysis, String plan,
                         List<String> tips, boolean llmUsed, String modelName) {
    }

    private static final Logger log = LoggerFactory.getLogger(ReplanAdvisor.class);
    static final int MAX_DETAIL = 200;
    private static final long MAX_TOKENS = 1200;
    private static final int MAX_TIPS = 3;

    private final ClaudeClient llm;
    private final ObjectMapper objectMapper;
    private final String systemPrompt;
    private final NumberGuard numberGuard = new NumberGuard();

    public ReplanAdvisor(ClaudeClient llm, ObjectMapper objectMapper) throws IOException {
        this.llm = llm;
        this.objectMapper = objectMapper;
        this.systemPrompt = new ClassPathResource("prompts/replan_advice_system.txt")
                .getContentAsString(StandardCharsets.UTF_8);
    }

    /**
     * @param detail   사용자가 직접 쓴 사유 (없으면 null)
     * @param progress 내 학습 현황 글 ({@link StudyProgressBrief}, 없으면 null)
     */
    public Advice advise(Reason reason, String detail, PlanReplanner.Status status, PlanResponse proposal,
                         String progress) {
        String note = clean(detail);
        String content = content(reason, note, status, proposal, progress);
        if (llm.isAvailable()) {
            try {
                Set<String> allowed = numberGuard.allowedNumbers(content);
                Advice advice = ask(content, reason, note);
                Set<String> violations = violations(advice, allowed);
                if (advice != null && !violations.isEmpty()) {
                    log.warn("재편성 설명에 자료에 없는 숫자 {} - 재요청", violations);
                    advice = ask(content + "\n\n[수정 요구] 방금 답변에는 자료에 없는 숫자가 있었습니다: "
                            + String.join(", ", violations) + ". 위 자료에 있는 숫자만 쓰세요.", reason, note);
                    violations = violations(advice, allowed);
                }
                if (advice != null && violations.isEmpty()) return advice;
                log.warn("재편성 설명을 쓸 수 없어 기본 문장으로 답합니다 {}", violations);
            } catch (LlmUnavailableException | JsonProcessingException e) {
                log.warn("재편성 설명 호출 실패, 기본 문장으로 답합니다: {}", e.getMessage());
            }
        }
        return fallback(reason, note, status, proposal);
    }

    private Advice ask(String content, Reason reason, String detail) throws JsonProcessingException {
        JsonNode node = objectMapper.readTree(llm.chat(systemPrompt, content, SCHEMA, MAX_TOKENS));
        String analysis = node.path("analysis").asText("").strip();
        String plan = node.path("plan").asText("").strip();
        List<String> tips = new ArrayList<>();
        for (JsonNode tip : node.path("tips"))
            if (!tip.asText("").isBlank() && tips.size() < MAX_TIPS) tips.add(tip.asText().strip());
        if (analysis.isEmpty() || plan.isEmpty() || tips.isEmpty()) return null;
        return new Advice(reason.name(), reason.label(), detail, analysis, plan, List.copyOf(tips), true, llm.getModel());
    }

    private Set<String> violations(Advice advice, Set<String> allowed) {
        if (advice == null) return Set.of();
        return numberGuard.findViolations(advice.analysis() + "\n" + advice.plan() + "\n"
                + String.join("\n", advice.tips()), allowed);
    }

    // ------------------------------------------------------------------
    // LLM 에 보내는 글과 기본 문장 (Spring 없이 테스트 가능)
    // ------------------------------------------------------------------

    static String content(Reason reason, String detail, PlanReplanner.Status status, PlanResponse proposal,
                          String progress) {
        StringBuilder sb = new StringBuilder("[지연 사유]\n고른 사유: ").append(reason.label()).append("\n");
        if (detail != null && !detail.isBlank()) sb.append("직접 쓴 말: ").append(detail).append("\n");
        sb.append("\n[밀린 정도]\n").append(behind(status)).append("\n");
        sb.append("\n[다시 짠 일정] (Java 계산)\n").append(describe(proposal));
        sb.append("\n[내 학습 현황]\n").append(progress == null || progress.isBlank() ? "자료 없음\n" : progress);
        return sb.toString();
    }

    static String behind(PlanReplanner.Status s) {
        return "전체 계획 " + StudyProgressBrief.minutes(s.totalMinutes()) + " / 어제까지 배정 "
                + StudyProgressBrief.minutes(s.dueMinutes()) + " / 어제까지 진행 "
                + StudyProgressBrief.minutes(s.doneMinutes()) + " / 밀린 시간 "
                + StudyProgressBrief.minutes(s.behindMinutes()) + " (전체 계획의 " + s.behindPercent() + "%)";
    }

    /** 다시 짠 일정 요약: 남은 양, 공부일, 기간, 하루 평균·최대, 못 넣은 시간, 과목별 남은 시간 */
    static String describe(PlanResponse p) {
        StringBuilder sb = new StringBuilder();
        List<DaySchedule> days = p.days();
        int scheduled = days.stream().mapToInt(DaySchedule::allocatedMinutes).sum();
        sb.append("남은 공부량 ").append(StudyProgressBrief.minutes(p.totalRemainingMinutes())).append("\n");
        if (!days.isEmpty()) {
            int longest = days.stream().mapToInt(DaySchedule::allocatedMinutes).max().orElse(0);
            sb.append("공부일 ").append(days.size()).append("일 (").append(days.get(0).date()).append(" ~ ")
                    .append(days.get(days.size() - 1).date()).append(")\n")
                    .append("하루 평균 ").append(StudyProgressBrief.minutes((scheduled + days.size() - 1) / days.size()))
                    .append(", 가장 긴 날 ").append(StudyProgressBrief.minutes(longest)).append("\n");
        }
        sb.append("기간 안에 넣지 못한 시간 ").append(StudyProgressBrief.minutes(p.totalShortfallMinutes())).append("\n");
        for (GoalSummary g : p.goals()) {
            List<String> subjects = new ArrayList<>();
            for (SubjectSummary s : g.subjects())
                subjects.add(s.name() + " " + StudyProgressBrief.minutes(s.remainingMinutes()));
            sb.append("- ").append(g.certificationName()).append(" 남은 과목: ").append(String.join(", ", subjects)).append("\n");
        }
        return sb.toString();
    }

    /** LLM 없이 쓰는 기본 문장: 사유별 고정 방법 + Java 가 계산한 숫자 */
    static Advice fallback(Reason reason, String detail, PlanReplanner.Status status, PlanResponse proposal) {
        String analysis = "'" + reason.label() + "'라고 알려 주셨어요. 어제까지 배정된 "
                + StudyProgressBrief.minutes(status.dueMinutes()) + " 중 "
                + StudyProgressBrief.minutes(status.behindMinutes()) + "이 밀려 있습니다.";
        List<DaySchedule> days = proposal.days();
        String plan = "남은 " + StudyProgressBrief.minutes(proposal.totalRemainingMinutes()) + "을 "
                + (days.isEmpty() ? "남은 기간" : days.size() + "일(" + days.get(0).date() + " ~ "
                + days.get(days.size() - 1).date() + ")") + "에 다시 나눴습니다."
                + (proposal.totalShortfallMinutes() > 0 ? " 다만 " + StudyProgressBrief.minutes(
                proposal.totalShortfallMinutes()) + "은 기간 안에 넣지 못했어요. 하루 시간을 늘리거나 시험일을 미뤄 새 계획을 만들어 주세요." : "");
        List<String> tips = switch (reason) {
            case BUSY -> List.of("자주 빠지는 요일은 쉬는 날로 두고 여유 있는 요일에 몰아 보세요. 채팅에서 \"주말은 빼줘\"처럼 말하면 계획을 바꿀 수 있어요.",
                    "시간이 짧은 날은 한 과목만 정해 끝내 보세요.");
            case HARD -> List.of("기록이 적은 과목을 하루 공부의 맨 앞에 두세요.",
                    "개념을 한 번 훑은 뒤 문제로 확인하고, 길게 한 번보다 나눠서 여러 번 보세요.");
            case CONDITION -> List.of("처음 며칠은 배정된 양만 채우고 밀린 양을 몰아서 하지 마세요.",
                    "쉬는 요일을 하나 정해 두면 오래 이어 가기 쉽습니다.");
            case OTHER -> List.of("다시 짠 일정으로 오늘 배정된 양부터 시작해 보세요.",
                    "공부한 시간은 타이머로 기록해 두면 다음에 밀린 정도를 정확히 볼 수 있어요.");
        };
        return new Advice(reason.name(), reason.label(), detail, analysis, plan, tips, false, "RULE");
    }

    static String clean(String detail) {
        if (detail == null) return null;
        String flat = detail.replaceAll("\\s+", " ").strip();
        if (flat.isEmpty()) return null;
        return flat.length() <= MAX_DETAIL ? flat : flat.substring(0, MAX_DETAIL);
    }

    private static final Map<String, Object> SCHEMA = Map.of(
            "type", "object",
            "properties", Map.of(
                    "analysis", Map.of("type", "string"),
                    "plan", Map.of("type", "string"),
                    "tips", Map.of("type", "array", "items", Map.of("type", "string"))),
            "required", List.of("analysis", "plan", "tips"),
            "additionalProperties", false);
}
