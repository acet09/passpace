package com.passpace.service;

import com.passpace.dto.chat.ChatDtos.ChatRequest;
import com.passpace.dto.chat.ChatDtos.ChatResponse;
import com.passpace.dto.chat.ChatDtos.ChatTurn;
import com.passpace.dto.chat.ChatDtos.PlanCard;
import com.passpace.dto.chat.ChatDtos.ComposedAnswer;
import com.passpace.dto.chat.ChatDtos.ExtractedCondition;
import com.passpace.dto.chat.ChatDtos.PlanNumbers;
import com.passpace.dto.chat.ChatDtos.StatsSummary;
import com.passpace.repository.ChatPlanStore;
import com.passpace.repository.ChatRepository;
import com.passpace.service.AnswerComposer.AnswerContext;
import com.passpace.jwt.JwtPrincipal;
import com.passpace.constant.ExamType;
import com.passpace.constant.MajorType;
import com.passpace.constant.StudyMethod;
import com.passpace.domain.StudyReference;
import com.passpace.domain.UserStudyProfile;
import com.passpace.repository.StudyReferenceQuery;
import com.passpace.repository.UserStudyProfileQuery;
import org.springframework.beans.factory.annotation.Value;
import org.springframework.stereotype.Service;

import java.time.LocalDate;
import java.time.temporal.ChronoUnit;
import java.util.HashMap;
import java.util.List;
import java.util.Map;
import java.util.Objects;
import java.util.Optional;

/**
 * [동건] 챗봇 전체 흐름 (기획안 5.3 연동 구조). 로그인 사용자만 들어온다 (컨트롤러에서 확인).
 *   ⓪ 대화방 준비 + 앞 질문 불러오기 → 이번 질문 저장
 *   ⓪-1 [상담 도우미] 분명한 계획 요청이 아니거나 계획 카드가 열려 있으면 LLM 이 요청 종류를 읽는다
 *        (일반 학습 질문에 답하기 / 계획 카드 열기 / 카드의 시간·요일·기간·이해도 조정 / 범위 밖은 정해진 문구)
 *        내 학습 현황(지금 쓰는 계획·학습기록)을 함께 보여 줘 진행 상황·밀린 계획도 상담한다
 *        꺼져 있거나 실패하면 아래 흐름 그대로 (ChatAssistant 참고)
 *   ① 조건 추출 (이번 질문 정규식 → 앞 질문 → 단서가 있으면 LLM)
 *      학습 계획 질문이 아니면 계산하지 않고 안내만 한다 (과목을 물으면 DB 과목 목록)
 *   ② 빠진 값 채우기 (마이페이지 목표 → 가장 가까운 시험일) / 그래도 없으면 되묻기
 *   ③ Java 계산 (남은 일수, 총 가용시간, 단계, 과목별 시간)
 *   ④ 유사 집단 통계 (SQL 조회 + Java 계산, 표본 부족 시 조건 확대)
 *   ⑤ LLM 답변 생성 + 숫자 검증 (실패하면 Java 기본 안내)
 *   ⑥ 답변을 CHAT_MESSAGES 에 저장
 */
@Service
public class ChatServiceImpl implements ChatService {

    private static final int MAX_MESSAGE = 500;
    /** 조건을 이어 쓸 앞 질문 수 */
    private static final int HISTORY_LIMIT = 5;

    /** 상담 도우미에 보여 줄 앞 대화 수 (질문과 답변을 합쳐서) */
    private static final int TURN_LIMIT = 10;

    private final ChatAssistant assistant;
    private final ConditionExtractor conditionExtractor;
    private final StatsAnalyzer statsAnalyzer;
    private final AnswerComposer answerComposer;
    private final ChatRepository chatRepository;
    private final ChatPlanStore planStore;                // 내 학습 현황 (지금 쓰는 계획·학습기록 읽기)
    private final ChatCertFacts certFacts;                // 자격증 정보 글 (응시료·합격 기준·합격률·일정)
    private final UserStudyProfileQuery profileQuery;     // 공통 계약 (구현: 한결)
    private final StudyReferenceQuery referenceQuery;     // 공통 계약 (구현: 용성) - 과목 비율
    private final PlanCalculator planCalculator = new PlanCalculator();
    private final RegexConditionParser intentParser = new RegexConditionParser();
    private final String examCode;

    public ChatServiceImpl(ConditionExtractor conditionExtractor, StatsAnalyzer statsAnalyzer,
                           AnswerComposer answerComposer, ChatRepository chatRepository,
                           UserStudyProfileQuery profileQuery, StudyReferenceQuery referenceQuery,
                           ChatAssistant assistant, ChatPlanStore planStore, ChatCertFacts certFacts,
                           @Value("${passpace.certification-code}") String examCode) {
        this.certFacts = certFacts;
        this.assistant = assistant;
        this.conditionExtractor = conditionExtractor;
        this.statsAnalyzer = statsAnalyzer;
        this.answerComposer = answerComposer;
        this.chatRepository = chatRepository;
        this.planStore = planStore;
        this.profileQuery = profileQuery;
        this.referenceQuery = referenceQuery;
        this.examCode = examCode;
    }

    @Override
    public ChatResponse answer(ChatRequest request, JwtPrincipal loginUser) {
        if (request == null || request.message() == null || request.message().isBlank())
            throw new IllegalArgumentException("질문을 입력해 주세요.");
        String message = request.message().trim();
        if (message.length() > MAX_MESSAGE)
            throw new IllegalArgumentException("질문은 500자 이내로 입력해 주세요.");
        if (loginUser == null || loginUser.getUserId() == null)
            throw new IllegalArgumentException("로그인 사용자 정보가 없습니다.");
        long certId = chatRepository.findCertificationId(examCode)
                .orElseThrow(() -> new IllegalStateException("자격증 기준 데이터가 없습니다. 03_seed.sql 실행 여부를 확인하세요."));
        Long conId = request.conId();
        List<String> history;
        List<ChatTurn> turns = List.of();
        if (conId != null && chatRepository.isOwner(conId, loginUser.getUserId())) {
            history = chatRepository.findRecentUserMessages(conId, HISTORY_LIMIT);
            if (assistant.enabled()) turns = chatRepository.findRecentTurns(conId, TURN_LIMIT);
        } else {
            conId = chatRepository.createConversation(loginUser.getUserId(),
                    message.length() <= 60 ? message : message.substring(0, 60));
            history = List.of();
        }
        chatRepository.insertMessage(conId, "user", message);

        LocalDate today = LocalDate.now();
        ExtractedCondition current = intentParser.parse(message, today);
        boolean isPlan = intentParser.isPlanQuestion(message, current);
        boolean followUp = false;
        if (!isPlan && !history.isEmpty() && !message.contains("과목") &&
                (current.examType() != null || current.majorType() != null) &&
                (message.contains("요") || message.contains("그럼") || message.contains("이면"))) {
            isPlan = true; // "실기는요?" 와 같은 이어지는 계획 질문
            followUp = true;
        }
        // 종목을 제시하며 학습계획을 요청하면 Java 통합 플래너에서 계산하도록
        // 빠른 사전 이해도 선택을 연다. 이 경로는 LLM 조건 추출을 호출하지 않는다.
        boolean certMention = mentionsSqlD(message) || message.contains("정처기")
                || message.contains("정보처리기사") || mentionsAdsp(message) || mentionsComputer1(message)
                || mentionsComputer2(message) || mentionsSafety(message) || mentionsBigData(message)
                || mentionsAccounting(message);
        boolean planMention = message.contains("계획") || message.contains("공부")
                || message.contains("준비") || message.contains("따고") || message.contains("따려")
                || message.contains("시간 분배") || message.contains("시간배분");

        // [상담 도우미] 아래의 단어 규칙만으로는 엉뚱하게 갈리던 질문과, 계획 카드 조정 요청을 LLM 이 읽는다.
        //  - 분명한 요청은 지금처럼 LLM 없이 바로 처리한다:
        //    "SQLD 계획 짜줘"(카드 열기), "3월 20일 시험, 하루 2시간"(Java 계산)
        //  - 계획 카드가 열려 있으면(앱이 plan 을 보냄) 조정 요청일 수 있으므로 항상 LLM 이 읽는다
        //  - 꺼져 있거나 실패하면 아무 일도 하지 않고 아래의 예전 흐름으로 내려간다
        PlanCard card = ChatAssistant.sanitize(request.plan());
        boolean hasCondition = current.examDate() != null || current.dailyMinutes() != null || current.examDatePast();
        boolean clearRequest = card == null && (
                (certMention && planMention && EXPLICIT_PLAN.matcher(message).find())
                        || (!certMention && isPlan && (hasCondition || followUp)));
        if (!clearRequest && assistant.enabled()) {
            ChatAssistant.Result result = assistant.reply(message, turns, card,
                    chatRepository.findPassCriteria(certId).orElse(null),
                    progress(loginUser.getUserId(), today), certFacts.text(), today).orElse(null);
            if (result != null) {
                switch (result.intent()) {
                    case ANSWER, ADJUST_PLAN -> {
                        chatRepository.insertMessage(conId, "assistant", result.answer());
                        // [12-02] 자격증을 추천한 답이면 추천한 시험을 함께 보낸다 (앱이 "계획 만들기" 버튼으로 보여 줌)
                        return new ChatResponse(result.answer(), conId, 0, false, null, List.of(), null, true,
                                result.change(), result.goals().isEmpty() ? null : result.goals(), null);
                    }
                    case OPEN_PLAN_CARD -> {
                        // [12-02] 상담 도우미가 읽은 시험 이름을 앱에 알려 준다 → "에스큐엘디", "빅분기"처럼
                        //         단어 목록에 없는 말로 써도 카드가 열린다. 못 읽었으면 예전처럼 앱이 질문 글에서 찾는다.
                        if (!result.goals().isEmpty()) {
                            chatRepository.insertMessage(conId, "assistant", AUTO_PLAN_TEXT);
                            return new ChatResponse(AUTO_PLAN_TEXT, conId, 0, false, null, List.of(),
                                    "AUTO_PLAN_SETUP", false, null, result.goals(),
                                    result.goalMinutes().isEmpty() ? null : result.goalMinutes());
                        }
                        return certMention ? reply(conId, AUTO_PLAN_TEXT, "AUTO_PLAN_SETUP")
                                : reply(conId, WHICH_CERT_TEXT, null);
                    }
                    case UNSUPPORTED_CERT -> {
                        return reply(conId, UNSUPPORTED_TEXT, null);
                    }
                    case OUT_OF_SCOPE -> {
                        return reply(conId, GUIDE_TEXT, null);
                    }
                    case TEXT_PLAN -> isPlan = true;   // 아래의 Java 계산 흐름으로
                }
            }
        }

        if (certMention && planMention) {
            return reply(conId, AUTO_PLAN_TEXT, "AUTO_PLAN_SETUP");
        }
        if (mentionsSqlD(message)) {
            return reply(conId, "SQLD는 데이터 모델링의 이해, SQL 기본 및 활용 2과목입니다. "
                    + "'SQLD 계획 세워줘'라고 입력하면 직접 계산할 수 있어요.", null);
        }
        // ADsP·컴활 1급도 별도 자격증이다. 아래의 정보처리기사 단일 계획·과목 안내로 흘러가지 않게 여기서 답한다.
        if (mentionsAdsp(message)) {
            return reply(conId, "ADsP는 데이터 이해, 데이터분석 기획, 데이터분석 3과목입니다. "
                    + "'ADsP 계획 세워줘'라고 입력하면 직접 계산할 수 있어요.", null);
        }
        // [12-02] 산업안전기사·빅데이터분석기사·컴활 2급도 별도 자격증이다 (상담 도우미가 꺼져 있을 때의 안내).
        if (mentionsSafety(message)) {
            return reply(conId, "산업안전기사는 필기 6과목과 실기 1과목입니다. "
                    + "'산업안전기사 필기 계획 세워줘'라고 입력하면 직접 계산할 수 있어요.", null);
        }
        if (mentionsBigData(message)) {
            return reply(conId, "빅데이터분석기사는 필기 4과목(빅데이터 분석 기획, 빅데이터 탐색, 빅데이터 모델링, "
                    + "빅데이터 결과 해석)과 실기 1과목입니다. '빅분기 필기 계획 세워줘'라고 입력하면 직접 계산할 수 있어요.", null);
        }
        // [12-02] 전산회계 1급·2급 (상담 도우미가 꺼져 있을 때의 안내)
        if (mentionsAccounting(message)) {
            return reply(conId, "전산회계 1급·2급은 이론(30점)과 실무(70점, KcLep 프로그램)를 한 번에 봅니다. "
                    + "'전산회계 1급 계획 세워줘'라고 입력하면 직접 계산할 수 있어요.", null);
        }
        if (mentionsComputer2(message) && !mentionsComputer1(message)) {
            return reply(conId, "컴퓨터활용능력 2급은 필기 2과목(컴퓨터 일반, 스프레드시트 일반)과 "
                    + "실기 1과목(스프레드시트 실무)입니다. '컴활 2급 필기 계획 세워줘'라고 입력하면 직접 계산할 수 있어요.", null);
        }
        if (mentionsComputer1(message)) {
            return reply(conId, "컴퓨터활용능력 1급은 필기 3과목(컴퓨터 일반, 스프레드시트 일반, 데이터베이스 일반)과 "
                    + "실기 2과목(스프레드시트 실무, 데이터베이스 실무)입니다. "
                    + "'컴활 1급 필기 계획 세워줘'라고 입력하면 직접 계산할 수 있어요.", null);
        }
        // 단순 인사나 안내 요청에서는 느린 LLM 조건 추출을 실행할 필요가 없다.
        if (!isPlan) return reply(conId, guideAnswer(message, current, certId), null);
        ExtractedCondition cond = conditionExtractor.extract(message, history, today);

        if (current.examDatePast())
            return reply(conId, "입력하신 시험일이 이미 지났습니다. 앞으로의 시험일을 다시 알려 주세요.", "지난 시험일");

        UserStudyProfile profile = profileQuery.findByUserId(loginUser.getUserId()).orElse(null);
        MajorType major = cond.majorType() != null ? cond.majorType()
                : loginUser.getMajorType() != null ? loginUser.getMajorType()
                : profile == null ? null : profile.majorType();
        ExamType examType = cond.examType() == null ? ExamType.WRITTEN : cond.examType();
        LocalDate examDate = cond.examDate();
        String dateNote = "질문에서 추출한 시험일";
        if (examDate == null && profile != null && profile.targetExamDate() != null
                && profile.targetExamDate().isAfter(today)) {
            examDate = profile.targetExamDate();
            dateNote = "마이페이지 목표 시험일";
        }
        if (examDate == null) {
            examDate = chatRepository.findNearestExamStart(certId, examType, today).orElse(null);
            dateNote = "DB에서 찾은 가장 가까운 시험일 (공식 공고 확인 필요)";
        }
        if (examDate == null)
            return reply(conId, "시험일을 알려 주세요. 예: '3월 20일 시험, 하루 2시간'.", "시험일 미확인");
        if (!examDate.isAfter(today))
            return reply(conId, "시험일까지 남은 기간이 없습니다. 오늘 이후의 시험일을 알려 주세요.", "시험일 확인 필요");
        Integer dailyMinutes = cond.dailyMinutes();
        if (dailyMinutes == null && profile != null) dailyMinutes = profile.dailyMinutes();
        if (dailyMinutes == null || dailyMinutes < 30 || dailyMinutes > 960)
            return reply(conId, "하루 공부 가능한 시간을 알려 주세요. 예: '하루 2시간 30분'.", "하루 학습시간 미확인");

        int remainingDays = (int) ChronoUnit.DAYS.between(today, examDate);
        StatsSummary stats = statsAnalyzer.analyze(certId, examType, major, remainingDays);
        StudyMethod method = stats.available() ? StudyMethod.fromCode(stats.topMethodCode()) : null;
        List<String> subjects = chatRepository.findSubjectNames(certId, examType);
        Map<String, Integer> familiarity = profile == null || profile.familiarityBySubject() == null
                ? Map.of() : profile.familiarityBySubject();
        PlanNumbers plan = planCalculator.calculate(today, examDate, dailyMinutes, subjects, familiarity, method,
                referenceHours(certId, examType, major));
        ComposedAnswer result = answerComposer.compose(new AnswerContext(message, today, examType,
                major, examDate, dateNote, plan, stats, statsAnalyzer.getMinSample(),
                chatRepository.findPassCriteria(certId).orElse(null)));
        chatRepository.insertMessage(conId, "assistant", result.text());
        return new ChatResponse(result.text(), conId, stats.sampleSize(), stats.available(),
                stats.conditionLabel(), result.sources(), result.notice(), result.llmUsed());
    }

    /**
     * [12-02] 상담 도우미에 보여 줄 내 학습 현황: 지금 쓰는 계획, 밀린 시간, 최근 학습기록.
     * 밀린 시간의 기준은 홈 화면의 재편성 추천과 같다. 읽지 못하면 null (그 자료 없이 답한다).
     */
    private String progress(long userId, LocalDate today) {
        return StudyProgressBrief.read(planStore, userId, today);
    }

    /**
     * [11-22] 과목 비율: 통합 플래너(applyReference)와 같은 StudyReference.subjects() 의 시간을 쓴다 (수집 데이터 기반).
     * 값이 없거나 조회에 실패하면 빈 값 → PlanCalculator 가 예전처럼 과목을 똑같이 나눈다.
     */
    private Map<String, Double> referenceHours(long certId, ExamType examType, MajorType major) {
        try {
            StudyReference ref = referenceQuery.find(certId, examType, major).orElse(null);
            if (ref == null || ref.subjects() == null) return Map.of();
            Map<String, Double> hours = new HashMap<>();
            for (StudyReference.SubjectHours s : ref.subjects()) hours.put(s.subjectName(), s.hours());
            return hours;
        } catch (org.springframework.dao.DataAccessException e) {
            return Map.of();
        }
    }

    /** 계획이 아닌 인사/과목 질문은 DB 목록을 보여 주고 계획을 재계산하지 않는다. */
    private String guideAnswer(String message, ExtractedCondition cond, long certId) {
        if (message.contains("과목")) {
            ExamType type = cond.examType() == null ? ExamType.WRITTEN : cond.examType();
            List<String> names = chatRepository.findSubjectNames(certId, type);
            return names.isEmpty() ? type.getLabel() + " 과목 정보가 아직 등록되어 있지 않습니다."
                    : "정보처리기사 " + type.getLabel() + " 과목은 " + String.join(", ", names)
                    + "입니다. (현재 DB에 등록된 과목 기준)";
        }
        if (message.contains("고마") || message.contains("감사"))
            return "도움이 되었다니 다행입니다. 시험일이나 하루 공부시간을 변경하고 싶으면 이어서 말씀해 주세요.";
        return GUIDE_TEXT;
    }

    /** 기본 안내. 범위 밖 질문에도 LLM 이 쓴 문장 대신 이 문구로 답한다. */
    private static final String GUIDE_TEXT = "정보처리기사, SQLD, ADsP, 컴퓨터활용능력 1급·2급, 산업안전기사, "
            + "빅데이터분석기사, 전산회계 1급·2급 학습계획을 도와드릴 수 있어요. "
            + "자격증은 3개까지 묶을 수 있습니다. 예: '정처기 필기랑 SQLD, ADsP 같이 계획 짜줘'. "
            + "'통합 학습계획' 탭에서 자격증별 시험일과 과목별 사전 이해도를 직접 고를 수도 있어요. "
            + "단일 정보처리기사 계획은 시험일을 알려 주시면 학습 프로필의 하루 가능시간을 먼저 확인합니다.";

    // 단독 데모의 StubUserStudyProfileQuery는 150분 고정 대역이다.
    // 실제 사용자가 선택하지 않은 시간을 '설정된 하루 시간'으로 안내하지 않는다.
    private static final String AUTO_PLAN_TEXT = "말씀하신 자격증의 학습계획을 계산할게요. "
            + "2027년 시험일정이 확정되지 않은 경우 2026년 일정의 월/일을 옮긴 가상 목표일을 사용합니다. "
            + "먼저 하루 전체 공부 가능시간을 직접 선택한 뒤, 과목별 사전 이해도를 클릭해 주세요. "
            + "자격증은 한 번에 3개까지 묶을 수 있고, 묶은 자격증은 선택한 하루 시간을 "
            + "함께 사용하며 나머지 시간 배분은 Java가 계산합니다.";

    private static final String WHICH_CERT_TEXT = "어떤 자격증의 학습계획을 만들까요? "
            + "정보처리기사, SQLD, ADsP, 컴퓨터활용능력 1급·2급, 산업안전기사, 빅데이터분석기사, 전산회계 1급·2급 중에서 말씀해 주세요. "
            + "예: 'SQLD 계획 짜줘'.";

    private static final String UNSUPPORTED_TEXT = "말씀하신 자격증은 아직 지원하지 않습니다. "
            + "지금은 정보처리기사, SQLD, ADsP, 컴퓨터활용능력 1급·2급, 산업안전기사, 빅데이터분석기사, 전산회계 1급·2급의 "
            + "학습 상담과 계획을 도와드릴 수 있어요.";

    /** 계획을 만들어 달라는 뜻이 분명한 말 → LLM 없이 바로 계획 카드를 연다 */
    private static final java.util.regex.Pattern EXPLICIT_PLAN =
            java.util.regex.Pattern.compile("계획|플랜|스케줄|시간\\s*분배|시간\\s*배분");

    /** SQLD는 별도 자격증이며 정보처리기사 기본 종목코드로 계산하면 안 된다. */
    private static boolean mentionsSqlD(String message) {
        return message != null && message.toUpperCase(java.util.Locale.ROOT).contains("SQLD");
    }

    private static final java.util.regex.Pattern ADSP_WORD =
            java.util.regex.Pattern.compile("(?i)ADsP|데이터\\s*분석\\s*준\\s*전문가");
    /** "컴활 2급"은 2급이다. 급수를 말하지 않으면 1급으로 본다. */
    private static final java.util.regex.Pattern COMPUTER1_WORD =
            java.util.regex.Pattern.compile("(?:컴활|컴퓨터\\s*활용\\s*능력)(?!\\s*2\\s*급)");

    private static final java.util.regex.Pattern COMPUTER2_WORD =
            java.util.regex.Pattern.compile("(?:컴활|컴퓨터\\s*활용\\s*능력)\\s*2\\s*급");

    /** chatbot.js 의 자격증 찾기 규칙과 같아야 한다 (서버가 플래너를 열었는데 화면이 자격증을 못 찾는 일 방지). */
    static boolean mentionsAdsp(String message) {
        return message != null && ADSP_WORD.matcher(message).find();
    }

    private static final java.util.regex.Pattern SAFETY_WORD =
            java.util.regex.Pattern.compile("산업\\s*안전\\s*기사|산안기");
    private static final java.util.regex.Pattern BIGDATA_WORD =
            java.util.regex.Pattern.compile("빅분기|빅데이터\\s*분석\\s*기사");

    static boolean mentionsComputer2(String message) {
        return message != null && COMPUTER2_WORD.matcher(message).find();
    }

    static boolean mentionsSafety(String message) {
        return message != null && SAFETY_WORD.matcher(message).find();
    }

    private static final java.util.regex.Pattern ACCOUNTING_WORD = java.util.regex.Pattern.compile("전산\\s*회계");

    static boolean mentionsAccounting(String message) {
        return message != null && ACCOUNTING_WORD.matcher(message).find();
    }

    static boolean mentionsBigData(String message) {
        return message != null && BIGDATA_WORD.matcher(message).find();
    }

    static boolean mentionsComputer1(String message) {
        return message != null && COMPUTER1_WORD.matcher(message).find();
    }

    /** 현재 /api/chat 단일 종목 인터페이스는 유지하고, 복수 목표는 통합 플래너로 안내한다. */
    private static String multiGoalGuide(String message, UserStudyProfile profile) {
        boolean info = message.contains("정보처리기사") || message.contains("정처기");
        boolean written = message.contains("필기");
        String names = info ? "정보처리기사" + (written ? " 필기" : "") + "와 SQLD" : "SQLD";
        StringBuilder out = new StringBuilder("준비하려는 자격증은 ").append(names).append("로 이해했습니다. ");
        if (java.util.regex.Pattern.compile("(?:총|전체|합계)\\s*\\d+(?:\\.\\d+)?\\s*시간")
                .matcher(message).find()) {
            out.append("말씀한 '총 학습시간'은 하루 가능시간과 다른 값이며, 현재 통합 플래너는 하루 가능시간을 기준으로 계산하므로 이 총시간을 자동 배분하지는 않습니다. ");
        }
        Integer daily = profile == null ? null : profile.dailyMinutes();
        if (daily != null && daily >= 30 && daily <= 960) {
            out.append("현재 학습 프로필에서 하루 ").append(daily)
                    .append("분을 확인했습니다(단독 데모에서는 고정된 테스트 값일 수 있습니다). ");
        } else {
            out.append("학습 프로필에서 하루 공부시간을 확인하지 못했습니다. ");
        }
        out.append("오른쪽 '통합 학습계획' 탭에서 각 자격증의 시험일을 따로 지정하고, ")
                .append("과목별 사전 이해도(낮음·보통·높음)를 직접 선택해 주세요. ")
                .append("같은 날짜의 하루 공부시간은 두 자격증이 공유해 계산됩니다.");
        return out.toString();
    }

    /** 되묻기 및 안내 답변도 DB에 저장한다. */
    private ChatResponse reply(Long conId, String text, String notice) {
        chatRepository.insertMessage(conId, "assistant", text);
        return new ChatResponse(text, conId, 0, false, null, List.of(), notice, false);
    }
}
