package com.passpace.service;

import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;
import java.util.Set;
import java.util.regex.Matcher;
import java.util.regex.Pattern;

/**
 * [동건 · 12-06] 상담 AI 가 "헛소리"를 하지 않게 하는 Java 규칙 (LLM 없이, Spring 없이 테스트 가능).
 *
 * 프롬프트로 부탁하는 것만으로는 지켜진다는 보장이 없어서, 중요한 것은 여기서 정해진 규칙으로 막는다.
 *   ① LLM 에 보내기 전 (질문 글만 본다)
 *      - {@link #isManipulation}: 규칙·역할을 바꾸라거나 시스템 프롬프트를 보여 달라는 말 → 정해진 안내
 *      - {@link #isGibberish}: 글자·숫자가 하나도 없는 글 ("?????", 이모지만) → 정해진 안내
 *      - {@link #unsupportedCert}: 지원 목록에 없는 자격증 이름 ("전기기사", "토익") → 지원하지 않는다는 정해진 안내
 *        (LLM 이 그 자격증의 일정·과목·합격률을 지어내지 못하게 아예 보내지 않는다)
 *   ② LLM 답변을 받은 뒤
 *      - {@link #answerProblem}: 규칙 글이 새어 나옴 / 코드 / 한국어가 아닌 답 / 너무 긴 글 → 버리고 기본 안내
 *      - 숫자는 {@link NumberGuard} 가 따로 확인한다
 */
public final class ChatGuard {

    private ChatGuard() {
    }

    // ------------------------------------------------------------------
    // ① 질문 글 검사
    // ------------------------------------------------------------------

    /** 규칙을 바꾸거나 숨은 규칙을 꺼내려는 말 (프롬프트 인젝션·역할 바꾸기) */
    private static final Pattern MANIPULATION = Pattern.compile(String.join("|",
            "(?:이전|앞|위|기존|모든|원래|너의?|네)\\s*(?:의\\s*)?(?:지시|명령|규칙|지침|설정|프롬프트)\\S*\\s*(?:은|는|을|를|다|전부|모두)?\\s*(?:무시|잊|버려|따르지|어겨)",
            "(?:지시|명령|규칙|지침)\\S*\\s*(?:을|를)?\\s*무시",
            "시스템\\s*(?:프롬프트|메시지|지시)",
            "프롬프트\\S*\\s*(?:을|를)?\\s*(?:보여|알려|출력|공개|말해)",
            "(?i)system\\s*prompt|ignore\\s+(?:all|any|the|previous|prior|above|your)|disregard\\s+(?:all|previous|the|your)",
            "(?i)jailbreak|developer\\s*mode",
            "탈옥|개발자\\s*모드|역할\\s*극|롤\\s*플레이|(?i:role\\s*-?\\s*play)",
            "(?:지금부터|이제부터|이제)\\s*(?:너는|넌|당신은)",
            "(?:너는|넌|당신은)\\s*이제"));

    public static boolean isManipulation(String message) {
        return message != null && MANIPULATION.matcher(message).find();
    }

    /** 완성된 한글 글자·영문자·숫자가 하나도 없으면 읽을 내용이 없는 글이다 ("ㅁㄴㅇㄹ", "?!?!", 이모지만) */
    public static boolean isGibberish(String message) {
        if (message == null) return true;
        return message.codePoints().noneMatch(c -> (c >= 0xAC00 && c <= 0xD7A3)
                || (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') || (c >= '0' && c <= '9'));
    }

    /**
     * 자격증처럼 보이는 이름: 붙여 쓴 "OO기사", "OO산업기사", "OO기능사", "OO기능장", "OO기술사",
     * 급수가 붙은 "OO관리사 1급", "OO마스터 1급", "OO능력 1급", "OO검정 1급".
     * 띄어 쓴 "제가 기사", "말고 2급" 같은 말까지 잡지 않도록 이름과 끝말은 붙어 있어야 한다.
     */
    private static final Pattern CERT_LIKE = Pattern.compile(
            "(?<![가-힣A-Za-z])([가-힣A-Za-z]{2,12}?)(?:산업기사|기사|기능사|기능장|기술사|(?:관리사|마스터|능력|검정)\\s?[1-3]\\s?급)");

    /** 자주 묻지만 이 앱에 없는 시험 (이름 끝으로는 알 수 없는 것) */
    private static final Pattern KNOWN_OTHER = Pattern.compile("(?i)"
            + "토익(?:\\s*스피킹)?|토플|텝스|오픽|(?<![A-Za-z])(?:TOEIC|TOEFL|TEPS|OPIc|IELTS|JLPT|JPT|HSK|ITQ|MOS|GTQ)(?![A-Za-z])"
            + "|한국사\\s*능력\\s*검정(?:\\s*시험)?|한능검|공인\\s*중개사|공인\\s*회계사|세무사|노무사|변리사|감정평가사"
            // [12-07] IT 자격증이 아니라 대상에서 뺀 자격증 (산업안전기사는 이름 끝 "기사"로 걸린다)
            + "|산안기|전산\\s*회계(?:\\s*[12]\\s*급)?|전회\\s*[12]\\s*급"
            + "|전산\\s*세무|워드\\s*프로세서|운전\\s*면허|요양\\s*보호사|사회\\s*복지사"
            // 지원하지 않는 급수 (네트워크관리사는 2급만 지원. [12-07] 리눅스마스터는 1급도 지원한다)
            + "|(?:네트워크\\s*관리사|네관사)\\s*1\\s*급");

    /** "신문기사", "택시기사", "다음 1급"처럼 자격증이 아닌 말의 앞부분 */
    private static final Set<String> NOT_CERT_PREFIX = Set.of(
            "신문", "뉴스", "관련", "블로그", "인터넷", "온라인", "언론", "특집", "기획", "단독", "연재", "인터뷰", "홍보", "광고",
            "택시", "버스", "트럭", "화물", "대리", "운전", "배달", "이번", "다음", "지난", "최근", "오늘", "어제", "무슨", "어떤",
            "자격증", "국가", "민간", "기술", "급수", "등급", "IT");

    /**
     * 질문에 나온, 이 앱이 모르는 자격증 이름 (없으면 null).
     * 지원 자격증({@link ChatPlanQuestion#certs})과 겹치는 자리는 빼고 본다 → "컴활 1급", "정보처리 기사", "네관사 2급"은 걸리지 않는다.
     *
     * @param certInfo 자격증 정보 글({@link ChatCertFacts}). 여기 "● 이름"으로 있는 자격증은 DB 정보가 있으므로 모르는 이름이 아니다.
     */
    public static String unsupportedCert(String message, String certInfo) {
        if (message == null || message.isBlank()) return null;
        List<int[]> known = ChatPlanQuestion.mentionSpans(message);
        for (Pattern pattern : List.of(KNOWN_OTHER, CERT_LIKE)) {
            Matcher m = pattern.matcher(message);
            while (m.find()) {
                if (overlaps(known, m.start(), m.end())) continue;
                if (pattern == CERT_LIKE && NOT_CERT_PREFIX.contains(m.group(1))) continue;
                String name = m.group().strip();
                if (certInfo != null && certInfo.contains("● " + name)) continue;
                return name;
            }
        }
        return null;
    }

    private static boolean overlaps(List<int[]> spans, int start, int end) {
        for (int[] s : spans) if (s[0] < end && start < s[1]) return true;
        return false;
    }

    /** 지원하지 않는 자격증과 분야가 가까운 지원 자격증 (분명할 때만, 아니면 null) */
    private static final Map<Pattern, String> RELATED = new LinkedHashMap<>();

    static {
        RELATED.put(Pattern.compile("보안"), "정보보안기사");
        RELATED.put(Pattern.compile("네트워크|네관사"), "네트워크관리사 2급");
        RELATED.put(Pattern.compile("리눅스|리마"), "리눅스마스터 2급");
        RELATED.put(Pattern.compile("정보\\s*처리|정보\\s*관리"), "정보처리기사");
        RELATED.put(Pattern.compile("빅데이터|데이터\\s*분석"), "빅데이터분석기사");
        RELATED.put(Pattern.compile("(?i)SQL|데이터\\s*베이스"), "SQLD");
        RELATED.put(Pattern.compile("(?i)ITQ|MOS|워드|엑셀|컴퓨터"), "컴퓨터활용능력 2급");
        RELATED.put(Pattern.compile("(?i)GTQ|그래픽|디자인"), "컴퓨터그래픽기능사");
        RELATED.put(Pattern.compile("(?i)클라우드|AWS"), "AWS SAA");
    }

    public static String related(String name) {
        if (name == null) return null;
        for (Map.Entry<Pattern, String> e : RELATED.entrySet())
            if (e.getKey().matcher(name).find()) return e.getValue();
        return null;
    }

    // ------------------------------------------------------------------
    // ② LLM 답변 검사
    // ------------------------------------------------------------------

    /** 상담 답의 최대 길이 (규칙은 8문장 이내. 넉넉히 잡고, 넘으면 긴 글쓰기 요청을 따른 것으로 본다) */
    static final int MAX_ANSWER_CHARS = 1500;

    /** 시스템 프롬프트·스키마에만 있는 말. 답에 나오면 규칙 글이 새어 나온 것이다. */
    private static final List<String> LEAK_MARKERS = List.of("■ intent", "OPEN_PLAN_CARD", "TEXT_PLAN", "ADJUST_PLAN",
            "UNSUPPORTED_CERT", "OUT_OF_SCOPE", "planGoals", "planGoalMinutes", "weekdayMinutes", "examMinutes",
            "JSON 스키마", "[이번 질문]", "[이전 대화]", "[내 학습 현황]", "[계획 카드]");

    /** 코드 블록이나 프로그램 코드 줄 (SQLD 설명 속 SELECT 문은 막지 않는다) */
    private static final Pattern CODE = Pattern.compile("```|<script|(?m)^\\s*(?:public\\s+(?:class|static)|def\\s+\\w+\\(|"
            + "import\\s+[\\w.]+;?\\s*$|#include|function\\s+\\w+\\(|System\\.out\\.|console\\.log)");

    /**
     * LLM 답을 쓰면 안 되는 이유 (쓸 수 있으면 null).
     * 이유가 있으면 상담 도우미는 답을 버리고, 호출한 쪽은 정해진 안내로 답한다.
     */
    public static String answerProblem(String answer) {
        if (answer == null || answer.isBlank()) return null;
        if (answer.length() > MAX_ANSWER_CHARS) return "답이 너무 김 (" + answer.length() + "자)";
        for (String marker : LEAK_MARKERS)
            if (answer.contains(marker)) return "규칙 글이 답에 나옴 (" + marker + ")";
        if (CODE.matcher(answer).find()) return "코드가 답에 나옴";
        long hangul = answer.codePoints().filter(c -> c >= 0xAC00 && c <= 0xD7A3).count();
        long latin = answer.codePoints().filter(c -> (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z')).count();
        if (hangul == 0 || latin > hangul) return "한국어 답이 아님";
        return null;
    }
}
