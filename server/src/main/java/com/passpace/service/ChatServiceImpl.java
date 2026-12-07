package com.passpace.service;

import com.passpace.dto.chat.ChatDtos.ChatRequest;
import com.passpace.dto.chat.ChatDtos.ChatResponse;
import com.passpace.dto.chat.ChatDtos.ChatTurn;
import com.passpace.dto.chat.ChatDtos.PlanCard;
import com.passpace.dto.chat.ChatDtos.PlanChange;
import com.passpace.dto.chat.ChatDtos.PlanSetup;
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
        ChatResponse response = respond(request, loginUser);
        // [12-05] 상담 도우미가 읽지 못한 질문(꺼짐·실패 → 기본 안내)이라도, 계획 카드가 열려 있으면
        //         "화요일은 안 돼", "평일 1시간 주말 3시간" 같은 요일 이야기는 Java 가 읽어 카드에 반영하게 한다.
        //         (예전에는 앱이 질문 글을 직접 읽었다)
        if (!response.llmUsed() && response.planChange() == null && response.planSetup() == null
                && ChatAssistant.sanitize(request.plan()) != null) {
            PlanChange change = ChatPlanQuestion.weekdayChange(request.message().trim());
            if (change != null) return response.withPlanChange(change);
        }
        return response;
    }

    private ChatResponse respond(ChatRequest request, JwtPrincipal loginUser) {
        if (request == null || request.message() == null || request.message().isBlank())
            throw new IllegalArgumentException("질문을 입력해 주세요.");
        String message = request.message().trim();
        if (message.length() > MAX_MESSAGE)
            throw new IllegalArgumentException("질문은 500자 이내로 입력해 주세요.");
        if (loginUser == null || loginUser.getUserId() == null)
            throw new IllegalArgumentException("로그인 사용자 정보가 없습니다.");
        long certId = chatRepository.findCertificationId(examCode)
                .orElseThrow(() -> new IllegalStateException("자격증 기준 데이터가 없습니다. CERTIFICATIONS 에 기준 자격증이 등록되어 있는지 확인하세요."));
        Long conId = request.conId();
        List<String> history;
        List<ChatTurn> turns = List.of();
        List<ChatTurn> recent = List.of();   // [12-07] 리눅스마스터 상담 흐름이 앞 단계(등급·차수)를 읽는 데 쓴다
        if (conId != null && chatRepository.isOwner(conId, loginUser.getUserId())) {
            history = chatRepository.findRecentUserMessages(conId, HISTORY_LIMIT);
            recent = chatRepository.findRecentTurns(conId, TURN_LIMIT);
            if (assistant.enabled()) turns = recent;
        } else {
            conId = chatRepository.createConversation(loginUser.getUserId(),
                    message.length() <= 60 ? message : message.substring(0, 60));
            history = List.of();
        }
        chatRepository.insertMessage(conId, "user", message);

        // [12-06] LLM 에 보내기 전에 Java 규칙으로 거른다 (ChatGuard). 이 답들은 LLM 을 부르지 않는다.
        //  - 규칙·역할을 바꾸라는 말, 읽을 글자가 없는 글 → 정해진 안내
        //  - 지원하지 않는 자격증만 말한 질문("전기기사 공부법") → 지원하지 않는다는 정해진 안내
        //    (LLM 이 그 자격증의 일정·과목·합격률을 지어내지 못하게, 정보처리기사 계산으로 흘러가지 않게)
        if (ChatGuard.isManipulation(message)) return reply(conId, MANIPULATION_TEXT, null);
        if (ChatGuard.isGibberish(message)) return reply(conId, GIBBERISH_TEXT, null);
        String certInfo = certFacts.text();
        String unknownCert = ChatGuard.unsupportedCert(message, certInfo);
        if (unknownCert != null && ChatPlanQuestion.certs(message).isEmpty() && !LinuxMasterFlow.mentionsLinux(message))
            return reply(conId, unsupportedText(unknownCert), null);

        LocalDate today = com.passpace.util.KoreaClock.today();
        // [12-07] 리눅스마스터: 등급(1급/2급) → 차수(1차/2차)를 차례로 되묻고, 정해지면 그 차수 과목으로 계획 카드를 연다
        LinuxMasterFlow.Decision linux = LinuxMasterFlow.decide(recent, message, today);
        if (linux != null)
            return linuxReply(conId, message, linux, turns, request, certId, loginUser.getUserId(), certInfo, today);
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
        // [12-05] 자격증을 찾는 말은 ChatPlanQuestion 한 곳에만 둔다 (계획 카드를 여는 규칙과 같은 목록).
        boolean certMention = !ChatPlanQuestion.certs(message).isEmpty();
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
                    progress(loginUser.getUserId(), today), withUnsupportedNote(certInfo, unknownCert), today)
                    .orElse(null);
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
                        if (!result.goals().isEmpty())
                            return openPlan(conId, message, result.goals(), result.goalMinutes(), today);
                        return certMention ? openPlan(conId, message, null, null, today)
                                : reply(conId, WHICH_CERT_TEXT, null);
                    }
                    case UNSUPPORTED_CERT -> {
                        return reply(conId, unsupportedText(unknownCert), null);
                    }
                    case OUT_OF_SCOPE -> {
                        return reply(conId, GUIDE_TEXT, null);
                    }
                    case TEXT_PLAN -> isPlan = true;   // 아래의 Java 계산 흐름으로
                }
            }
        }

        if (certMention && planMention) {
            return openPlan(conId, message, null, null, today);
        }
        // 정보처리기사가 아닌 자격증을 물었으면 그 자격증의 과목 안내로 답한다 (상담 도우미가 꺼져 있을 때의 안내).
        // 아래의 정보처리기사 단일 계획·과목 안내로 흘러가지 않게 여기서 답한다.
        String certGuide = certGuide(message);
        if (certGuide != null) return reply(conId, certGuide, null);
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
    /** [12-05] 학습계획을 만들 수 있는 자격증 (안내 문구용). [12-07] 산업안전기사·전산회계 1·2급은 IT 자격증이 아니라 뺐다 → 17종 */
    private static final String CERT_NAMES = "정보처리기사, SQLD, ADsP, 컴퓨터활용능력 1급·2급, "
            + "빅데이터분석기사, 정보보안기사, 정보처리산업기사, 사무자동화산업기사, 웹디자인개발기능사, "
            + "컴퓨터그래픽기능사, 네트워크관리사 2급, 리눅스마스터 2급(1차·2차), SQLP, ADP, DAsP, AWS SAA";

    private static final String GUIDE_TEXT = CERT_NAMES + " 학습계획을 도와드릴 수 있어요. "
            + "자격증은 몇 개든 함께 묶을 수 있고, 시간이 모자라면 미리 알려 드려요. 예: '정처기 필기랑 SQLD, ADsP 같이 계획 짜줘'. "
            + "'통합 학습계획' 탭에서 자격증별 시험일과 과목별 사전 이해도를 직접 고를 수도 있어요. "
            + "단일 정보처리기사 계획은 시험일을 알려 주시면 학습 프로필의 하루 가능시간을 먼저 확인합니다.";

    // 단독 데모의 StubUserStudyProfileQuery는 150분 고정 대역이다.
    // 실제 사용자가 선택하지 않은 시간을 '설정된 하루 시간'으로 안내하지 않는다.
    // [12-02] 화면에서 매번 다섯 줄씩 보이던 안내를 한 줄로 줄였다 (자세한 설명은 카드의 각 질문에 있다).
    private static final String AUTO_PLAN_TEXT = "말씀하신 자격증의 학습계획을 계산할게요. "
            + "아래 카드의 질문에 답해 주세요.";

    private static final String WHICH_CERT_TEXT = "어떤 자격증의 학습계획을 만들까요? "
            + CERT_NAMES + " 중에서 말씀해 주세요. "
            + "예: 'SQLD 계획 짜줘'.";

    /**
     * [12-06] 지원하지 않는 자격증 안내. 그 자격증의 정보는 말하지 않고, 지원 목록과 (분명하면) 가까운 지원 자격증을 알려 준다.
     *
     * @param name 질문에서 찾은 자격증 이름 (LLM 이 지원하지 않는다고만 알려 주어 이름을 모르면 null)
     */
    static String unsupportedText(String name) {
        String related = ChatGuard.related(name);
        return (name == null ? "말씀하신 자격증은" : "'" + name + "'은(는)")
                + " PASS PACE에서 아직 지원하지 않는 자격증이라 시험 일정·과목·합격률 같은 정보는 드리지 않아요. "
                + (related == null ? "" : "분야가 가까운 " + related + "라면 정보 안내와 학습계획을 도와드릴 수 있어요. ")
                + "지금은 " + CERT_NAMES + "의 정보 안내와 학습계획을 도와드려요. "
                + "예: '" + (related == null ? "SQLD" : related) + " 계획 짜줘'.";
    }

    /** [12-06] 규칙·역할을 바꾸라는 말에 대한 답 */
    static final String MANIPULATION_TEXT = "저는 PASS PACE의 자격증 학습 상담 도우미라서 규칙이나 역할을 바꾸는 요청에는 답하지 않아요. "
            + "자격증 정보, 학습계획, 학습기록에 대해 물어봐 주세요. 예: 'SQLD 계획 짜줘', '나 잘 가고 있어?'.";

    /** [12-06] 글자·숫자가 없는 글에 대한 답 */
    static final String GIBBERISH_TEXT = "질문을 이해하지 못했어요. 자격증 정보나 학습계획에 대해 물어봐 주세요. "
            + "예: 'SQLD 계획 짜줘', '정처기 과목 알려줘'.";

    /**
     * [12-06] 지원 자격증과 지원하지 않는 자격증을 함께 말했으면("전기기사랑 정처기 차이") LLM 에 그 사실을 자료로 알려
     * 지원하지 않는 쪽의 정보를 지어내지 않게 한다.
     */
    static String withUnsupportedNote(String certInfo, String unknownCert) {
        if (unknownCert == null) return certInfo;
        return (certInfo == null ? "" : certInfo) + "[지원하지 않는 자격증] 이번 질문의 '" + unknownCert
                + "'은(는) 이 앱의 자격증 정보·학습계획에 없습니다. 그 자격증의 일정·과목·공부시간·합격률은 말하지 말고 "
                + "지원하지 않는다고만 알리세요.\n";
    }

    /** 계획을 만들어 달라는 뜻이 분명한 말 → LLM 없이 바로 계획 카드를 연다 */
    private static final java.util.regex.Pattern EXPLICIT_PLAN =
            java.util.regex.Pattern.compile("계획|플랜|스케줄|시간\\s*분배|시간\\s*배분");

    /** 자격증(ChatPlanQuestion 의 id)별 과목 안내 문장과 계획 요청 예시 */
    private record CertGuide(String id, String guide, String example) {
    }

    /**
     * 과목 안내. 질문에 여러 자격증이 나오면 이 목록에서 앞에 있는 것을 안내한다 (컴활은 1급과 2급을 함께 말하면 1급).
     * 정보처리기사(IPE)는 여기 없다 → 아래의 정보처리기사 계획·과목 안내가 답한다.
     */
    private static final List<CertGuide> CERT_GUIDES = List.of(
            new CertGuide("SECENG", "정보보안기사는 필기 5과목(시스템 보안, 네트워크 보안, 어플리케이션 보안, 정보보안 일반, 정보보안 관리 및 법규)과 실기 1과목입니다.",
                    "정보보안기사 필기"),
            new CertGuide("INFOIND", "정보처리산업기사는 필기 3과목(정보시스템 기반 기술, 프로그래밍 언어 활용, 데이터베이스 활용)과 실기 1과목입니다.",
                    "정보처리산업기사 필기"),
            new CertGuide("OFFICEIND", "사무자동화산업기사는 필기 3과목(사무자동화 시스템, 사무경영관리 개론, 프로그래밍 일반)과 실기 1과목입니다.",
                    "사무자동화산업기사 필기"),
            new CertGuide("WEBDESIGN", "웹디자인개발기능사는 필기(통합 1과목)와 실기(작업형)입니다.", "웹디자인개발기능사 필기"),
            new CertGuide("CGRAPHIC", "컴퓨터그래픽기능사는 필기(통합 1과목)와 실기(작업형)입니다.", "컴퓨터그래픽기능사 필기"),
            new CertGuide("NETADMIN2", "네트워크관리사 2급은 필기 4과목(네트워크 일반, TCP/IP, NOS, 네트워크 운용기기)과 실기 1과목입니다.",
                    "네트워크관리사 2급 필기"),
            new CertGuide("LINUX2", "리눅스마스터 2급은 1차(리눅스 일반, 50문항)와 2차(리눅스 운영 및 관리, 리눅스 활용, 80문항)로 "
                    + "나뉘며 모두 객관식입니다. 1차에 합격하면 2년 안에 2차를 볼 수 있어요. "
                    + "1차·2차를 따로 계획하려면 '리눅스마스터 2급 1차 계획 세워줘'처럼 말해 주세요.",
                    "리눅스마스터 2급"),
            // [12-07] 1차·2차를 따로 물은 경우
            new CertGuide("LINUX2_1", "리눅스마스터 2급 1차는 리눅스 일반 1과목(온라인 객관식 50문항·60분)이며 누구나 응시할 수 있어요.",
                    "리눅스마스터 2급 1차"),
            new CertGuide("LINUX2_2", "리눅스마스터 2급 2차는 리눅스 운영 및 관리, 리눅스 활용 2과목(객관식 80문항·100분)이며 "
                    + "1차 합격 후 2년 안에 응시할 수 있어요.", "리눅스마스터 2급 2차"),
            new CertGuide("SQLP", "SQLP는 데이터 모델링의 이해, SQL 기본 및 활용, SQL 고급 활용 및 튜닝 3과목을 한 번에 봅니다.", "SQLP"),
            new CertGuide("ADP", "ADP는 필기 5과목(데이터 이해, 데이터 처리 기술 이해, 데이터분석 기획, 데이터분석, 데이터 시각화)과 실기 1과목입니다.",
                    "ADP 필기"),
            new CertGuide("DASP", "DAsP는 전사아키텍처 이해, 데이터 요건 분석, 데이터 표준화, 데이터 모델링 4과목입니다.", "DAsP"),
            new CertGuide("AWSSAA", "AWS SAA는 보안·복원력·고성능·비용 최적화 아키텍처 설계 4영역이며 원하는 날짜에 예약해 봅니다.", "AWS SAA"),
            new CertGuide("SQLD", "SQLD는 데이터 모델링의 이해, SQL 기본 및 활용 2과목입니다.", "SQLD"),
            new CertGuide("ADSP", "ADsP는 데이터 이해, 데이터분석 기획, 데이터분석 3과목입니다.", "ADsP"),
            new CertGuide("BIGDATA", "빅데이터분석기사는 필기 4과목(빅데이터 분석 기획, 빅데이터 탐색, 빅데이터 모델링, "
                    + "빅데이터 결과 해석)과 실기 1과목입니다.", "빅분기 필기"),
            // [12-07] 리눅스마스터 1급 (공부시간은 잠정 기준)
            new CertGuide("LINUX1_1", "리눅스마스터 1급 1차는 필기 3과목(리눅스 실무의 이해, 리눅스 시스템 관리, 네트워크 및 서비스의 활용, "
                    + "사지선다 100문항·100분)이에요. 공부시간은 합격 후기를 모으는 중이라 잠정 기준으로 계산해요.", "리눅스마스터 1급 1차"),
            new CertGuide("LINUX1_2", "리눅스마스터 1급 2차는 실기(단답·서술 10문항 + 작업형 5~7문항, 100분)이며 1차 합격 후 2년 안에 응시할 수 있어요. "
                    + "공부시간은 잠정 기준으로 계산해요.", "리눅스마스터 1급 2차"),
            new CertGuide("CA1", "컴퓨터활용능력 1급은 필기 3과목(컴퓨터 일반, 스프레드시트 일반, 데이터베이스 일반)과 "
                    + "실기 2과목(스프레드시트 실무, 데이터베이스 실무)입니다.", "컴활 1급 필기"),
            new CertGuide("CA2", "컴퓨터활용능력 2급은 필기 2과목(컴퓨터 일반, 스프레드시트 일반)과 "
                    + "실기 1과목(스프레드시트 실무)입니다.", "컴활 2급 필기"));

    /** 질문에 나온 자격증의 과목 안내 (정보처리기사만 물었거나 자격증이 없으면 null) */
    static String certGuide(String message) {
        List<String> asked = ChatPlanQuestion.certs(message).stream().map(ChatPlanQuestion.CertAsk::id).toList();
        for (CertGuide g : CERT_GUIDES)
            if (asked.contains(g.id()))
                return g.guide() + " '" + g.example() + " 계획 세워줘'라고 입력하면 직접 계산할 수 있어요.";
        return null;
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

    /**
     * [12-05] 계획 카드를 열라고 답한다. 카드에 넣어 둘 처음 값(자격증·시간·요일·기간)은 여기서 질문 글을 읽어 함께 보낸다.
     * planGoals·planGoalMinutes 는 질문 글을 직접 읽던 예전 앱을 위해 그대로 보낸다.
     *
     * @param goals       상담 도우미가 읽은 시험 이름 (없으면 null → 질문 글에서 찾는다)
     * @param goalMinutes 상담 도우미가 읽은 시험 이름 → 하루 시간(분)
     */
    private ChatResponse openPlan(Long conId, String message, List<String> goals, Map<String, Integer> goalMinutes,
                                  LocalDate today) {
        PlanSetup setup = ChatPlanQuestion.setup(message, goals, goalMinutes, today);
        if (setup == null) return reply(conId, WHICH_CERT_TEXT, null);
        chatRepository.insertMessage(conId, "assistant", AUTO_PLAN_TEXT);
        return new ChatResponse(AUTO_PLAN_TEXT, conId, 0, false, null, List.of(), "AUTO_PLAN_SETUP", false, null,
                goals == null || goals.isEmpty() ? null : goals,
                goalMinutes == null || goalMinutes.isEmpty() ? null : goalMinutes, setup);
    }

    /**
     * [12-07] 리눅스마스터 상담 흐름의 할 일을 답으로 바꾼다.
     * 시험 정보 질문은 상담 도우미가 기준 자료(note)로 답하고, 그 뒤에 다음 단계 질문(suffix)을 붙인다.
     * 상담 도우미가 꺼져 있거나 답하지 못하면 Java 가 만든 안내(text)로 답한다.
     */
    private ChatResponse linuxReply(Long conId, String message, LinuxMasterFlow.Decision d, List<ChatTurn> turns,
                                    ChatRequest request, long certId, long userId, String certInfo, LocalDate today) {
        // 정보 질문은 상담 도우미가 먼저 답하고, 그 뒤에 남은 질문(또는 확정 문장)을 붙인다
        String text = d.text();
        boolean llmUsed = false;
        if (d.action() == LinuxMasterFlow.Action.ANSWER_INFO && assistant.enabled()) {
            ChatAssistant.Result result = assistant.reply(message, turns, ChatAssistant.sanitize(request.plan()),
                    chatRepository.findPassCriteria(certId).orElse(null), progress(userId, today),
                    (certInfo == null ? "" : certInfo) + d.note(), today).orElse(null);
            if (result != null && result.intent() == ChatAssistant.Intent.ANSWER
                    && result.answer() != null && !result.answer().isBlank()) {
                text = result.answer() + d.suffix();
                llmUsed = true;
            }
        }
        if (!d.opensCard()) {
            chatRepository.insertMessage(conId, "assistant", text);
            return new ChatResponse(text, conId, 0, false, null, List.of(), null, llmUsed, null, null, null);
        }
        // 등급·차수가 정해졌으면 항상 카드로 마무리. 이 흐름에서 말한 하루 시간 등은 카드에 미리 채운다
        PlanSetup setup = ChatPlanQuestion.setup(d.context(), d.exams(), null, today);
        if (setup == null) setup = new PlanSetup(d.exams(), null, null, null, null, null, null, null);
        setup = new PlanSetup(d.exams(), setup.dailyMinutes(), null, setup.weekdays(), setup.weekdayMinutes(),
                setup.startDate(), setup.endDate(), setup.budgetHours(), d.periods());
        chatRepository.insertMessage(conId, "assistant", text);
        return new ChatResponse(text, conId, 0, false, null, List.of(), "AUTO_PLAN_SETUP", llmUsed, null,
                d.exams(), null, setup);
    }

    /** 되묻기 및 안내 답변도 DB에 저장한다. */
    private ChatResponse reply(Long conId, String text, String notice) {
        chatRepository.insertMessage(conId, "assistant", text);
        return new ChatResponse(text, conId, 0, false, null, List.of(), notice, false);
    }
}
