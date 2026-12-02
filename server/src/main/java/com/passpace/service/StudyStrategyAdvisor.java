package com.passpace.service;

import com.fasterxml.jackson.core.JsonProcessingException;
import com.fasterxml.jackson.databind.JsonNode;
import com.fasterxml.jackson.databind.ObjectMapper;
import com.passpace.client.ClaudeClient;
import com.passpace.constant.StudyMethod;
import com.passpace.error.exception.LlmUnavailableException;
import com.passpace.repository.StrategyEvidenceQuery;
import com.passpace.repository.StrategyEvidenceQuery.SubjectMentions;
import org.slf4j.Logger;
import org.slf4j.LoggerFactory;
import org.springframework.beans.factory.annotation.Value;
import org.springframework.core.io.ClassPathResource;
import org.springframework.stereotype.Service;

import java.io.IOException;
import java.nio.charset.StandardCharsets;
import java.util.ArrayList;
import java.util.Comparator;
import java.util.HashSet;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;
import java.util.Set;
import java.util.regex.Matcher;
import java.util.regex.Pattern;

/**
 * [동건 · 12-02] AI 맞춤 학습전략 (기획안 3.6장, 미구현 #1).
 *
 * 합격 후기에서 모은 근거(학습 방식 분포, 과목이 어렵다·쉽다는 언급 수)와 사용자의 계획(과목별 이해도·배정 시간)을
 * LLM 에 주고, 과목 공부 순서와 방법을 JSON 으로 받는다. 시간 계산은 하지 않는다 (계획표는 Java 플래너가 계산).
 *
 * Java 검증
 *   - 과목 순서에 그 시험의 과목이 정확히 한 번씩 있는가 (아니면 그 시험은 기본 전략으로 대신)
 *   - 문장 속 숫자가 근거에 있는가 (NumberGuard, 1회 재요청 후에도 있으면 전체를 기본 전략으로 대신)
 *   - 근거 표본이 {@code passpace.stats.min-sample} 미만이면 "참고" 표시 (reference = true)
 * 기본 전략(규칙): 어렵다는 언급이 많은 과목·낯선 과목 먼저 + 그 자격증에서 가장 많은 학습 방식
 */
@Service
public class StudyStrategyAdvisor {

    /** 계획 카드의 과목. level: 1 낯섦 / 2 보통 / 3 익숙함, minutes: 계획에 넣은 시간(없으면 null) */
    public record SubjectInput(String name, Integer level, Integer minutes) {
    }

    /** key: 플래너 목표 키 "db-{자격증ID}-{WRITTEN|PRACTICAL}" */
    public record GoalInput(String key, String certificationName, List<SubjectInput> subjects) {
    }

    public record Tip(String subject, String tip) {
    }

    /** 학습 방식 한 줄: label "이론 위주", percent 는 내림 */
    public record MethodShare(String code, String label, int count, int percent) {
    }

    /**
     * @param sampleSize 학습 방식 근거 표본 수 (유효 합격 후기)
     * @param reference  표본이 최소 표본보다 적어 "참고"로만 봐야 하면 true
     * @param llmUsed    LLM 이 쓴 전략이면 true, 규칙 기반 기본 전략이면 false
     */
    public record GoalStrategy(String key, String certificationName, List<String> order, String orderReason,
                               String method, List<Tip> tips, List<MethodShare> methods, int sampleSize,
                               String sampleLabel, boolean reference, boolean llmUsed) {
    }

    public record Strategy(List<GoalStrategy> goals, boolean llmUsed, String modelName, String notice) {
    }

    /** 한 시험의 근거 (Java 가 DB 에서 모은 값) */
    record Evidence(GoalInput goal, List<MethodShare> methods, int sampleSize, String sampleLabel, boolean reference,
                    Map<String, SubjectMentions> mentions) {
    }

    private static final Logger log = LoggerFactory.getLogger(StudyStrategyAdvisor.class);
    private static final Pattern DB_KEY = Pattern.compile("db-(\\d+)-(WRITTEN|PRACTICAL)");
    private static final int MAX_GOALS = 6, MAX_SUBJECTS = 12;
    private static final long MAX_TOKENS = 2500;
    static final String NOTICE = "합격 후기에서 모은 근거로 만든 제안입니다. 합격을 보장하지 않으며, 계획표의 시간은 Java 가 따로 계산합니다.";

    private final ClaudeClient llm;
    private final ObjectMapper objectMapper;
    private final StrategyEvidenceQuery evidenceQuery;
    private final int minSample;
    private final String systemPrompt;
    private final NumberGuard numberGuard = new NumberGuard();

    public StudyStrategyAdvisor(ClaudeClient llm, ObjectMapper objectMapper, StrategyEvidenceQuery evidenceQuery,
                                @Value("${passpace.stats.min-sample:10}") int minSample) throws IOException {
        this.llm = llm;
        this.objectMapper = objectMapper;
        this.evidenceQuery = evidenceQuery;
        this.minSample = minSample;
        this.systemPrompt = new ClassPathResource("prompts/study_strategy_system.txt")
                .getContentAsString(StandardCharsets.UTF_8);
    }

    /** @param majorType MAJOR / NON_MAJOR / null(구분 없음) */
    public Strategy advise(List<GoalInput> requested, String majorType) {
        List<GoalInput> goals = sanitize(requested);
        if (goals.isEmpty()) throw new IllegalArgumentException("전략을 만들 시험과 과목을 보내 주세요.");
        List<Evidence> evidences = new ArrayList<>();
        for (GoalInput goal : goals) evidences.add(evidence(goal, majorType));

        if (llm.isAvailable()) {
            String content = content(evidences);
            try {
                Set<String> allowed = numberGuard.allowedNumbers(content);
                List<GoalStrategy> result = ask(content, evidences);
                // the model occasionally returns an empty structure: ask once more before giving up
                if (result.stream().noneMatch(GoalStrategy::llmUsed)) result = ask(content, evidences);
                Set<String> violations = violations(result, allowed);
                if (!violations.isEmpty()) {
                    log.warn("학습전략에 근거에 없는 숫자 {} - 재요청", violations);
                    result = ask(content + "\n\n[수정 요구] 방금 답변에는 자료에 없는 숫자가 있었습니다: "
                            + String.join(", ", violations) + ". 위 자료에 있는 숫자만 쓰세요.", evidences);
                    violations = violations(result, allowed);
                }
                if (violations.isEmpty() && result.stream().anyMatch(GoalStrategy::llmUsed))
                    return new Strategy(result, true, llm.getModel(), NOTICE);
                log.warn("학습전략을 쓸 수 없어 기본 전략으로 답합니다 {}", violations);
            } catch (LlmUnavailableException | JsonProcessingException e) {
                log.warn("학습전략 호출 실패, 기본 전략으로 답합니다: {}", e.getMessage());
            }
        }
        return new Strategy(evidences.stream().map(StudyStrategyAdvisor::fallback).toList(), false, "RULE", NOTICE);
    }

    private Evidence evidence(GoalInput goal, String majorType) {
        Matcher m = DB_KEY.matcher(goal.key());
        if (!m.matches()) return evidence(goal, Map.of(), null, Map.of(), minSample);
        long certId = Long.parseLong(m.group(1));
        String examType = m.group(2);
        try {
            // 전공 집단의 표본이 충분하면 그 집단, 아니면 전공 구분 없는 전체
            Map<String, Integer> counts = Map.of();
            String group = null;
            if (majorType != null) {
                counts = evidenceQuery.methodCounts(certId, examType, majorType);
                group = "MAJOR".equals(majorType) ? "전공자" : "NON_MAJOR".equals(majorType) ? "비전공자" : null;
            }
            if (group == null || total(counts) < minSample) {
                counts = evidenceQuery.methodCounts(certId, examType, null);
                group = null;
            }
            return evidence(goal, counts, group, evidenceQuery.subjectMentions(certId, examType), minSample);
        } catch (org.springframework.dao.DataAccessException e) {
            log.warn("학습전략 근거 조회 실패 ({}): {}", goal.key(), e.getMessage());
            return evidence(goal, Map.of(), null, Map.of(), minSample);
        }
    }

    // ------------------------------------------------------------------
    // 아래는 Spring·DB 없이 테스트할 수 있다
    // ------------------------------------------------------------------

    static Evidence evidence(GoalInput goal, Map<String, Integer> methodCounts, String majorGroup,
                             Map<String, SubjectMentions> mentions, int minSample) {
        int total = total(methodCounts);
        List<MethodShare> methods = new ArrayList<>();
        if (total > 0) for (Map.Entry<String, Integer> e : methodCounts.entrySet()) {
            StudyMethod method = StudyMethod.fromCode(e.getKey());
            if (method == null || e.getValue() <= 0) continue;
            methods.add(new MethodShare(method.name(), method.getLabel(), e.getValue(),
                    (int) Math.floor(e.getValue() * 100.0 / total)));
        }
        methods.sort(Comparator.comparingInt(MethodShare::count).reversed());
        // 계획 카드의 과목에 대한 언급만 쓴다 (예전 과목 이름의 언급은 버린다)
        Map<String, SubjectMentions> mine = new LinkedHashMap<>();
        for (SubjectInput s : goal.subjects())
            if (mentions.get(s.name()) != null) mine.put(s.name(), mentions.get(s.name()));
        String label = total == 0 ? "자료 없음"
                : goal.certificationName() + (majorGroup == null ? "" : " " + majorGroup) + " 유효 합격 후기 " + total + "건";
        return new Evidence(goal, List.copyOf(methods), total, label, total < minSample, mine);
    }

    private static int total(Map<String, Integer> counts) {
        int sum = 0;
        for (Map.Entry<String, Integer> e : counts.entrySet())
            if (StudyMethod.fromCode(e.getKey()) != null) sum += Math.max(0, e.getValue());
        return sum;
    }

    static String content(List<Evidence> evidences) {
        StringBuilder sb = new StringBuilder("아래 시험 " + evidences.size()
                + "개의 학습전략을 만들어 주세요. goals 에 시험마다 하나씩 빠짐없이 채웁니다.\n\n");
        for (Evidence e : evidences) {
            sb.append("[시험 key=").append(e.goal().key()).append("] ").append(e.goal().certificationName()).append("\n");
            sb.append("과목 (계획 카드 순서):\n");
            for (SubjectInput s : e.goal().subjects()) {
                sb.append("- ").append(s.name()).append(": 이해도 ").append(levelLabel(s.level()));
                if (s.minutes() != null && s.minutes() > 0)
                    sb.append(", 계획에 넣은 시간 ").append(StudyProgressBrief.minutes(s.minutes()));
                SubjectMentions m = e.mentions().get(s.name());
                sb.append(m == null ? ", 후기 언급 없음" : ", 후기 언급: 어렵다 " + m.difficult() + "건 · 쉽다 "
                        + m.easy() + "건 · 건너뛰었다 " + m.skipped() + "건").append("\n");
            }
            sb.append("학습 방식 분포: ");
            if (e.methods().isEmpty()) sb.append("자료 없음\n");
            else {
                List<String> parts = new ArrayList<>();
                for (MethodShare m : e.methods()) parts.add(m.label() + " " + m.percent() + "% (" + m.count() + "건)");
                sb.append(String.join(", ", parts)).append(" — 근거: ").append(e.sampleLabel())
                        .append(e.reference() ? " → 참고(표본 부족)" : "").append("\n");
            }
            sb.append("\n");
        }
        return sb.toString();
    }

    private List<GoalStrategy> ask(String content, List<Evidence> evidences) throws JsonProcessingException {
        String raw = llm.chat(systemPrompt, content, SCHEMA, MAX_TOKENS);
        List<GoalStrategy> parsed = parse(objectMapper.readTree(raw), evidences);
        if (parsed.stream().noneMatch(GoalStrategy::llmUsed))
            log.warn("strategy answer unusable: {}", raw.length() <= 600 ? raw : raw.substring(0, 600));
        return parsed;
    }

    /** LLM 의 JSON 을 시험별로 읽는다. 과목 순서가 맞지 않는 시험은 기본 전략으로 대신한다. */
    static List<GoalStrategy> parse(JsonNode root, List<Evidence> evidences) {
        Map<String, JsonNode> byKey = new LinkedHashMap<>();
        for (JsonNode goal : root.path("goals")) byKey.putIfAbsent(goal.path("key").asText(""), goal);
        List<GoalStrategy> result = new ArrayList<>();
        for (Evidence e : evidences) {
            JsonNode node = byKey.get(e.goal().key());
            GoalStrategy parsed = node == null ? null : parseGoal(node, e);
            result.add(parsed == null ? fallback(e) : parsed);
        }
        return result;
    }

    private static GoalStrategy parseGoal(JsonNode node, Evidence e) {
        List<String> names = e.goal().subjects().stream().map(SubjectInput::name).toList();
        List<String> order = new ArrayList<>();
        for (JsonNode s : node.path("order")) order.add(s.asText("").strip());
        // 과목이 정확히 한 번씩
        if (order.size() != names.size() || !new HashSet<>(order).equals(new HashSet<>(names))) return null;
        String reason = node.path("orderReason").asText("").strip();
        String method = node.path("method").asText("").strip();
        if (reason.isEmpty() || method.isEmpty()) return null;
        Map<String, String> tips = new LinkedHashMap<>();
        for (JsonNode t : node.path("tips")) {
            String subject = t.path("subject").asText("").strip(), tip = t.path("tip").asText("").strip();
            if (names.contains(subject) && !tip.isEmpty()) tips.putIfAbsent(subject, tip);
        }
        List<Tip> ordered = new ArrayList<>();
        for (String name : order) if (tips.containsKey(name)) ordered.add(new Tip(name, tips.get(name)));
        return new GoalStrategy(e.goal().key(), e.goal().certificationName(), List.copyOf(order), reason, method,
                List.copyOf(ordered), e.methods(), e.sampleSize(), e.sampleLabel(), e.reference(), true);
    }

    private Set<String> violations(List<GoalStrategy> strategies, Set<String> allowed) {
        StringBuilder text = new StringBuilder();
        for (GoalStrategy g : strategies) {
            if (!g.llmUsed()) continue;
            text.append(g.orderReason()).append("\n").append(g.method()).append("\n");
            for (Tip t : g.tips()) text.append(t.tip()).append("\n");
        }
        return numberGuard.findViolations(text.toString(), allowed);
    }

    /** 규칙 기반 기본 전략: 어렵다는 언급이 많은 과목 → 낯선 과목 → 배정 시간이 긴 과목 순 */
    static GoalStrategy fallback(Evidence e) {
        List<SubjectInput> sorted = new ArrayList<>(e.goal().subjects());
        sorted.sort(Comparator
                .comparingInt((SubjectInput s) -> -difficult(e, s))
                .thenComparingInt(s -> s.level() == null ? 2 : s.level())
                .thenComparingInt(s -> -(s.minutes() == null ? 0 : s.minutes())));
        List<String> order = sorted.stream().map(SubjectInput::name).toList();
        boolean hasMentions = e.goal().subjects().stream().anyMatch(s -> difficult(e, s) > 0);
        String reason = order.size() == 1 ? "과목이 하나라 이 과목에 집중하면 됩니다."
                : hasMentions ? "합격 후기에서 어렵다는 언급이 많은 과목과 낯선 과목을 먼저 두었습니다."
                : "후기 근거가 부족해 낯선 과목과 배정 시간이 긴 과목을 먼저 두었습니다.";
        String method;
        if (e.methods().isEmpty()) method = "학습 방식 근거가 아직 없어요. 개념을 한 번 본 뒤 기출 문제로 확인하는 방법을 권합니다.";
        else {
            MethodShare top = e.methods().get(0);
            method = e.sampleLabel() + "에서 가장 많은 방식은 " + top.label() + "(" + top.percent() + "%)입니다."
                    + (e.reference() ? " 표본이 적어 참고만 하세요." : "");
        }
        List<Tip> tips = new ArrayList<>();
        for (SubjectInput s : sorted) {
            int level = s.level() == null ? 2 : s.level();
            tips.add(new Tip(s.name(), moreDifficult(e, s) ? "후기에서 어렵다는 말이 많은 과목이에요. 먼저 시작하고 여러 번 나눠 보세요."
                    : level == 1 ? "처음 보는 과목이라면 개념부터 천천히 본 뒤 문제를 풀어 보세요."
                    : level == 3 ? "이미 아는 내용은 문제로 빠르게 확인하고 틀린 부분만 다시 보세요."
                    : "개념을 한 번 정리한 뒤 기출 문제로 확인하세요."));
        }
        return new GoalStrategy(e.goal().key(), e.goal().certificationName(), order, reason, method, List.copyOf(tips),
                e.methods(), e.sampleSize(), e.sampleLabel(), e.reference(), false);
    }

    /** more reviews call this subject difficult than easy */
    private static boolean moreDifficult(Evidence e, SubjectInput s) {
        SubjectMentions m = e.mentions().get(s.name());
        return m != null && m.difficult() > 0 && m.difficult() > m.easy();
    }

    private static int difficult(Evidence e, SubjectInput s) {
        SubjectMentions m = e.mentions().get(s.name());
        return m == null ? 0 : m.difficult();
    }

    private static String levelLabel(Integer level) {
        return level == null ? "보통" : level == 1 ? "낯섦" : level == 3 ? "익숙함" : "보통";
    }

    /** 범위를 벗어난 입력은 버린다 (이름 길이, 과목 수, 이해도 1~3, 중복 과목) */
    static List<GoalInput> sanitize(List<GoalInput> goals) {
        List<GoalInput> result = new ArrayList<>();
        if (goals == null) return result;
        Set<String> keys = new HashSet<>();
        for (GoalInput g : goals) {
            if (g == null || g.key() == null || g.key().isBlank() || g.key().length() > 100 || !keys.add(g.key())
                    || g.certificationName() == null || g.certificationName().isBlank()
                    || g.certificationName().length() > 150 || g.subjects() == null) continue;
            List<SubjectInput> subjects = new ArrayList<>();
            Set<String> names = new HashSet<>();
            for (SubjectInput s : g.subjects()) {
                if (s == null || s.name() == null || s.name().isBlank() || s.name().length() > 150
                        || !names.add(s.name().strip()) || subjects.size() >= MAX_SUBJECTS) continue;
                Integer level = s.level() != null && s.level() >= 1 && s.level() <= 3 ? s.level() : null;
                Integer minutes = s.minutes() != null && s.minutes() > 0 && s.minutes() <= 2000 * 60 ? s.minutes() : null;
                subjects.add(new SubjectInput(s.name().strip(), level, minutes));
            }
            if (!subjects.isEmpty() && result.size() < MAX_GOALS)
                result.add(new GoalInput(g.key().strip(), g.certificationName().replaceAll("\\s+", " ").strip(),
                        List.copyOf(subjects)));
        }
        return result;
    }

    private static final Map<String, Object> SCHEMA = Map.of(
            "type", "object",
            "properties", Map.of("goals", Map.of("type", "array", "items", Map.of(
                    "type", "object",
                    "properties", Map.of(
                            "key", Map.of("type", "string"),
                            "order", Map.of("type", "array", "items", Map.of("type", "string")),
                            "orderReason", Map.of("type", "string"),
                            "method", Map.of("type", "string"),
                            "tips", Map.of("type", "array", "items", Map.of(
                                    "type", "object",
                                    "properties", Map.of("subject", Map.of("type", "string"),
                                            "tip", Map.of("type", "string")),
                                    "required", List.of("subject", "tip"),
                                    "additionalProperties", false))),
                    "required", List.of("key", "order", "orderReason", "method", "tips"),
                    "additionalProperties", false))),
            "required", List.of("goals"),
            "additionalProperties", false);
}
