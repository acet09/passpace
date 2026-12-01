package com.passpace.service;

import com.fasterxml.jackson.core.JsonProcessingException;
import com.fasterxml.jackson.databind.JsonNode;
import com.fasterxml.jackson.databind.ObjectMapper;
import com.passpace.client.ClaudeClient;
import com.passpace.dto.chat.ChatDtos.ChatTurn;
import com.passpace.dto.chat.ChatDtos.PlanCard;
import com.passpace.dto.chat.ChatDtos.PlanCardExam;
import com.passpace.dto.chat.ChatDtos.PlanChange;
import com.passpace.dto.chat.ChatDtos.PlanPeriod;
import com.passpace.error.exception.LlmUnavailableException;
import org.slf4j.Logger;
import org.slf4j.LoggerFactory;
import org.springframework.beans.factory.annotation.Value;
import org.springframework.core.io.ClassPathResource;
import org.springframework.stereotype.Component;

import java.io.IOException;
import java.nio.charset.StandardCharsets;
import java.time.LocalDate;
import java.time.format.DateTimeParseException;
import java.time.format.TextStyle;
import java.util.ArrayList;
import java.util.List;
import java.util.Locale;
import java.util.Map;
import java.util.Optional;
import java.util.Set;
import java.util.TreeMap;
import java.util.TreeSet;

/**
 * [동건] 상담 도우미: 정해진 문구로만 답하던 자리와 계획 카드 조정 요청을 LLM 이 읽는다.
 *
 *  - LLM 은 "무슨 요청인가(intent)"와 답변 문장, 계획 카드에서 바꿀 값만 낸다 (JSON 스키마 강제, 1회 호출)
 *  - 계획 숫자는 여기서 계산하지 않는다. 바꿀 값은 Java 가 범위를 확인한 것만 앱으로 보내고, 계산은 기존 플래너가 한다
 *  - 범위 밖 질문·지원하지 않는 자격증은 LLM 이 쓴 문장을 쓰지 않고 ChatServiceImpl 의 정해진 문구로 답한다
 *  - 답변에 자료에 없는 숫자가 있으면 1회 다시 요청하고, 그래도 있으면 버린다 (NumberGuard)
 *  - 꺼져 있거나(passpace.chat.assistant-enabled=false) 키가 없거나 호출·검증에 실패하면 빈 값
 *    → ChatServiceImpl 은 예전 흐름(정규식 + 정해진 문구) 그대로 답한다
 */
@Component
public class ChatAssistant {

    /** LLM 이 고르는 요청 종류 */
    public enum Intent { ANSWER, OPEN_PLAN_CARD, TEXT_PLAN, ADJUST_PLAN, UNSUPPORTED_CERT, OUT_OF_SCOPE }

    /** @param change ADJUST_PLAN 일 때만 값이 있다 */
    public record Result(Intent intent, String answer, PlanChange change) {
    }

    /** 계획 카드에서 고를 수 있는 가장 먼 끝낼 날짜 (앱의 날짜 선택 범위와 같다) */
    static final int MAX_PLAN_DAYS = 540;
    static final int MIN_DAILY = 30, MAX_DAILY = 960;
    /** 이 호출의 답변 최대 길이: 짧은 상담 답만 받는다 (긴 글·코드 생성에 쓰이지 않게) */
    private static final long MAX_TOKENS = 2500;
    private static final int TURN_CHARS = 600;
    private static final int MAX_CARD_EXAMS = 6;

    private static final Logger log = LoggerFactory.getLogger(ChatAssistant.class);

    private final ClaudeClient llm;
    private final ObjectMapper objectMapper;
    private final boolean enabled;
    private final String systemPrompt;
    private final NumberGuard numberGuard = new NumberGuard();

    public ChatAssistant(ClaudeClient llm, ObjectMapper objectMapper,
                         @Value("${passpace.chat.assistant-enabled:true}") boolean enabled) throws IOException {
        this.llm = llm;
        this.objectMapper = objectMapper;
        this.enabled = enabled;
        this.systemPrompt = new ClassPathResource("prompts/chat_assistant_system.txt")
                .getContentAsString(StandardCharsets.UTF_8);
    }

    public boolean enabled() {
        return enabled && llm.isAvailable();
    }

    /**
     * @param history      같은 대화방의 앞 대화 (오래된 것부터, 이번 질문은 빼고)
     * @param card         {@link #sanitize} 를 거친 계획 카드 (없으면 null)
     * @param passCriteria 정보처리기사 합격 기준 문장 (DB, 없으면 null)
     * @return 쓸 수 있는 결과가 없으면 빈 값 → 호출한 쪽은 예전 흐름으로 답한다
     */
    public Optional<Result> reply(String message, List<ChatTurn> history, PlanCard card,
                                  String passCriteria, LocalDate today) {
        if (!enabled()) return Optional.empty();
        String content = userContent(message, history, card, passCriteria, today);
        Set<String> allowed = numberGuard.allowedNumbers(content);
        try {
            Optional<Result> result = ask(content, card, today);
            Set<String> violations = violations(result, allowed);
            if (!violations.isEmpty()) {
                log.warn("상담 답변에 자료에 없는 숫자 {} - 재요청", violations);
                result = ask(content + "\n\n[수정 요구] 방금 답변에는 자료에 없는 숫자가 있었습니다: "
                        + String.join(", ", violations)
                        + ". 위 자료·대화·질문에 있는 숫자만 쓰고, 없는 숫자는 말로 풀어 쓰세요.", card, today);
                violations = violations(result, allowed);
            }
            if (!violations.isEmpty()) {
                log.warn("상담 답변에 자료에 없는 숫자 {} - 예전 흐름으로 답합니다", violations);
                return Optional.empty();
            }
            return result;
        } catch (LlmUnavailableException | JsonProcessingException e) {
            log.warn("상담 도우미 호출 실패, 예전 흐름으로 답합니다: {}", e.getMessage());
            return Optional.empty();
        }
    }

    private Optional<Result> ask(String content, PlanCard card, LocalDate today) throws JsonProcessingException {
        String raw = llm.chat(systemPrompt, content, SCHEMA, MAX_TOKENS);
        return parse(objectMapper.readTree(raw), card, today);
    }

    /** 답변 문장의 숫자 중 자료에도, 반영할 변경 값에도 없는 것 */
    private Set<String> violations(Optional<Result> result, Set<String> allowed) {
        if (result.isEmpty() || result.get().answer().isBlank()) return Set.of();
        Set<String> ok = new TreeSet<>(allowed);
        ok.addAll(NumberGuard.numbersIn(describe(result.get().change())));
        return numberGuard.findViolations(result.get().answer(), ok);
    }

    // ------------------------------------------------------------------
    // LLM 에 보내는 글 (Spring 없이 테스트 가능)
    // ------------------------------------------------------------------

    static String userContent(String message, List<ChatTurn> history, PlanCard card,
                              String passCriteria, LocalDate today) {
        StringBuilder sb = new StringBuilder("[자료]\n")
                .append("오늘: ").append(today).append(" (")
                .append(today.getDayOfWeek().getDisplayName(TextStyle.SHORT, Locale.KOREAN)).append(")\n")
                .append(facts(today, passCriteria));
        sb.append("\n[이전 대화]\n");
        if (history == null || history.isEmpty()) sb.append("없음\n");
        else for (ChatTurn turn : history) {
            if (turn == null || turn.content() == null || turn.content().isBlank()) continue;
            sb.append("user".equals(turn.role()) ? "사용자: " : "상담: ")
                    .append(oneLine(turn.content(), TURN_CHARS)).append("\n");
        }
        sb.append("\n[계획 카드]\n").append(card == null ? "없음\n" : describe(card));
        sb.append("\n[이번 질문]\n").append(message);
        return sb.toString();
    }

    /** 지원 자격증의 과목·잠정 기준시간·임시 목표일. 플래너 카탈로그와 같은 근거를 쓴다. */
    static String facts(LocalDate today, String passCriteria) {
        record Goal(String name, StudyHoursEvidence.CertificateEstimate estimate) {
        }
        List<Goal> goals = List.of(
                new Goal("정보처리기사 필기 (2027~)", StudyHoursEvidence.informationProcessingWritten2027()),
                new Goal("정보처리기사 실기", StudyHoursEvidence.informationProcessingPractical()),
                new Goal("SQLD", StudyHoursEvidence.sqld()),
                new Goal("ADsP", StudyHoursEvidence.adsp()),
                new Goal("컴퓨터활용능력 1급 필기", StudyHoursEvidence.computerLiteracy1Written()),
                new Goal("컴퓨터활용능력 1급 실기", StudyHoursEvidence.computerLiteracy1Practical()));
        StringBuilder sb = new StringBuilder("지원 시험과 과목 (괄호 안은 잠정 기준시간, 합격 보장 시간이 아님):\n");
        for (Goal goal : goals) {
            sb.append("- ").append(goal.name()).append(": ");
            List<String> subjects = new ArrayList<>();
            for (StudyHoursEvidence.SubjectEstimate s : goal.estimate().subjects())
                subjects.add(s.name() + "(" + AnswerComposer.num(Math.round(s.hours() * 10) / 10.0) + "시간)");
            sb.append(String.join(", ", subjects));
            ProvisionalExamSchedule.Suggestion suggestion = ProvisionalExamSchedule.forGoal(goal.name(), today);
            if (suggestion == null) suggestion = ProvisionalExamSchedule.anytimeExam(goal.name());
            if (suggestion != null && suggestion.targetDate() != null)
                sb.append(" / 임시 목표일 ").append(suggestion.targetDate()).append(" (공식 시험일 아님)");
            else if (suggestion != null) sb.append(" / ").append(suggestion.notice());
            sb.append("\n");
        }
        sb.append("정보처리기사 합격 기준: ")
                .append(passCriteria == null || passCriteria.isBlank() ? "자료 없음 (공식 공고 확인)" : passCriteria)
                .append("\n다른 시험의 합격 기준·문항 수·시험 시간: 자료 없음 (공식 공고 확인)\n");
        return sb.toString();
    }

    static String describe(PlanCard card) {
        StringBuilder sb = new StringBuilder();
        for (PlanCardExam exam : card.exams())
            sb.append("- key=").append(exam.key()).append(" / ").append(exam.name())
                    .append(" / 공부 시작일 ").append(exam.startDate() == null ? "미정" : exam.startDate())
                    .append(" / 끝낼 날짜 ").append(exam.endDate() == null ? "미정" : exam.endDate()).append("\n");
        if (card.weekdayMinutes() != null && !card.weekdayMinutes().isEmpty()) {
            sb.append("시간 방식: 요일별 시간 (적히지 않은 요일은 쉬는 날)\n");
            card.weekdayMinutes().forEach((day, minutes) ->
                    sb.append("  ").append(dayName(day)).append("(").append(day).append("): ").append(minutes).append("분\n"));
        } else if (Boolean.TRUE.equals(card.split())) {
            sb.append("시간 방식: 자격증별 시간 (채팅에서 바꿀 수 없음)\n");
        } else {
            sb.append("시간 방식: 하루 공부시간 ")
                    .append(card.dailyMinutes() == null ? "미정" : card.dailyMinutes() + "분").append("\n");
        }
        if (card.weekdays() != null && !card.weekdays().isEmpty())
            sb.append("공부 요일: ").append(card.weekdays()).append(" (1=월 … 7=일)\n");
        sb.append(Boolean.TRUE.equals(card.calculated()) ? "상태: 한 번 계산한 카드\n" : "상태: 아직 계산하지 않은 카드\n");
        return sb.toString();
    }

    /** 반영할 변경을 글로 적는다 → 답변이 이 숫자("180분", "3시간", 날짜)를 말하는 것은 허용한다 */
    static String describe(PlanChange change) {
        if (change == null) return "";
        StringBuilder sb = new StringBuilder();
        if (change.dailyMinutes() != null) sb.append(minutesText(change.dailyMinutes())).append(' ');
        if (change.weekdays() != null) sb.append(change.weekdays()).append(' ').append(change.weekdays().size()).append(' ');
        if (change.weekdayMinutes() != null)
            change.weekdayMinutes().forEach((day, minutes) -> sb.append(day).append(' ').append(minutesText(minutes)).append(' '));
        if (change.periods() != null)
            for (PlanPeriod p : change.periods()) sb.append(p.startDate()).append(' ').append(p.endDate()).append(' ');
        return sb.toString();
    }

    /** 180 → "180분 3시간 0분", 150 → "150분 2.5시간 2시간 30분" */
    private static String minutesText(int minutes) {
        return minutes + "분 " + AnswerComposer.num(minutes / 60.0) + "시간 " + (minutes / 60) + "시간 " + (minutes % 60) + "분";
    }

    private static String dayName(String day) {
        return switch (day) {
            case "1" -> "월";
            case "2" -> "화";
            case "3" -> "수";
            case "4" -> "목";
            case "5" -> "금";
            case "6" -> "토";
            case "7" -> "일";
            default -> "?";
        };
    }

    private static String oneLine(String text, int max) {
        String flat = text.replaceAll("\\s+", " ").trim();
        return flat.length() <= max ? flat : flat.substring(0, max) + "…";
    }

    // ------------------------------------------------------------------
    // 앱이 보낸 계획 카드 다듬기 / LLM 결과 검증 (Spring 없이 테스트 가능)
    // ------------------------------------------------------------------

    /** 앱이 보낸 카드에서 쓸 수 있는 값만 남긴다. 시험이 하나도 없으면 null (카드 없음으로 본다). */
    public static PlanCard sanitize(PlanCard card) {
        if (card == null || card.exams() == null) return null;
        List<PlanCardExam> exams = new ArrayList<>();
        for (PlanCardExam exam : card.exams()) {
            if (exam == null || exam.key() == null || exam.key().isBlank() || exam.name() == null) continue;
            if (exams.size() == MAX_CARD_EXAMS) break;
            LocalDate start = date(exam.startDate()), end = date(exam.endDate());
            exams.add(new PlanCardExam(oneLine(exam.key(), 60), oneLine(exam.name(), 60),
                    start == null ? null : start.toString(), end == null ? null : end.toString()));
        }
        if (exams.isEmpty()) return null;
        Map<String, Integer> perDay = null;
        if (card.weekdayMinutes() != null) {
            perDay = new TreeMap<>();
            for (Map.Entry<String, Integer> e : card.weekdayMinutes().entrySet())
                if (e.getKey() != null && e.getKey().matches("[1-7]") && validMinutes(e.getValue()))
                    perDay.put(e.getKey(), e.getValue());
            if (perDay.isEmpty()) perDay = null;
        }
        List<Integer> weekdays = card.weekdays() == null ? List.of()
                : card.weekdays().stream().filter(d -> d != null && d >= 1 && d <= 7).distinct().sorted().toList();
        return new PlanCard(exams, validMinutes(card.dailyMinutes()) ? card.dailyMinutes() : null, weekdays,
                perDay, Boolean.TRUE.equals(card.split()), Boolean.TRUE.equals(card.calculated()));
    }

    /** LLM 의 JSON 을 읽는다. 쓸 수 없으면 빈 값. */
    static Optional<Result> parse(JsonNode node, PlanCard card, LocalDate today) {
        Intent intent;
        try {
            intent = Intent.valueOf(node.path("intent").asText(""));
        } catch (IllegalArgumentException e) {
            return Optional.empty();
        }
        String answer = node.path("answer").asText("").strip();
        return switch (intent) {
            case OPEN_PLAN_CARD, TEXT_PLAN, UNSUPPORTED_CERT, OUT_OF_SCOPE ->
                    Optional.of(new Result(intent, "", null));
            case ANSWER -> answer.isEmpty() ? Optional.empty() : Optional.of(new Result(intent, answer, null));
            case ADJUST_PLAN -> {
                // 반영할 값이 하나도 없는데 "바꿨어요"라고 답하는 일을 막는다
                PlanChange change = card == null ? null : validChange(node, card, today);
                yield change == null || change.isEmpty() || answer.isEmpty() ? Optional.empty()
                        : Optional.of(new Result(intent, answer, change));
            }
        };
    }

    /** 범위를 벗어난 값은 버린다 (하루 30~960분, 요일 1~7, 끝낼 날짜는 오늘 뒤 540일 이내, 시작일 < 끝낼 날짜). */
    static PlanChange validChange(JsonNode node, PlanCard card, LocalDate today) {
        Integer daily = null;
        int minutes = node.path("dailyMinutes").asInt(0);
        // 자격증별 시간을 쓰는 카드는 하루 총 시간으로 덮어쓰지 않는다
        if (validMinutes(minutes) && !Boolean.TRUE.equals(card.split())) daily = minutes;

        Set<Integer> days = new TreeSet<>();
        for (JsonNode day : node.path("weekdays"))
            if (day.isInt() && day.asInt() >= 1 && day.asInt() <= 7) days.add(day.asInt());
        List<Integer> weekdays = days.isEmpty() ? null : List.copyOf(days);

        Map<String, Integer> perDay = new TreeMap<>();
        for (JsonNode item : node.path("weekdayMinutes")) {
            int day = item.path("day").asInt(0), value = item.path("minutes").asInt(0);
            if (day >= 1 && day <= 7 && validMinutes(value)) perDay.put(String.valueOf(day), value);
        }
        if (!perDay.isEmpty()) {
            // 요일별 시간이 요일과 하루 시간을 함께 정한다
            daily = null;
            weekdays = null;
        }

        List<PlanPeriod> periods = new ArrayList<>();
        for (JsonNode item : node.path("periods")) {
            String key = item.path("examKey").asText("");
            PlanCardExam exam = card.exams().stream().filter(e -> e.key().equals(key)).findFirst().orElse(null);
            LocalDate start = date(item.path("startDate").asText("")), end = date(item.path("endDate").asText(""));
            if (exam == null || (start == null && end == null)) continue;
            if (periods.stream().anyMatch(p -> p.key().equals(key))) continue;
            LocalDate newStart = start != null ? start : date(exam.startDate());
            LocalDate newEnd = end != null ? end : date(exam.endDate());
            if (start != null && start.isBefore(today)) continue;
            if (end != null && (!end.isAfter(today) || end.isAfter(today.plusDays(MAX_PLAN_DAYS)))) continue;
            if (newStart != null && newEnd != null && !newStart.isBefore(newEnd)) continue;
            periods.add(new PlanPeriod(key, start == null ? null : start.toString(), end == null ? null : end.toString()));
        }
        return new PlanChange(daily, weekdays, perDay.isEmpty() ? null : perDay, periods.isEmpty() ? null : periods);
    }

    private static boolean validMinutes(Integer minutes) {
        return minutes != null && minutes >= MIN_DAILY && minutes <= MAX_DAILY;
    }

    private static LocalDate date(String text) {
        if (text == null || text.isBlank()) return null;
        try {
            return LocalDate.parse(text.trim());
        } catch (DateTimeParseException e) {
            return null;
        }
    }

    /** Claude 구조화 출력 스키마: 모든 값을 필수로 두고 "변경 없음"은 0·빈 배열·빈 문자열로 받는다 */
    private static final Map<String, Object> SCHEMA = Map.of(
            "type", "object",
            "properties", Map.of(
                    "intent", Map.of("type", "string", "enum", List.of("ANSWER", "OPEN_PLAN_CARD", "TEXT_PLAN",
                            "ADJUST_PLAN", "UNSUPPORTED_CERT", "OUT_OF_SCOPE")),
                    "answer", Map.of("type", "string"),
                    "dailyMinutes", Map.of("type", "integer"),
                    "weekdays", Map.of("type", "array", "items", Map.of("type", "integer")),
                    "weekdayMinutes", Map.of("type", "array", "items", Map.of(
                            "type", "object",
                            "properties", Map.of("day", Map.of("type", "integer"), "minutes", Map.of("type", "integer")),
                            "required", List.of("day", "minutes"),
                            "additionalProperties", false)),
                    "periods", Map.of("type", "array", "items", Map.of(
                            "type", "object",
                            "properties", Map.of("examKey", Map.of("type", "string"),
                                    "startDate", Map.of("type", "string"), "endDate", Map.of("type", "string")),
                            "required", List.of("examKey", "startDate", "endDate"),
                            "additionalProperties", false))),
            "required", List.of("intent", "answer", "dailyMinutes", "weekdays", "weekdayMinutes", "periods"),
            "additionalProperties", false);
}
