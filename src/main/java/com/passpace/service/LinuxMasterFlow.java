package com.passpace.service;

import com.passpace.dto.chat.ChatDtos.ChatTurn;
import com.passpace.dto.chat.ChatDtos.PlanPeriod;

import java.time.LocalDate;
import java.util.ArrayList;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;
import java.util.regex.Matcher;
import java.util.regex.Pattern;

/**
 * [동건 · 12-07] 리눅스마스터 상담 흐름: 등급(1급/2급) → 차수(1차/2차) → 확정 문장 → 학습계획 카드.
 *
 * <p>"리마", "리눅스마스터"처럼 등급·차수 없이 말하면 한쪽 정보로 단정하지 않고 빠진 것만 차례로 묻는다.
 * 이미 말한 등급·차수는 같은 대화의 앞 글에서 읽어 다시 묻지 않고, 사용자가 바꾸면 새 값으로 이어 간다.
 * 등급·차수가 정해지면 확인을 묻지 않고 "리눅스마스터 N급 N차 시험으로 학습계획을 만들게요."와 함께 카드를 연다.
 * 정보 질문(응시료·일정 등)은 먼저 답하고, 남은 질문이나 카드로 돌아온다. 안내문만으로 끝나는 답은 없다.
 * 하루 시간·요일·기간·이해도는 카드가 묻고, 이 흐름에서 사용자가 이미 말한 값은 카드에 미리 채운다(context).
 * 1급은 합격 후기 자료가 모이기 전이라 잠정 기준시간으로 계획한다.
 *
 * <p>이 클래스는 상태를 갖지 않는다. 앞 대화와 이번 질문을 받아 할 일({@link Decision})만 돌려준다.
 * 어느 단계인지는 앞 답에 들어 있는 문장(MARK_*)으로 안다.
 */
public final class LinuxMasterFlow {

    private LinuxMasterFlow() { }

    public enum Round { FIRST, SECOND, BOTH }

    /** 지금까지 정해진 등급(1·2, 모르면 null)과 차수(모르면 null) */
    public record State(Integer grade, Round round) {
        static final State EMPTY = new State(null, null);

        State withGrade(int g) {
            return grade != null && grade == g ? this : new State(g, null);   // 등급이 바뀌면 차수는 다시 정한다
        }

        State withRound(Round r) {
            return new State(grade, r);
        }

        boolean complete() {
            return grade != null && round != null;
        }
    }

    public enum Action {
        /** 등급을 묻는다 */ ASK_GRADE,
        /** 차수를 묻는다 */ ASK_ROUND,
        /** 확정 문장과 함께 계획 카드를 연다 */ OPEN_CARD,
        /**
         * 시험 정보 질문: 상담 도우미(LLM)가 note 를 참고해 답하고, 앱이 suffix(남은 질문)를 붙인다.
         * exams 가 있으면(등급·차수가 정해졌으면) 답 뒤에 확정 문장과 계획 카드로 돌아간다.
         */
        ANSWER_INFO
    }

    /**
     * @param text   Java 가 그대로 보낼 답 (OPEN_CARD 는 확정 문장, ANSWER_INFO 는 LLM 을 쓸 수 없을 때 대신 보낼 답)
     * @param note   ANSWER_INFO 일 때 상담 도우미에게 줄 자료 (그 밖에는 null)
     * @param suffix ANSWER_INFO 일 때 LLM 답 뒤에 붙일 다음 단계 글 (남은 질문 또는 확정 문장)
     * @param exams  카드를 열 때 넣을 시험 이름 (카드를 열지 않으면 null)
     * @param periods "둘 다"일 때 시험 이름 → 공부 기간 (1차 먼저, 1차 시험 다음 날부터 2차)
     * @param context 카드에 미리 채울 값(하루 시간 등)을 읽을 글: 이 흐름에서 사용자가 한 말 전체
     */
    public record Decision(Action action, State state, String text, String note, String suffix,
                           List<String> exams, Map<String, PlanPeriod> periods, String context) {
        public boolean opensCard() {
            return exams != null && !exams.isEmpty();
        }
    }

    // ------------------------------------------------------------------
    // 기준 자료 (답은 이 값만 쓴다. 2급 과목의 차수별 배분은 공식 확인 전이라 "알려진 배분"으로 적는다)
    // ------------------------------------------------------------------

    /** 시험 하나의 안내 값 (goal = 계획 카드의 시험 이름) */
    record Exam(String goal, String label, String method, String fee, String pass, String subjects) { }

    static final Exam G2_FIRST = new Exam("리눅스마스터 2급 1차", "2급 1차(필기, 온라인 비대면)",
            "사지선다 50문항·60분", "22,000원", "60점 이상", "리눅스 일반");
    static final Exam G2_SECOND = new Exam("리눅스마스터 2급 2차", "2급 2차(필기, 시험장)",
            "사지선다 80문항·100분", "44,000원", "60점 이상, 과목당 40% 미만 과락", "리눅스 운영 및 관리, 리눅스 활용");
    static final Exam G1_FIRST = new Exam("리눅스마스터 1급 1차", "1급 1차(필기)",
            "사지선다 100문항·100분", "55,000원", "60점 이상, 과목당 40% 미만 과락",
            "리눅스 실무의 이해, 리눅스 시스템 관리, 네트워크 및 서비스의 활용");
    static final Exam G1_SECOND = new Exam("리눅스마스터 1급 2차", "1급 2차(실기)",
            "단답·서술 10문항(40%) + 작업형 실기 5~7문항(60%)·100분", "77,000원", "60점 이상",
            "실기 (서버 설정 작업형 중심, 공식 과목 표기는 확인 중)");

    private static final String COMMON = "2차는 1차에 합격해야 볼 수 있어요(성적 공개일부터 2년 이내).";

    /** 상담 도우미에게 주는 기준 자료 (이 값만 쓰게 한다) */
    static final String REFERENCE = "[리눅스마스터 기준 자료] 아래 값만 쓰고 숫자를 지어내지 마세요.\n"
            + line(G2_FIRST) + line(G2_SECOND) + line(G1_FIRST) + line(G1_SECOND)
            + "- 공통: 2차는 1차 합격자만, 성적 공개일부터 2년 이내 응시\n"
            + "- 2급 과목의 차수별 배분(1차 리눅스 일반, 2차 운영 및 관리·활용)은 공식 확인 전의 알려진 배분이라고 말하세요.\n"
            + "- 2급에는 실기가 없습니다(1차·2차 모두 사지선다 필기). 실기는 1급 2차에만 있습니다.\n"
            + "- 1급 학습계획의 공부시간은 합격 후기 자료가 모이기 전의 잠정 기준(1차 100시간, 2차 60시간)입니다.\n"
            + "- 합격률: 차수별 공식 통계가 없습니다. 차수별 퍼센트를 만들지 말고, [자격증 정보]에 합격률이 있으면 "
            + "그것을 연도별 최종 취득률로만 말하고, 없으면 자료에 없다고 하세요.\n"
            + "- 일정: 1차·2차의 접수·시험·발표를 섞지 말고 따로 말하세요 ([자격증 정보]의 리눅스마스터 2급 1차·2급 2차·1급 항목).\n";

    private static String line(Exam e) {
        return "- " + e.label() + ": " + e.method() + ", 응시료 " + e.fee() + ", 합격 " + e.pass() + ", 과목 " + e.subjects() + "\n";
    }

    // ------------------------------------------------------------------
    // 질문 문장 (앞 답에 이 문장이 있으면 그 단계의 답으로 읽는다)
    // ------------------------------------------------------------------

    static final String MARK_GRADE = "리눅스마스터 1급과 2급 중 어떤 시험을 준비하시나요?";
    static final String MARK_ROUND2 = "리눅스마스터 2급 1차와 2차 중 어느 시험을 준비하시나요?";
    static final String MARK_ROUND1 = "리눅스마스터 1급 1차(필기)와 2차(실기) 중 어느 시험을 준비하시나요?";
    /** 확정 문장의 끝 ("리눅스마스터 2급 1차 시험으로 학습계획을 만들게요.") */
    static final String MARK_CARD = "시험으로 학습계획을 만들게요.";

    static final String GRADE_QUESTION = MARK_GRADE + "\n"
            + "1. 1급: 심화, 1차 필기 + 2차 실기(작업형)\n"
            + "2. 2급: 입문용, 1·2차 모두 사지선다 필기\n"
            + "번호나 '2급'처럼 답해 주세요.";

    static final String ROUND2_QUESTION = MARK_ROUND2 + "\n"
            + "1. 1차 · 리눅스 일반 (온라인 사지선다 50문항·60분)\n"
            + "2. 2차 · 리눅스 운영 및 관리, 리눅스 활용 (시험장 사지선다 80문항·100분)\n"
            + "과목은 알려진 배분이에요. " + COMMON;

    static final String ROUND1_QUESTION = MARK_ROUND1 + "\n"
            + "1. 1차 필기 · " + G1_FIRST.subjects() + " (사지선다 100문항·100분)\n"
            + "2. 2차 실기 · 단답·서술 + 작업형 실기 (100분)\n"
            + COMMON;

    // ------------------------------------------------------------------
    // 읽기
    // ------------------------------------------------------------------

    /** "리마"(리마인드·리마스터 제외), "리눅스마스터", "리눅스 마스터", "linux master" */
    private static final Pattern NAME = Pattern.compile(
            "(?i)(?<![가-힣A-Za-z])(?:리눅스\\s*마스터|linux\\s*master|리마(?!인드|스터|인더))");
    /** 이름 바로 뒤의 등급: "리마2", "리마 1", "리눅스마스터 2급" ("1차"의 1은 등급이 아니다) */
    private static final Pattern NAME_GRADE = Pattern.compile(NAME.pattern() + "\\s*([12])\\s*(?:급|(?![0-9차]))");
    /** 등급만 따로: "2급으로", "1급이요" */
    private static final Pattern GRADE_WORD = Pattern.compile("(?<![0-9])([12])\\s*급");
    private static final Pattern ROUND_WORD = Pattern.compile("(?<![0-9])([12])\\s*차");
    private static final Pattern BOTH = Pattern.compile(
            "둘\\s*다|(?<![0-9])1\\s*차?\\s*(?:,|·|/|&|\\+|및|와|과|이랑|랑|하고|그리고)\\s*2\\s*차|1\\s*·\\s*2\\s*차");
    /** 앞 질문에 번호로만 답한 경우 ("2", "2번", "1급", "2차요") */
    private static final Pattern NUMBER_ONLY = Pattern.compile("^\\s*([12])\\s*(?:번|급|차)?\\s*(?:이요|요|으로|로)?\\s*[.!]?\\s*$");
    /** 시험 정보 질문 (이런 말이 있으면 먼저 답하고 다음 단계로 돌아온다) */
    private static final Pattern INFO = Pattern.compile(
            "응시료|비용|얼마|문항|몇\\s*문제|시험\\s*시간|몇\\s*분|일정|언제|접수|발표|합격률|취득률|합격\\s*기준|커트|과락|몇\\s*점"
                    + "|실기\\s*(?:있|없|도|는|가|이|시험)|작업형\\s*(?:있|없|이|은|는)|응시\\s*자격|자격\\s*요건|조건|난이도|어려|쉬워"
                    + "|공부\\s*(?:법|방법)|차이|유효|과목|어떻게\\s*봐|장소|어디서");
    /** "하루 2시간", "계획 짜줘" 같은 계획 조건은 정보 질문이 아니다 (카드에 채운다) */
    private static final Pattern PLAN_WORDS = Pattern.compile("계획|플랜|스케줄|추천|짜\\s*줘|세워\\s*줘|만들어\\s*줘");

    public static boolean mentionsLinux(String text) {
        return text != null && NAME.matcher(text).find();
    }

    /** 앞 답이 어느 단계의 질문이었나 (아니면 null) */
    static String markOf(String assistantText) {
        if (assistantText == null) return null;
        for (String mark : List.of(MARK_GRADE, MARK_ROUND2, MARK_ROUND1, MARK_CARD))
            if (assistantText.contains(mark)) return mark;
        return null;
    }

    private static boolean asking(String mark) {
        return mark != null && !MARK_CARD.equals(mark);
    }

    /** 한 사용자 글을 읽어 상태를 바꾼다 */
    static State apply(State s, String text, String mark) {
        if (text == null) return s;
        Matcher named = NAME_GRADE.matcher(text);
        if (named.find()) s = s.withGrade(Integer.parseInt(named.group(1)));
        else {
            Matcher g = GRADE_WORD.matcher(text);
            if (g.find()) s = s.withGrade(Integer.parseInt(g.group(1)));
        }
        Matcher number = NUMBER_ONLY.matcher(text);
        if (number.find()) {
            int n = Integer.parseInt(number.group(1));
            if (MARK_GRADE.equals(mark)) return s.withGrade(n);
            if ((MARK_ROUND2.equals(mark) || MARK_ROUND1.equals(mark)) && s.grade() != null)
                return s.withRound(n == 1 ? Round.FIRST : Round.SECOND);
        }
        // 등급 숫자("리마2", "2급")를 지운 뒤 차수를 찾는다 ("리마2 2차" → 2차)
        String rest = NAME_GRADE.matcher(text).replaceAll(" ");
        rest = GRADE_WORD.matcher(rest).replaceAll(" ");
        if (BOTH.matcher(rest).find()) return s.withRound(Round.BOTH);
        Matcher r = ROUND_WORD.matcher(rest);
        if (r.find()) return s.withRound("1".equals(r.group(1)) ? Round.FIRST : Round.SECOND);
        if (s.grade() != null && s.grade() == 2 && rest.contains("온라인") && !INFO.matcher(rest.replace("온라인", "")).find())
            return s.withRound(Round.FIRST);
        if (s.grade() != null && s.grade() == 1 && !INFO.matcher(rest).find()) {
            if (rest.contains("필기")) return s.withRound(Round.FIRST);
            if (rest.contains("실기") || rest.contains("작업형")) return s.withRound(Round.SECOND);
        }
        return s;
    }

    /** 앞 대화를 읽은 결과: 정해진 등급·차수와, 이 흐름에서 사용자가 한 말 */
    record Past(State state, List<String> said) { }

    /** 앞 대화에서 정해진 등급·차수 (리눅스마스터 이야기가 아닌 글은 건너뛰고, 다른 자격증 이야기로 넘어가면 지운다) */
    static Past past(List<ChatTurn> turns) {
        State s = State.EMPTY;
        List<String> said = new ArrayList<>();
        String mark = null;
        for (ChatTurn t : turns == null ? List.<ChatTurn>of() : turns) {
            if (t == null || t.content() == null) continue;
            if ("assistant".equals(t.role())) {
                mark = markOf(t.content());
                continue;
            }
            if (mentionsLinux(t.content()) || mark != null) {
                s = apply(s, t.content(), mark);
                said.add(t.content());
            } else if (!ChatPlanQuestion.certs(t.content()).isEmpty()) {
                s = State.EMPTY;
                said.clear();
            }
        }
        return new Past(s, said);
    }

    static State stateFrom(List<ChatTurn> turns) {
        return past(turns).state();
    }

    /** 마지막 상담 답 */
    static String lastAssistant(List<ChatTurn> turns) {
        if (turns == null) return null;
        for (int i = turns.size() - 1; i >= 0; i--)
            if ("assistant".equals(turns.get(i).role())) return turns.get(i).content();
        return null;
    }

    /**
     * 이번 질문이 리눅스마스터 상담 흐름이면 할 일, 아니면 null (평소 흐름으로).
     *
     * @param turns 이번 질문 앞의 최근 대화 (오래된 것부터)
     */
    public static Decision decide(List<ChatTurn> turns, String message, LocalDate today) {
        String mark = markOf(lastAssistant(turns));
        boolean named = mentionsLinux(message);
        if (!named && mark == null) return null;

        // 다른 지원 자격증 이야기로 넘어갔으면 이 흐름에서 빠진다 ("SQLD 계획 짜줘")
        boolean otherCert = ChatPlanQuestion.certs(message).stream().anyMatch(c -> !c.id().startsWith("LINUX"));
        Past past = past(turns);
        State before = past.state();
        State s = apply(before, message, mark);
        boolean info = INFO.matcher(PLAN_WORDS.matcher(message).replaceAll(" ")).find();

        if (!named) {
            if (otherCert) return null;
            boolean changed = !s.equals(before);
            if (MARK_CARD.equals(mark)) {
                // 카드를 연 뒤에는 등급·차수를 바꿀 때만 다시 이 흐름 ("2차로 바꿀래"). 정보 질문은 평소 상담이 답한다
                if (!changed) return null;
            } else if (!changed && !info && !NUMBER_ONLY.matcher(message).find()) {
                // 되묻는 중에 "고마워" 같은 말 → 평소 흐름으로 (질문이 아닌 엉뚱한 답이면 같은 질문을 다시)
                if (!asking(mark)) return null;
            }
        } else if (otherCert && s.complete()) {
            return null;   // "SQLD랑 리눅스마스터 2급 2차 계획" → 평소처럼 함께 카드를 연다
        }

        List<String> said = new ArrayList<>(past.said());
        said.add(message);
        String context = String.join("\n", said);

        if (s.grade() == null) {
            if (info) return answer(s, GRADE_QUESTION, null, null, context);
            return new Decision(Action.ASK_GRADE, s, GRADE_QUESTION, null, "", null, null, context);
        }
        if (s.round() == null) {
            String question = s.grade() == 2 ? ROUND2_QUESTION : ROUND1_QUESTION;
            if (info) return answer(s, question, null, null, context);
            return new Decision(Action.ASK_ROUND, s, question, null, "", null, null, context);
        }
        List<String> exams = exams(s);
        Map<String, PlanPeriod> periods = periods(s, today);
        String confirm = confirmText(s, today);
        if (info) return answer(s, confirm, exams, periods, context);
        return new Decision(Action.OPEN_CARD, s, confirm, null, "", exams, periods, context);
    }

    /** 정보 질문: 답 뒤에 다음 단계 글(next)을 붙인다. exams 가 있으면 카드도 연다 */
    private static Decision answer(State s, String next, List<String> exams, Map<String, PlanPeriod> periods, String context) {
        return new Decision(Action.ANSWER_INFO, s, next, note(s), "\n\n" + next, exams, periods, context);
    }

    /** 상담 도우미에게 주는 자료: 고른 시험 + 기준 자료 */
    static String note(State s) {
        String chosen = s.grade() == null ? "등급 미정 (1급·2급 값을 섞지 말고 따로 말하세요)"
                : "리눅스마스터 " + s.grade() + "급 " + (s.round() == null ? "(차수 미정: 1차·2차 값을 따로 말하세요)"
                : s.round() == Round.BOTH ? "1차와 2차 모두" : s.round() == Round.FIRST ? "1차" : "2차");
        return "[리눅스마스터 상담] 사용자가 고른 시험: " + chosen + ". 이 시험의 값만 답하세요. "
                + "답 끝에 다음 질문이나 학습계획 안내는 쓰지 마세요(앱이 붙입니다).\n" + REFERENCE;
    }

    // ------------------------------------------------------------------
    // 답 글
    // ------------------------------------------------------------------

    private static Exam exam(int grade, Round round) {
        if (grade == 2) return round == Round.FIRST ? G2_FIRST : G2_SECOND;
        return round == Round.FIRST ? G1_FIRST : G1_SECOND;
    }

    static List<String> exams(State s) {
        if (s.round() == Round.BOTH) return List.of(exam(s.grade(), Round.FIRST).goal(), exam(s.grade(), Round.SECOND).goal());
        return List.of(exam(s.grade(), s.round()).goal());
    }

    private static LocalDate nextExam(Exam e, LocalDate today) {
        ProvisionalExamSchedule.Suggestion s = ProvisionalExamSchedule.forGoal(e.goal(), today);
        return s == null ? null : s.targetDate();
    }

    private static String hours(Exam e) {
        StudyHoursEvidence.CertificateEstimate est = e == G2_FIRST ? StudyHoursEvidence.linuxMaster2First()
                : e == G2_SECOND ? StudyHoursEvidence.linuxMaster2Second()
                : e == G1_FIRST ? StudyHoursEvidence.linuxMaster1First() : StudyHoursEvidence.linuxMaster1Second();
        double h = est.referenceTotalHours();
        return "약 " + (h == Math.rint(h) ? String.valueOf((long) h) : String.valueOf(h)) + "시간"
                + (e.goal().contains("1급") ? " (잠정 기준: 1급 합격 후기 자료를 모으는 중)" : " (2급 전체 합격 후기 중앙값을 문항 비율로 나눈 잠정값)");
    }

    /** 확정 문장: "리눅스마스터 2급 1차 시험으로 학습계획을 만들게요." + 과목·참고 시간 한두 줄 */
    static String confirmText(State s, LocalDate today) {
        StringBuilder out = new StringBuilder();
        if (s.round() == Round.BOTH) {
            Exam first = exam(s.grade(), Round.FIRST), second = exam(s.grade(), Round.SECOND);
            LocalDate d1 = nextExam(first, today), d2 = nextExam(second, today);
            out.append("리눅스마스터 ").append(s.grade()).append("급 1차·2차 ").append(MARK_CARD).append("\n")
                    .append("- 1단계 1차 과목: ").append(first.subjects())
                    .append(d1 == null ? "" : ", 오늘부터 " + d1 + "(1차 예상 시험일)까지").append("\n")
                    .append("- 2단계 2차 과목: ").append(second.subjects())
                    .append(d1 == null || d2 == null ? "" : ", " + d1.plusDays(1) + "부터 " + d2 + "(2차 예상 시험일)까지").append("\n");
        } else {
            Exam e = exam(s.grade(), s.round());
            out.append(e.goal()).append(" ").append(MARK_CARD).append("\n")
                    .append("- 과목: ").append(e.subjects()).append(s.grade() == 2 ? " (알려진 배분)" : "").append("\n")
                    .append("- 참고 공부시간: ").append(hours(e)).append("\n");
        }
        return out.append("아래 카드에서 하루 공부시간·요일·기간·과목 이해도를 골라 주세요.").toString();
    }

    private static Map<String, PlanPeriod> periods(State s, LocalDate today) {
        if (s.round() != Round.BOTH) return null;
        Exam first = exam(s.grade(), Round.FIRST), second = exam(s.grade(), Round.SECOND);
        LocalDate d1 = nextExam(first, today), d2 = nextExam(second, today);
        if (d1 == null || d2 == null || !d2.isAfter(d1.plusDays(1))) return null;
        Map<String, PlanPeriod> periods = new LinkedHashMap<>();
        periods.put(first.goal(), new PlanPeriod(first.goal(), today.toString(), d1.toString()));
        periods.put(second.goal(), new PlanPeriod(second.goal(), d1.plusDays(1).toString(), d2.toString()));
        return periods;
    }
}
