package com.passpace.service;

import com.passpace.dto.chat.ChatDtos.PlanChange;
import com.passpace.dto.chat.ChatDtos.PlanSetup;

import java.time.DateTimeException;
import java.time.LocalDate;
import java.util.ArrayList;
import java.util.Comparator;
import java.util.LinkedHashMap;
import java.util.LinkedHashSet;
import java.util.List;
import java.util.Map;
import java.util.Objects;
import java.util.Set;
import java.util.TreeMap;
import java.util.TreeSet;
import java.util.regex.Matcher;
import java.util.regex.Pattern;

/**
 * [동건·12-05] 계획을 요청한 질문 글에서 계획 카드의 처음 값을 읽는다 (LLM 없이, 정규식).
 * 자격증·필기/실기, 하루 시간, 자격증별 시간, 공부 요일, 요일별 시간, 공부 기간, 총 시간.
 *
 * 예전에는 앱(lib/data/chat_plan.dart)이 같은 일을 해서 자격증이 늘 때마다 서버와 앱의 찾는 말을 둘 다 고쳐야 했다.
 * 이제 서버만 읽고, 읽은 값은 POST /api/chat 응답의 planSetup 으로 내려간다. 앱은 그 값을 카드에 넣기만 한다.
 */
public final class ChatPlanQuestion {

    private ChatPlanQuestion() {
    }

    // [12-06] 묶을 수 있는 자격증 수는 제한하지 않는다 (몇 개를 함께 할지는 사용자가 정한다).
    //         시간이 모자라면 계산기가 부족하다고 알리고, 그런 계획은 저장하지 않는다.

    // ------------------------------------------------------------------
    // 공부 기간
    // ------------------------------------------------------------------

    /** 질문 속 공부 기간. 말하지 않은 쪽은 null */
    public record Period(LocalDate start, LocalDate end) {
    }

    private static final Pattern DATE = Pattern.compile(
            "(?:(20\\d{2})\\s*[년.\\-/]\\s*)?(\\d{1,2})\\s*(?:월|[.\\-/])\\s*(\\d{1,2})\\s*일?\\s*(부터|까지|시험)");

    /**
     * 질문 속 공부 기간: "11월 20일부터", "2027-01-10까지", "3월 20일 시험".
     * 연도가 없으면 올해, 이미 지난 날짜면 내년으로 본다. 시작이 끝보다 늦으면 둘 다 읽지 않는다.
     */
    public static Period dates(String message, LocalDate today) {
        LocalDate start = null, end = null;
        Matcher m = DATE.matcher(message);
        while (m.find()) {
            int month = Integer.parseInt(m.group(2)), day = Integer.parseInt(m.group(3));
            LocalDate date;
            try {
                date = LocalDate.of(m.group(1) == null ? today.getYear() : Integer.parseInt(m.group(1)), month, day);
                if (m.group(1) == null && date.isBefore(today)) date = LocalDate.of(today.getYear() + 1, month, day);
            } catch (DateTimeException e) {
                continue;   // 2월 30일 같은 날짜
            }
            if ("부터".equals(m.group(4))) start = date;
            else end = date;
        }
        if (start != null && end != null && !start.isBefore(end)) return new Period(null, null);
        return new Period(start, end);
    }

    // ------------------------------------------------------------------
    // 하루 공부시간
    // ------------------------------------------------------------------

    static boolean validDaily(Integer n) {
        return n != null && n >= ChatAssistant.MIN_DAILY && n <= ChatAssistant.MAX_DAILY;
    }

    /** "2시간", "1시간 30분", "2시간 반", "1.5시간", "90분". 그룹: 시간, 반, 분, 분만. (앞에 다른 그룹을 두지 않는다) */
    private static final String AMOUNT =
            "(?:(\\d{1,2}(?:\\.\\d)?)\\s*시간\\s*(?:(반)(?!복)|(\\d{1,3})\\s*분)?|(\\d{1,3})\\s*분)";
    private static final Pattern AMOUNT_ANYWHERE = Pattern.compile(AMOUNT);
    private static final List<Pattern> DAILY = List.of(
            Pattern.compile("(?:하루|매일|일일)\\s*(?:에|당|평균)?\\s*(?:약\\s*)?" + AMOUNT),
            Pattern.compile(AMOUNT + "\\s*씩"));

    private static int minutesOf(Matcher m) {
        int minutes = m.group(1) == null ? 0 : (int) Math.round(Double.parseDouble(m.group(1)) * 60);
        if (m.group(2) != null) minutes += 30;
        String rest = m.group(3) != null ? m.group(3) : m.group(4);
        return minutes + (rest == null ? 0 : Integer.parseInt(rest));
    }

    /**
     * 질문 속 하루 공부시간(분): "하루 2시간", "매일 1시간 30분", "90분씩", "하루 2시간 반".
     * "총 100시간" 같은 전체 예산은 읽지 않고, 30~960분을 벗어나면 null.
     */
    public static Integer dailyMinutes(String message) {
        for (Pattern pattern : DAILY) {
            Matcher m = pattern.matcher(message);
            while (m.find()) {
                int minutes = minutesOf(m);
                if (validDaily(minutes)) return minutes;
            }
        }
        return null;
    }

    // ------------------------------------------------------------------
    // 공부 요일 (1=월 … 7=일)
    // ------------------------------------------------------------------

    private static final String DAY_LETTERS = "월화수목금토일";
    private static final String DAY_JOIN = ",|·|/|이랑|랑|하고|과|와|및";
    /**
     * "화요일", 또는 요일 한 글자. 한 글자는 뒤에 다른 요일·조사·띄어쓰기가 올 때만 요일로 본다
     * ("수목원", "월수입", "일정"의 글자는 요일이 아니다).
     */
    private static final String DAY = "(?:[" + DAY_LETTERS + "]요일|[" + DAY_LETTERS + "](?=[" + DAY_LETTERS
            + "]|\\s|$|[.!?~\\-]|" + DAY_JOIN + "|은|는|이|가|에|엔|만|도|마다|밖에|빼|제외|말고|까지|부터))";
    /** 요일을 말한 자리: "주말", "월~금", "월수금", "화요일이랑 목요일". 그룹 1·2는 범위의 처음·끝. */
    private static final Pattern DAY_GROUPS = Pattern.compile("주말|평일|주중|매일|날마다"
            + "|(?<![가-힣0-9])([" + DAY_LETTERS + "])(?:요일)?\\s*(?:~|-|부터|에서)\\s*(?=" + DAY + ")(["
            + DAY_LETTERS + "])(?:요일)?(?:\\s*까지)?"
            + "|(?<![가-힣0-9])" + DAY + "(?:(?:\\s*(?:" + DAY_JOIN + ")\\s*|\\s+)?" + DAY + ")*");
    /** 요일 뒤에 온 말로 되는 날인지 안 되는 날인지 가린다. */
    private static final Pattern DAY_OFF = Pattern.compile(
            "안\\s*(?:돼|되|됨|됩|될|된|해|함|할|합)|못\\s*(?:해|하|함|합|할)|불가|빼|제외|말고|쉬|쉴|쉽|힘들|어렵|어려|없|바쁘|바빠");
    private static final Pattern DAY_ON = Pattern.compile("만(?!큼)|가능|돼|되|됨|됩|할\\s*수|공부|괜찮|비어|한가|\\d\\s*(?:시간|분)");
    private static final Pattern CLAUSE_END = Pattern.compile("는데|지만|고\\s|[,.!?\\n]");
    private static final Pattern ALSO = Pattern.compile("^\\s*에?도");
    private static final Set<Integer> ALL_DAYS = Set.of(1, 2, 3, 4, 5, 6, 7);

    /** 요일을 말한 자리: 어느 요일인지, 그리고 그 요일에 대해 이어서 한 말(다음 요일 이야기 전, 같은 절 안) */
    private record DayMention(Set<Integer> days, String tail) {
    }

    private static List<DayMention> dayMentions(String message) {
        List<Set<Integer>> groups = new ArrayList<>();
        List<Integer> starts = new ArrayList<>(), ends = new ArrayList<>();
        Matcher m = DAY_GROUPS.matcher(message);
        while (m.find()) {
            String text = m.group();
            Set<Integer> days = new TreeSet<>();
            if (text.equals("주말")) {
                days.addAll(List.of(6, 7));
            } else if (text.equals("평일") || text.equals("주중")) {
                days.addAll(List.of(1, 2, 3, 4, 5));
            } else if (text.equals("매일") || text.equals("날마다")) {
                days.addAll(ALL_DAYS);
            } else if (m.group(1) != null) {
                int from = DAY_LETTERS.indexOf(m.group(1)), to = DAY_LETTERS.indexOf(m.group(2));
                if (from == to) continue;
                // "금~월"처럼 주를 넘어가는 범위도 읽는다.
                days.add(from + 1);
                for (int i = from; i != to; ) {
                    i = (i + 1) % 7;
                    days.add(i + 1);
                }
            } else {
                String letters = text.replace("요일", "").chars()
                        .filter(c -> DAY_LETTERS.indexOf(c) >= 0)
                        .collect(StringBuilder::new, StringBuilder::appendCodePoint, StringBuilder::append).toString();
                // "일일 2시간", "금일"은 요일이 아니고, 한 글자만 쓴 "일"·"수"는 다른 말일 수 있다.
                if (!text.contains("요일") && (letters.length() < 2 || text.equals("일일") || text.equals("금일")))
                    continue;
                for (char c : letters.toCharArray()) days.add(DAY_LETTERS.indexOf(c) + 1);
            }
            groups.add(days);
            starts.add(m.start());
            ends.add(m.end());
        }
        List<DayMention> mentions = new ArrayList<>();
        for (int i = 0; i < groups.size(); i++) {
            int end = i + 1 < groups.size() ? starts.get(i + 1) : message.length();
            if (end > ends.get(i) + 18) end = ends.get(i) + 18;
            String tail = message.substring(ends.get(i), end);
            Matcher cut = CLAUSE_END.matcher(tail);
            mentions.add(new DayMention(groups.get(i), cut.find() ? tail.substring(0, cut.start()) : tail));
        }
        return mentions;
    }

    /**
     * 질문 속 공부 요일: "월수금만 가능", "주말은 안 돼", "화요일이랑 목요일 빼고".
     * 되는 요일을 말하면 그 요일만, 안 되는 요일만 말하면 나머지 요일을 돌려준다.
     * 요일 이야기가 없거나 되는지 안 되는지 알 수 없으면 null.
     */
    public static Set<Integer> weekdays(String message) {
        Set<Integer> on = new TreeSet<>(), off = new TreeSet<>();
        boolean also = false;
        for (DayMention mention : dayMentions(message)) {
            if (DAY_OFF.matcher(mention.tail()).find()) {
                off.addAll(mention.days());
            } else if (DAY_ON.matcher(mention.tail()).find()) {
                on.addAll(mention.days());
                // "주말에도 가능"은 주말만 된다는 뜻이 아니다.
                if (ALSO.matcher(mention.tail()).find()) also = true;
            }
        }
        if (on.isEmpty() && off.isEmpty()) return null;
        Set<Integer> days = new TreeSet<>(on.isEmpty() || also ? ALL_DAYS : on);
        days.removeAll(off);
        return days.isEmpty() ? null : days;
    }

    /**
     * 질문 속 요일별 공부시간(요일 → 분): "평일엔 2시간, 주말엔 4시간", "월수금 1시간 토요일 3시간".
     * 요일마다 다른 시간을 둘 이상 말했을 때만 읽는다. "월수금 하루 2시간"처럼 시간이 하나면
     * 요일과 하루 시간으로 따로 읽으므로 null.
     */
    public static Map<Integer, Integer> weekdayMinutes(String message) {
        Map<Integer, Integer> minutes = new TreeMap<>();
        Set<Integer> off = new TreeSet<>(), amounts = new TreeSet<>();
        int told = 0;
        for (DayMention mention : dayMentions(message)) {
            if (DAY_OFF.matcher(mention.tail()).find()) {
                off.addAll(mention.days());
                continue;
            }
            Matcher time = AMOUNT_ANYWHERE.matcher(mention.tail());
            if (!time.find()) continue;
            int n = minutesOf(time);
            if (!validDaily(n)) continue;
            told++;
            amounts.add(n);
            for (int day : mention.days()) minutes.put(day, n);
        }
        if (told < 2 || amounts.size() < 2) return null;
        minutes.keySet().removeAll(off);
        return minutes.isEmpty() ? null : minutes;
    }

    /**
     * 상담 도우미(LLM)가 꺼져 있거나 실패했을 때, 열려 있는 계획 카드에 반영할 요일 변경.
     * "평일 1시간, 주말 3시간"은 요일별 시간으로, "화요일은 안 돼"는 공부 요일로 읽는다. 요일 이야기가 없으면 null.
     */
    public static PlanChange weekdayChange(String message) {
        Map<Integer, Integer> perDay = weekdayMinutes(message);
        if (perDay != null) return new PlanChange(null, null, dayKeys(perDay), null);
        Set<Integer> days = weekdays(message);
        return days == null ? null : new PlanChange(null, List.copyOf(days), null, null);
    }

    private static Map<String, Integer> dayKeys(Map<Integer, Integer> perDay) {
        Map<String, Integer> keys = new LinkedHashMap<>();
        perDay.forEach((day, n) -> keys.put(String.valueOf(day), n));
        return keys;
    }

    // ------------------------------------------------------------------
    // 자격증
    // ------------------------------------------------------------------

    /**
     * 계획 카드가 알아듣는 자격증.
     *
     * @param written   필기(또는 한 번에 보는 시험)의 시험 이름 ({@link ChatAssistant#GOAL_NAMES} 의 값)
     * @param practical 실기의 시험 이름 (실기가 따로 없으면 null)
     */
    record Cert(String id, Pattern word, String written, String practical) {
    }

    private static Cert cert(String id, String regex, String written, String practical) {
        return new Cert(id, Pattern.compile(regex), written, practical);
    }

    // [12-07] 리눅스마스터 2급 1차·2차 규칙의 조각 (CERTS 보다 먼저 정해야 한다)
    /** 1차·2차 앞의 이름: "리눅스마스터", "linux master", "리마 2급", "리마2" ("리마 2차"의 2는 등급이 아니다) */
    private static final String LINUX_NAME = "(?:리눅스\\s*마스터|(?i:linux\\s*master)|리마\\s*2(?!\\s*차)(?:\\s*급)?+)";
    /** 이름 뒤의 급수 (리눅스마스터 뒤에만 붙을 수 있다. "리마 2급"은 이미 급수가 들어 있다) */
    private static final String LINUX_GRADE = "(?:\\s*2\\s*급)?\\s*";
    /** [12-07] 1급 이름: "리눅스마스터 1급", "리마1", "리마 1급" ("리마 1차"의 1은 등급이 아니다) */
    private static final String LINUX1_NAME = "(?:(?:리눅스\\s*마스터|(?i:linux\\s*master))\\s*1\\s*급|리마\\s*1(?!\\s*차)(?:\\s*급)?+)";
    /** 1차와 2차 사이의 이음말: "1차랑 2차", "1·2차", "1, 2차" */
    private static final String LINUX_AND = "\\s*(?:,|·|/|&|\\+|및|와|과|이랑|랑|하고|그리고)?\\s*";
    /** 1차와 2차를 함께 말한 경우 */
    private static final String LINUX_BOTH = "1\\s*(?:차)?" + LINUX_AND + "2\\s*차";

    /** 이름이 비슷한 자격증은 서로의 규칙에 걸리지 않는다 ("정보처리산업기사"↔정처기, "SQLP"↔SQLD, "ADP"·"DAsP"↔ADsP). */
    static final List<Cert> CERTS = List.of(
            cert("IPE", "정처기|정보\\s*처리\\s*기사", "정보처리기사 필기 (2027~)", "정보처리기사 실기"),
            cert("SQLD", "(?i)SQLD|SQL\\s*개발자", "SQLD", null),
            cert("ADSP", "(?i)ADsP|데이터\\s*분석\\s*준\\s*전문가", "ADsP", null),
            // "컴활 2급"은 2급. 급수를 말하지 않으면 1급으로 본다.
            cert("CA1", "(?:컴활|컴퓨터\\s*활용\\s*능력)(?!\\s*2\\s*급)", "컴퓨터활용능력 1급 필기", "컴퓨터활용능력 1급 실기"),
            cert("CA2", "(?:컴활|컴퓨터\\s*활용\\s*능력)\\s*2\\s*급", "컴퓨터활용능력 2급 필기", "컴퓨터활용능력 2급 실기"),
            cert("BIGDATA", "빅분기|빅데이터\\s*분석\\s*기사", "빅데이터분석기사 필기", "빅데이터분석기사 실기"),
            // [12-05] IT 자격증 11종 ([12-07] 산업안전기사·전산회계 1·2급은 IT 자격증이 아니라 뺐다 → ChatGuard 가 지원하지 않는 자격증으로 안내)
            cert("SECENG", "정보\\s*보안\\s*기사", "정보보안기사 필기", "정보보안기사 실기"),
            cert("INFOIND", "정보\\s*처리\\s*산업\\s*기사|정처산기", "정보처리산업기사 필기", "정보처리산업기사 실기"),
            cert("OFFICEIND", "사무\\s*자동화|사자산기", "사무자동화산업기사 필기", "사무자동화산업기사 실기"),
            cert("WEBDESIGN", "웹\\s*디자인|웹디기", "웹디자인개발기능사 필기", "웹디자인개발기능사 실기"),
            cert("CGRAPHIC", "컴퓨터\\s*그래픽|컴그기|컴그운", "컴퓨터그래픽기능사 필기", "컴퓨터그래픽기능사 실기"),
            // 급수를 말하지 않으면 2급으로 본다 (1급은 지원하지 않음).
            cert("NETADMIN2", "(?:네트워크\\s*관리사|네관사)(?!\\s*1\\s*급)", "네트워크관리사 2급 필기", "네트워크관리사 2급 실기"),
            // [12-07] 리눅스마스터 2급은 1차·2차를 따로 고를 수 있다. 한쪽만 말하면 그 시험, 둘 다 말하거나("1·2차")
            //         차수를 말하지 않으면 1차+2차 전체(LINUX2). 세 규칙은 같은 글자에 함께 걸리지 않는다.
            cert("LINUX2", LINUX_NAME + "(?!\\s*1\\s*급)(?!" + LINUX_GRADE + "[12]\\s*차)|"
                    + LINUX_NAME + LINUX_GRADE + LINUX_BOTH, "리눅스마스터 2급", null),
            cert("LINUX2_1", LINUX_NAME + LINUX_GRADE + "1\\s*차(?!" + LINUX_AND + "2\\s*차)", "리눅스마스터 2급 1차", null),
            cert("LINUX2_2", LINUX_NAME + LINUX_GRADE + "2\\s*차", "리눅스마스터 2급 2차", null),
            // [12-07] 리눅스마스터 1급은 차수를 말했을 때만 (1차 필기 / 2차 실기). 차수가 없으면 상담 흐름이 묻는다
            cert("LINUX1_1", LINUX1_NAME + "\\s*(?:1\\s*차|필기)", "리눅스마스터 1급 1차", null),
            cert("LINUX1_2", LINUX1_NAME + "\\s*(?:2\\s*차|실기|작업형)", "리눅스마스터 1급 2차", null),
            cert("SQLP", "(?i)(?<![A-Za-z])SQLP(?![A-Za-z])|SQL\\s*전문가", "SQLP", null),
            cert("ADP", "(?i)(?<![A-Za-z])ADP(?![A-Za-z])|데이터\\s*분석\\s*전문가", "ADP 필기", "ADP 실기"),
            cert("DASP", "(?i)(?<![A-Za-z])DAsP(?![A-Za-z])|데이터\\s*아키텍처\\s*준\\s*전문가", "DAsP", null),
            cert("AWSSAA", "(?i)(?<![A-Za-z])AWS(?![A-Za-z])|(?<![A-Za-z])SAA(?![A-Za-z])|솔루션스?\\s*아키텍트",
                    "AWS SAA", null));

    private static Cert certOf(String id) {
        return CERTS.stream().filter(c -> c.id().equals(id)).findFirst().orElseThrow();
    }

    /** 시험 이름이 어느 자격증의 것인가 (모르면 그 이름 그대로) */
    private static String certIdOfExam(String name) {
        for (Cert cert : CERTS)
            if (cert.written().equals(name) || name.equals(cert.practical())) return cert.id();
        return name;
    }

    /** 질문에 자격증 이름이 나온 자리 */
    private record Mention(Cert cert, int start, int end) {
    }

    private static List<Mention> mentions(String message) {
        List<Mention> found = new ArrayList<>();
        for (Cert cert : CERTS) {
            Matcher m = cert.word().matcher(message);
            while (m.find()) found.add(new Mention(cert, m.start(), m.end()));
        }
        found.sort(Comparator.comparingInt(Mention::start));
        return found;
    }

    /** 지원 자격증 이름이 나온 자리들 {시작, 끝} ({@link ChatGuard#unsupportedCert} 가 이 자리는 빼고 본다) */
    static List<int[]> mentionSpans(String message) {
        return mentions(message).stream().map(m -> new int[]{m.start(), m.end()}).toList();
    }

    /** 질문에 나온 자격증과 시험구분 */
    public record CertAsk(String id, boolean written, boolean practical) {
    }

    /**
     * 질문에 나온 자격증과 시험구분 (나온 순서).
     * 시험구분은 그 자격증 이름부터 다음 자격증 이름 전까지의 글에서 찾는다.
     * 붙여 말하지 않은 자격증은 질문 전체에 "실기"만 있으면 실기, 아니면 필기.
     */
    public static List<CertAsk> certs(String message) {
        List<Mention> found = mentions(message);
        boolean onlyPractical = message.contains("실기") && !message.contains("필기");        Map<String, boolean[]> wanted = new LinkedHashMap<>();   // id → {필기, 실기}
        for (int i = 0; i < found.size(); i++) {
            Mention mention = found.get(i);
            String part = message.substring(i == 0 ? 0 : mention.start(),
                    i + 1 < found.size() ? found.get(i + 1).start() : message.length());
            boolean[] types = wanted.computeIfAbsent(mention.cert().id(), k -> new boolean[2]);
            types[0] |= part.contains("필기");
            types[1] |= part.contains("실기") && mention.cert().practical() != null;
        }
        List<CertAsk> asks = new ArrayList<>();
        wanted.forEach((id, types) -> {
            if (types[0] || types[1]) asks.add(new CertAsk(id, types[0], types[1]));
            else if (onlyPractical && certOf(id).practical() != null) asks.add(new CertAsk(id, false, true));
            else asks.add(new CertAsk(id, true, false));
        });
        return asks;
    }

    // 이름 뒤의 급수("컴활 1급", "네트워크관리사 2급")는 시간이 아니므로 건너뛴다.
    private static final Pattern EXAM_TIME = Pattern.compile("^\\s*(?:[1-9]\\s*급)?[^\\d,.·/]{0,24}?" + AMOUNT);
    /** 이름 뒤에 이음말만 있고 바로 다음 자격증 이름이 오는 경우 */
    private static final Pattern JOINED = Pattern.compile(
            "^\\s*(?:[1-9]\\s*급)?\\s*(?:필기|실기)?\\s*(?:,|·|/|&|\\+|이랑|랑|하고|과|와|및|그리고)?\\s*$");
    private static final Pattern EACH_WORD = Pattern.compile("각각|각자|따로|둘\\s*다|셋\\s*다");

    /**
     * 질문 속 자격증별 하루 시간(자격증 id → 분): "SQLD 1시간, 정처기는 하루 2시간".
     * 자격증 이름 뒤(다음 자격증 이름 전, 같은 절 안)에 적힌 시간을 그 자격증의 것으로 본다.
     * "정처기랑 SQLD 각각 1시간씩", "정처기 2시간, SQLD랑 ADsP는 1시간씩"처럼 이름을 이어 말하고
     * 시간을 한 번만 적었으면 이어 말한 자격증도 같은 시간으로 읽는다. 다만 "정처기랑 SQLD 하루 2시간"은
     * 둘이 나눠 쓰는 하루 총 시간일 수 있으므로 뒤 자격증에만 적는다 (하루 총 시간으로 읽게 된다).
     */
    public static Map<String, Integer> examMinutes(String message) {
        List<Mention> found = mentions(message);
        Map<String, Integer> minutes = new LinkedHashMap<>();
        // 시간을 적은 자리마다: 그 앞에 이어 말한 자격증들, 시간, "각각"이라고 했는가.
        record Group(List<String> ids, int n, boolean each) {
        }
        List<Group> groups = new ArrayList<>();
        List<String> waiting = new ArrayList<>();
        for (int i = 0; i < found.size(); i++) {
            Mention mention = found.get(i);
            int end = i + 1 < found.size() ? found.get(i + 1).start() : message.length();
            String rest = message.substring(mention.end(), end);
            Matcher m = EXAM_TIME.matcher(rest);
            Integer n = m.find() ? minutesOf(m) : null;
            if (!validDaily(n)) {
                if (i + 1 < found.size() && JOINED.matcher(rest).find()) waiting.add(mention.cert().id());
                else waiting = new ArrayList<>();
                continue;
            }
            minutes.putIfAbsent(mention.cert().id(), n);
            String near = rest.substring(0, Math.min(rest.length(), m.end() + 8));
            groups.add(new Group(waiting, n, EACH_WORD.matcher(near).find()));
            waiting = new ArrayList<>();
        }
        for (Group group : groups) {
            // "각각"이라고 했거나, 다른 자격증에도 따로 시간을 적어 자격증별 시간인 것이 분명할 때만 나눠 준다.
            if (!group.each() && groups.size() < 2) continue;
            for (String id : group.ids()) minutes.putIfAbsent(id, group.n());
        }
        return minutes;
    }

    // ------------------------------------------------------------------
    // 계획 카드의 처음 값
    // ------------------------------------------------------------------

    private static final Pattern BUDGET = Pattern.compile("총\\s*(\\d{1,4})\\s*시간");

    /**
     * 질문에서 계획 카드의 처음 값을 만든다.
     *
     * @param goals       상담 도우미가 질문에서 읽은 시험 이름 (없으면 null·빈 목록 → 질문 글에서 직접 찾는다).
     *                    "에스큐엘디", "빅분기 준비"처럼 찾는 말 목록에 없는 표현도 이 값으로 읽힌다
     * @param goalMinutes 상담 도우미가 읽은 시험 이름 → 하루 시간(분) (없으면 null)
     * @return 질문에서 지원하는 자격증을 찾지 못하면 null
     */
    public static PlanSetup setup(String message, List<String> goals, Map<String, Integer> goalMinutes,
                                  LocalDate today) {
        List<String> named = goals == null ? List.of()
                : ChatAssistant.GOAL_NAMES.stream().filter(goals::contains).toList();
        List<CertAsk> asking = named.isEmpty() ? certs(message) : List.of();

        // 카드에 넣을 시험 이름 → 그 시험이 질문의 어느 자격증에 해당하는가
        Map<String, String> active = new LinkedHashMap<>();
        if (!named.isEmpty()) {
            for (String name : named) active.put(name, certIdOfExam(name));
        } else {
            for (String name : ChatAssistant.GOAL_NAMES) {
                for (CertAsk ask : asking) {
                    Cert cert = certOf(ask.id());
                    if (ask.written() && cert.written().equals(name)
                            || ask.practical() && name.equals(cert.practical())) {
                        active.put(name, ask.id());
                        break;
                    }
                }
            }
        }
        if (active.isEmpty()) return null;

        // 자격증마다 시간이 적혀 있으면 나눠 넣고, 아니면 하루 총 시간으로 읽는다.
        // 한 자격증의 필기·실기를 함께 고르면 어느 쪽 시간인지 알 수 없어 나누지 않는다.
        Map<String, Integer> each = examMinutes(message);
        // 상담 도우미가 시험마다 시간을 읽어 줬으면 그 값을 쓴다 (이름을 틀리게 써도 읽힌다).
        Map<String, Integer> told = named.isEmpty() || goalMinutes == null || goalMinutes.isEmpty() ? null : goalMinutes;
        Map<String, Integer> own = new LinkedHashMap<>();
        int ownTotal = 0;
        for (Map.Entry<String, String> exam : active.entrySet()) {
            Integer n = told != null ? (validDaily(told.get(exam.getKey())) ? told.get(exam.getKey()) : null)
                    : each.get(exam.getValue());
            if (n != null) {
                own.put(exam.getKey(), n);
                ownTotal += n;
            }
        }
        boolean oneEach = active.size() >= 2
                // 상담 도우미가 시험마다 읽어 준 시간은 필기·실기를 함께 골라도 어느 쪽 것인지 분명하다.
                && (told != null || new LinkedHashSet<>(active.values()).size() == active.size())
                && ownTotal <= ChatAssistant.MAX_DAILY;
        boolean divided = oneEach && own.size() == active.size();
        // 둘 이상에는 시간을 적고 일부만 빠뜨렸으면, 적은 것은 넣어 두고 빠진 자격증만 카드에서 묻는다
        // (첫 번째 시간을 하루 총 시간으로 잘못 읽지 않는다).
        boolean partly = oneEach && !divided && own.size() >= 2;
        // "평일 2시간, 주말 4시간"처럼 요일마다 다른 시간을 말했으면 요일별 시간으로 넣는다.
        Map<Integer, Integer> perDay = divided || partly ? null : weekdayMinutes(message);
        Integer daily = divided ? Integer.valueOf(ownTotal)
                : partly ? null
                : perDay != null ? perDay.values().stream().max(Integer::compare).orElseThrow()
                : dailyMinutes(message);
        // "월수금만 가능", "주말은 안 돼"처럼 요일을 말했으면 공부할 요일에 먼저 넣는다.
        Set<Integer> days = perDay != null ? perDay.keySet() : weekdays(message);
        Period asked = dates(message, today);
        Matcher budget = BUDGET.matcher(message);
        return new PlanSetup(List.copyOf(active.keySet()), daily,
                divided || partly ? own : null,
                days == null ? null : List.copyOf(days),
                perDay == null ? null : dayKeys(perDay),
                Objects.toString(asked.start(), null), Objects.toString(asked.end(), null),
                budget.find() ? Integer.valueOf(budget.group(1)) : null);
    }
}
