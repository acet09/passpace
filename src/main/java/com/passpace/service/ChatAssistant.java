package com.passpace.service;

import com.fasterxml.jackson.core.JsonProcessingException;
import com.fasterxml.jackson.databind.JsonNode;
import com.fasterxml.jackson.databind.ObjectMapper;
import com.passpace.client.ClaudeClient;
import com.passpace.dto.chat.ChatDtos.ChatTurn;
import com.passpace.dto.chat.ChatDtos.PlanCard;
import com.passpace.dto.chat.ChatDtos.PlanCardExam;
import com.passpace.dto.chat.ChatDtos.PlanCardGoalResult;
import com.passpace.dto.chat.ChatDtos.PlanCardResult;
import com.passpace.dto.chat.ChatDtos.PlanCardSubject;
import com.passpace.dto.chat.ChatDtos.PlanLevel;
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
 *  - [12-02] 내 학습 현황(지금 쓰는 계획·학습기록, StudyProgressBrief)과 계획 카드의 계산 결과·과목 이해도도 함께 보여 준다
 *    → 진행 상황·밀린 계획 상담, 계산 결과 해설, 말로 이해도 바꾸기
 *  - 계획 숫자는 여기서 계산하지 않는다. 바꿀 값은 Java 가 범위를 확인한 것만 앱으로 보내고, 계산은 기존 플래너가 한다
 *  - 범위 밖 질문·지원하지 않는 자격증은 LLM 이 쓴 문장을 쓰지 않고 ChatServiceImpl 의 정해진 문구로 답한다
 *  - 답변에 자료에 없는 숫자가 있으면 1회 다시 요청하고, 그래도 있으면 버린다 (NumberGuard)
 *  - [12-06] 규칙 글이 새어 나오거나 코드·외국어·너무 긴 글이면 버린다 (ChatGuard.answerProblem)
 *  - 꺼져 있거나(passpace.chat.assistant-enabled=false) 키가 없거나 호출·검증에 실패하면 빈 값
 *    → ChatServiceImpl 은 예전 흐름(정규식 + 정해진 문구) 그대로 답한다
 */
@Component
public class ChatAssistant {

    /** LLM 이 고르는 요청 종류 */
    public enum Intent { ANSWER, OPEN_PLAN_CARD, TEXT_PLAN, ADJUST_PLAN, UNSUPPORTED_CERT, OUT_OF_SCOPE }

    /**
     * @param change ADJUST_PLAN 일 때만 값이 있다
     * @param goals  OPEN_PLAN_CARD 일 때 질문에서 읽은 시험 이름 ({@link #GOAL_NAMES} 중에서, 못 읽었으면 빈 목록)
     * @param goalMinutes 시험 이름 → 하루 시간(분). 질문에서 자격증마다 시간을 따로 말했을 때만 (goals 의 모든 시험, 아니면 빈 값)
     */
    public record Result(Intent intent, String answer, PlanChange change, List<String> goals,
                         Map<String, Integer> goalMinutes) {
        public Result(Intent intent, String answer, PlanChange change) {
            this(intent, answer, change, List.of(), Map.of());
        }
    }

    private record Goal(String name, StudyHoursEvidence.CertificateEstimate estimate) {
    }

    /** 지원 시험 (플래너 카탈로그 MultiGoalPlannerController.SPECS 와 같은 이름이어야 한다 — 테스트로 확인) */
    private static final List<Goal> GOALS = List.of(
            new Goal("정보처리기사 필기 (2027~)", StudyHoursEvidence.informationProcessingWritten2027()),
            new Goal("정보처리기사 실기", StudyHoursEvidence.informationProcessingPractical()),
            new Goal("SQLD", StudyHoursEvidence.sqld()),
            new Goal("ADsP", StudyHoursEvidence.adsp()),
            new Goal("컴퓨터활용능력 1급 필기", StudyHoursEvidence.computerLiteracy1Written()),
            new Goal("컴퓨터활용능력 1급 실기", StudyHoursEvidence.computerLiteracy1Practical()),
            new Goal("컴퓨터활용능력 2급 필기", StudyHoursEvidence.computerLiteracy2Written()),
            new Goal("컴퓨터활용능력 2급 실기", StudyHoursEvidence.computerLiteracy2Practical()),
            new Goal("빅데이터분석기사 필기", StudyHoursEvidence.bigDataWritten()),
            new Goal("빅데이터분석기사 실기", StudyHoursEvidence.bigDataPractical()),
            // [12-05] IT 자격증 11종
            new Goal("정보보안기사 필기", StudyHoursEvidence.infoSecurityWritten()),
            new Goal("정보보안기사 실기", StudyHoursEvidence.infoSecurityPractical()),
            new Goal("정보처리산업기사 필기", StudyHoursEvidence.infoProcessingIndustrialWritten()),
            new Goal("정보처리산업기사 실기", StudyHoursEvidence.infoProcessingIndustrialPractical()),
            new Goal("사무자동화산업기사 필기", StudyHoursEvidence.officeAutomationWritten()),
            new Goal("사무자동화산업기사 실기", StudyHoursEvidence.officeAutomationPractical()),
            new Goal("웹디자인개발기능사 필기", StudyHoursEvidence.webDesignWritten()),
            new Goal("웹디자인개발기능사 실기", StudyHoursEvidence.webDesignPractical()),
            new Goal("컴퓨터그래픽기능사 필기", StudyHoursEvidence.computerGraphicsWritten()),
            new Goal("컴퓨터그래픽기능사 실기", StudyHoursEvidence.computerGraphicsPractical()),
            new Goal("네트워크관리사 2급 필기", StudyHoursEvidence.networkAdmin2Written()),
            new Goal("네트워크관리사 2급 실기", StudyHoursEvidence.networkAdmin2Practical()),
            new Goal("리눅스마스터 2급", StudyHoursEvidence.linuxMaster2()),
            // [12-07] 1차·2차를 따로 준비하는 경우
            new Goal("리눅스마스터 2급 1차", StudyHoursEvidence.linuxMaster2First()),
            new Goal("리눅스마스터 2급 2차", StudyHoursEvidence.linuxMaster2Second()),
            new Goal("리눅스마스터 1급 1차", StudyHoursEvidence.linuxMaster1First()),
            new Goal("리눅스마스터 1급 2차", StudyHoursEvidence.linuxMaster1Second()),
            new Goal("SQLP", StudyHoursEvidence.sqlp()),
            new Goal("ADP 필기", StudyHoursEvidence.adpWritten()),
            new Goal("ADP 실기", StudyHoursEvidence.adpPractical()),
            new Goal("DAsP", StudyHoursEvidence.dasp()),
            new Goal("AWS SAA", StudyHoursEvidence.awsSaa()));

    /** 상담 도우미가 고를 수 있는 시험 이름 */
    static final List<String> GOAL_NAMES = GOALS.stream().map(Goal::name).toList();

    /** 계획 카드에서 고를 수 있는 가장 먼 끝낼 날짜 (앱의 날짜 선택 범위와 같다) */
    static final int MAX_PLAN_DAYS = 540;
    static final int MIN_DAILY = 30, MAX_DAILY = 960;
    /** 이 호출의 답변 최대 길이: 짧은 상담 답만 받는다 (긴 글·코드 생성에 쓰이지 않게) */
    private static final long MAX_TOKENS = 2500;
    private static final int TURN_CHARS = 600;
    private static final int MAX_CARD_EXAMS = 6;
    private static final int MAX_CARD_SUBJECTS = 12;
    /** 계획 한 건의 시간(분) 상한: 540일 × 하루 960분 */
    private static final int MAX_PLAN_MINUTES = MAX_PLAN_DAYS * 960;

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
     * @param progress     내 학습 현황 글 ({@link StudyProgressBrief}, 읽지 못했으면 null)
     * @return 쓸 수 있는 결과가 없으면 빈 값 → 호출한 쪽은 예전 흐름으로 답한다
     */
    public Optional<Result> reply(String message, List<ChatTurn> history, PlanCard card,
                                  String passCriteria, String progress, LocalDate today) {
        return reply(message, history, card, passCriteria, progress, null, today);
    }

    /** @param certInfo 자격증 정보 글 ({@link ChatCertFacts}, 읽지 못했으면 null) */
    public Optional<Result> reply(String message, List<ChatTurn> history, PlanCard card,
                                  String passCriteria, String progress, String certInfo, LocalDate today) {
        if (!enabled()) return Optional.empty();
        String content = userContent(message, history, card, passCriteria, progress, certInfo, today);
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
            // [12-06] 규칙 글 유출·코드·한국어가 아닌 답·너무 긴 글은 쓰지 않는다 (ChatGuard)
            String problem = result.map(r -> ChatGuard.answerProblem(r.answer())).orElse(null);
            if (problem != null) {
                log.warn("상담 답변을 쓰지 않습니다 ({}) - 예전 흐름으로 답합니다", problem);
                return Optional.empty();
            }
            return result;
        } catch (LlmUnavailableException | JsonProcessingException e) {
            log.warn("상담 도우미 호출 실패, 예전 흐름으로 답합니다: {}", e.getMessage());
            return Optional.empty();
        } catch (RuntimeException e) {
            // [12-06] 예상하지 못한 응답 모양 등: 사용자에게 오류 화면 대신 예전 흐름의 정해진 안내가 가게 한다
            log.warn("상담 도우미 응답 처리 실패, 예전 흐름으로 답합니다", e);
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
        return userContent(message, history, card, passCriteria, null, today);
    }

    static String userContent(String message, List<ChatTurn> history, PlanCard card,
                              String passCriteria, String progress, LocalDate today) {
        return userContent(message, history, card, passCriteria, progress, null, today);
    }

    static String userContent(String message, List<ChatTurn> history, PlanCard card,
                              String passCriteria, String progress, String certInfo, LocalDate today) {
        StringBuilder sb = new StringBuilder("[자료]\n")
                .append("오늘: ").append(today).append(" (")
                .append(today.getDayOfWeek().getDisplayName(TextStyle.SHORT, Locale.KOREAN)).append(")\n")
                .append(facts(today, passCriteria, certInfo));
        sb.append("\n[내 학습 현황]\n").append(progress == null || progress.isBlank() ? "자료 없음\n" : progress);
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
        return facts(today, passCriteria, null);
    }

    static String facts(LocalDate today, String passCriteria, String certInfo) {
        List<Goal> goals = GOALS;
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
            // 과목이 여럿이면 합계도 적어 둔다 (LLM 이 더해서 새 숫자를 만들지 않게)
            if (goal.estimate().subjects().size() > 1)
                sb.append(" / 과목 합계 ").append(AnswerComposer.num(Math.round(goal.estimate().subjects().stream()
                        .mapToDouble(StudyHoursEvidence.SubjectEstimate::hours).sum() * 10) / 10.0)).append("시간");
            sb.append("\n");
        }
        // [12-02] 자격증 정보(DB)가 있으면 그 글을 쓴다: 응시료·문항 수·합격 기준·합격률·다음 일정
        if (certInfo != null && !certInfo.isBlank())
            return sb.append("\n[자격증 정보] (지원 자격증 정보 메뉴와 같은 DB 값)\n").append(certInfo).toString();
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
                    .append(" / 끝낼 날짜 ").append(exam.endDate() == null ? "미정" : exam.endDate())
                    .append(exam.dailyMinutes() == null ? "" : " / 이 시험의 하루 시간 " + exam.dailyMinutes() + "분").append("\n")
                    .append(describeSubjects(exam));
        if (card.weekdayMinutes() != null && !card.weekdayMinutes().isEmpty()) {
            sb.append("시간 방식: 요일별 시간 (적히지 않은 요일은 쉬는 날)\n");
            card.weekdayMinutes().forEach((day, minutes) ->
                    sb.append("  ").append(dayName(day)).append("(").append(day).append("): ").append(minutes).append("분\n"));
        } else if (Boolean.TRUE.equals(card.split())) {
            sb.append("시간 방식: 자격증별 시간\n");
        } else {
            sb.append("시간 방식: 하루 공부시간 ")
                    .append(card.dailyMinutes() == null ? "미정" : card.dailyMinutes() + "분").append("\n");
        }
        if (card.weekdays() != null && !card.weekdays().isEmpty())
            sb.append("공부 요일: ").append(card.weekdays()).append(" (1=월 … 7=일)\n");
        sb.append(Boolean.TRUE.equals(card.calculated()) ? "상태: 한 번 계산한 카드\n" : "상태: 아직 계산하지 않은 카드\n");
        if (card.result() != null) sb.append(describe(card.result(), card));
        return sb.toString();
    }

    private static String describeSubjects(PlanCardExam exam) {
        if (exam.subjects() == null || exam.subjects().isEmpty()) return "";
        List<String> items = new ArrayList<>();
        for (PlanCardSubject s : exam.subjects())
            items.add(s.name() + "=" + (s.level() == null ? "아직 안 고름" : s.level() + "(" + LEVEL_NAMES[s.level() - 1] + ")"));
        return "  과목 이해도: " + String.join(", ", items) + "\n";
    }

    /** 계산 결과 요약. Java(플래너)가 계산한 값을 앱이 옮겨 적은 것이다. */
    private static String describe(PlanCardResult r, PlanCard card) {
        StringBuilder sb = new StringBuilder("계산 결과 (지금 카드 값으로 계산한 것. 카드 값을 바꾸면 다시 계산됨):\n");
        if (r.requiredMinutes() != null)
            sb.append("  필요한 공부시간 합계 ").append(StudyProgressBrief.minutes(r.requiredMinutes())).append("\n");
        if (r.studyDays() != null) sb.append("  공부가 배정된 날 ").append(r.studyDays()).append("일\n");
        int shortfall = r.shortfallMinutes() == null ? 0 : r.shortfallMinutes();
        sb.append("  ").append(Boolean.FALSE.equals(r.feasible()) || shortfall > 0
                ? "기간 안에 다 배정하지 못함: 배정하지 못한 시간 " + StudyProgressBrief.minutes(shortfall)
                : "기간 안에 모두 배정됨 (부족한 시간 없음)").append("\n");
        if (r.minimumDailyMinutes() != null && r.additionalDailyMinutes() != null && r.additionalDailyMinutes() > 0)
            sb.append("  부족하지 않으려면 하루 합계 최소 ").append(StudyProgressBrief.minutes(r.minimumDailyMinutes()))
                    .append(" 필요 (지금보다 하루 ").append(StudyProgressBrief.minutes(r.additionalDailyMinutes())).append(" 더)\n");
        if (r.goals() != null)
            for (PlanCardGoalResult g : r.goals()) {
                PlanCardExam exam = card.exams().stream().filter(e -> e.key().equals(g.key())).findFirst().orElse(null);
                if (exam == null) continue;
                sb.append("  - ").append(exam.name()).append(": 필요 ")
                        .append(StudyProgressBrief.minutes(g.requiredMinutes() == null ? 0 : g.requiredMinutes()))
                        .append(" / 배정하지 못한 시간 ")
                        .append(StudyProgressBrief.minutes(g.shortfallMinutes() == null ? 0 : g.shortfallMinutes())).append("\n");
            }
        return sb.toString();
    }

    private static final String[] LEVEL_NAMES = {"낯섦", "보통", "익숙함"};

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
        if (change.examMinutes() != null) {
            change.examMinutes().values().forEach(minutes -> sb.append(minutesText(minutes)).append(' '));
            sb.append(minutesText(change.examMinutes().values().stream().mapToInt(Integer::intValue).sum())).append(' ');
        }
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
            List<PlanCardSubject> subjects = new ArrayList<>();
            if (exam.subjects() != null)
                for (PlanCardSubject s : exam.subjects()) {
                    if (s == null || s.name() == null || s.name().isBlank() || subjects.size() == MAX_CARD_SUBJECTS) continue;
                    subjects.add(new PlanCardSubject(oneLine(s.name(), 60),
                            s.level() != null && s.level() >= 1 && s.level() <= 3 ? s.level() : null));
                }
            exams.add(new PlanCardExam(oneLine(exam.key(), 60), oneLine(exam.name(), 60),
                    start == null ? null : start.toString(), end == null ? null : end.toString(), subjects,
                    Boolean.TRUE.equals(card.split()) && validMinutes(exam.dailyMinutes()) ? exam.dailyMinutes() : null));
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
                perDay, Boolean.TRUE.equals(card.split()), Boolean.TRUE.equals(card.calculated()),
                Boolean.TRUE.equals(card.calculated()) ? sanitize(card.result()) : null);
    }

    /** 계산 결과는 0 이상, 계획 한 건이 가질 수 있는 시간 이하의 값만 남긴다. */
    private static PlanCardResult sanitize(PlanCardResult r) {
        if (r == null) return null;
        List<PlanCardGoalResult> goals = new ArrayList<>();
        if (r.goals() != null)
            for (PlanCardGoalResult g : r.goals())
                if (g != null && g.key() != null && goals.size() < MAX_CARD_EXAMS)
                    goals.add(new PlanCardGoalResult(oneLine(g.key(), 60), amount(g.requiredMinutes(), MAX_PLAN_MINUTES),
                            amount(g.shortfallMinutes(), MAX_PLAN_MINUTES)));
        return new PlanCardResult(amount(r.requiredMinutes(), MAX_PLAN_MINUTES), amount(r.shortfallMinutes(), MAX_PLAN_MINUTES),
                r.feasible(), amount(r.minimumDailyMinutes(), 1440), amount(r.additionalDailyMinutes(), 1440),
                amount(r.studyDays(), MAX_PLAN_DAYS + 1), goals);
    }

    private static Integer amount(Integer value, int max) {
        return value != null && value >= 0 && value <= max ? value : null;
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
            case OPEN_PLAN_CARD -> {
                // 질문에서 읽은 시험: 지원 목록에 있는 이름만, 중복 없이
                List<String> goals = new ArrayList<>();
                for (JsonNode goal : node.path("planGoals"))
                    if (GOAL_NAMES.contains(goal.asText("")) && !goals.contains(goal.asText())) goals.add(goal.asText());
                // 자격증별 시간: 읽은 시험 모두에 30~960분이 있고 합이 960분 이하일 때만 쓴다 (일부만 있으면 버린다)
                Map<String, Integer> minutes = new TreeMap<>();
                for (JsonNode item : node.path("planGoalMinutes")) {
                    String goal = item.path("goal").asText("");
                    if (goals.contains(goal) && validMinutes(item.path("minutes").asInt(0)))
                        minutes.putIfAbsent(goal, item.path("minutes").asInt());
                }
                boolean complete = goals.size() >= 2 && minutes.size() == goals.size()
                        && minutes.values().stream().mapToInt(Integer::intValue).sum() <= MAX_DAILY;
                yield Optional.of(new Result(intent, "", null, List.copyOf(goals), complete ? Map.copyOf(minutes) : Map.of()));
            }
            case TEXT_PLAN, UNSUPPORTED_CERT, OUT_OF_SCOPE -> Optional.of(new Result(intent, "", null));
            case ANSWER -> {
                if (answer.isEmpty()) yield Optional.empty();
                // [12-02] 자격증을 추천한 답이면 추천한 시험 이름(지원 목록 안, 최대 3개)을 함께 돌려준다
                //         → 앱이 "이 자격증 계획 만들기" 버튼을 보여 준다
                List<String> suggested = new ArrayList<>();
                for (JsonNode goal : node.path("planGoals"))
                    if (GOAL_NAMES.contains(goal.asText("")) && !suggested.contains(goal.asText())
                            && suggested.size() < 3) suggested.add(goal.asText());
                yield Optional.of(new Result(intent, answer, null, List.copyOf(suggested), Map.of()));
            }
            case ADJUST_PLAN -> {
                // 반영할 값이 하나도 없는데 "바꿨어요"라고 답하는 일을 막는다
                PlanChange change = card == null ? null : validChange(node, card, today);
                yield change == null || change.isEmpty() || answer.isEmpty() ? Optional.empty()
                        : Optional.of(new Result(intent, answer, change));
            }
        };
    }

    /**
     * 범위를 벗어난 값은 버린다 (하루 30~960분, 요일 1~7, 끝낼 날짜는 오늘 뒤 540일 이내, 시작일 < 끝낼 날짜,
     * 이해도는 카드에 있는 시험·과목의 1~3).
     */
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

        List<PlanLevel> levels = new ArrayList<>();
        for (JsonNode item : node.path("levels")) {
            String key = item.path("examKey").asText(""), subject = item.path("subject").asText("").strip();
            int level = item.path("level").asInt(0);
            PlanCardExam exam = card.exams().stream().filter(e -> e.key().equals(key)).findFirst().orElse(null);
            if (exam == null || exam.subjects() == null || level < 1 || level > 3) continue;
            // 카드에 있는 과목 이름 그대로여야 한다. 지금 값과 같으면 바꿀 것이 없다.
            PlanCardSubject current = exam.subjects().stream().filter(s -> s.name().equals(subject)).findFirst().orElse(null);
            if (current == null || Integer.valueOf(level).equals(current.level())) continue;
            if (levels.stream().anyMatch(l -> l.key().equals(key) && l.subject().equals(subject))) continue;
            levels.add(new PlanLevel(key, subject, level));
        }

        // 자격증별 시간: 말한 시험만 바꾸고 나머지는 카드의 지금 값을 쓴다. 모든 시험의 시간이 정해지고
        // 합이 960분 이하일 때만 반영한다. 요일별 시간과는 함께 쓸 수 없다 (요일별 시간이 우선).
        Map<String, Integer> examMinutes = new TreeMap<>();
        for (JsonNode item : node.path("examMinutes")) {
            String key = item.path("examKey").asText("");
            if (card.exams().stream().anyMatch(e -> e.key().equals(key)) && validMinutes(item.path("minutes").asInt(0)))
                examMinutes.putIfAbsent(key, item.path("minutes").asInt());
        }
        if (!examMinutes.isEmpty() && perDay.isEmpty() && card.exams().size() >= 2 && card.weekdayMinutes() == null) {
            boolean changed = false;
            for (PlanCardExam exam : card.exams()) {
                Integer given = examMinutes.get(exam.key());
                if (given == null && exam.dailyMinutes() != null) examMinutes.put(exam.key(), exam.dailyMinutes());
                else if (given != null && !given.equals(exam.dailyMinutes())) changed = true;
            }
            if (!changed || examMinutes.size() != card.exams().size()
                    || examMinutes.values().stream().mapToInt(Integer::intValue).sum() > MAX_DAILY) examMinutes.clear();
            else daily = null;   // 하루 총 시간은 자격증별 시간의 합으로 정해진다
        } else {
            examMinutes.clear();
        }
        return new PlanChange(daily, weekdays, perDay.isEmpty() ? null : perDay, periods.isEmpty() ? null : periods,
                levels.isEmpty() ? null : levels, examMinutes.isEmpty() ? null : examMinutes);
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
                    "planGoals", Map.of("type", "array", "items", Map.of("type", "string", "enum", GOAL_NAMES)),
                    "planGoalMinutes", Map.of("type", "array", "items", Map.of(
                            "type", "object",
                            "properties", Map.of("goal", Map.of("type", "string", "enum", GOAL_NAMES),
                                    "minutes", Map.of("type", "integer")),
                            "required", List.of("goal", "minutes"),
                            "additionalProperties", false)),
                    "examMinutes", Map.of("type", "array", "items", Map.of(
                            "type", "object",
                            "properties", Map.of("examKey", Map.of("type", "string"), "minutes", Map.of("type", "integer")),
                            "required", List.of("examKey", "minutes"),
                            "additionalProperties", false)),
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
                            "additionalProperties", false)),
                    "levels", Map.of("type", "array", "items", Map.of(
                            "type", "object",
                            "properties", Map.of("examKey", Map.of("type", "string"),
                                    "subject", Map.of("type", "string"), "level", Map.of("type", "integer")),
                            "required", List.of("examKey", "subject", "level"),
                            "additionalProperties", false))),
            "required", List.of("intent", "answer", "planGoals", "planGoalMinutes", "dailyMinutes", "weekdays",
                    "weekdayMinutes", "periods", "levels", "examMinutes"),
            "additionalProperties", false);
}
