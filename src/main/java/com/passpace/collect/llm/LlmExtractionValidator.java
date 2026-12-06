package com.passpace.collect.llm;

import com.passpace.constant.ExamType;
import com.passpace.constant.MajorType;

import java.math.BigDecimal;
import java.math.RoundingMode;
import java.util.ArrayList;
import java.util.LinkedHashSet;
import java.util.List;
import java.util.Set;
import java.util.regex.Pattern;

/**
 * [용성 · 12-06] LLM 추출값을 Java 가 다시 검사한다 (기획안 원칙: "LLM 이 뽑고 Java 가 검증한다").
 *
 *  1. 근거 구절이 본문에 정말 있는가 (공백을 빼고 비교) → 없으면 그 값은 버린다 (지어낸 값 방지)
 *  2. 과목 이름이 그 자격증의 과목 목록 안에 있는가
 *  3. 숫자가 상식 범위 안인가, 서로 모순되지 않는가
 *
 * 버린 값마다 issues 에 이유를 남긴다. 이 수와 confidence 로 다시 물을지 정한다 (LlmReviewRefiner.RecheckMode).
 */
public final class LlmExtractionValidator {

    /** 근거 구절이 이보다 짧으면 우연히 겹칠 수 있어 근거로 인정하지 않는다 (공백 뺀 글자 수) */
    static final int MIN_EVIDENCE_CHARS = 4;
    /** 버린 값이 이만큼 이상이면 다시 묻는다 */
    static final int RECHECK_ISSUES = 2;

    private LlmExtractionValidator() {
    }

    public enum Difficulty { HARD, NORMAL, EASY }

    public record ValidSubject(String subjectName, Difficulty difficulty, BigDecimal studyHours, BigDecimal ratioPercent) {
    }

    /**
     * 검사를 통과한 값만 남긴 결과. 값이 없으면 null.
     *
     * @param issues 버린 값과 이유 (사람이 읽는 짧은 문장)
     */
    public record Validated(boolean personalReview, Boolean passed, ExamType examType, MajorType majorType,
                            Integer prepDays, Integer dailyMinutes, BigDecimal totalHours,
                            List<ValidSubject> subjects, String confidence, List<String> issues) {

        /** UPPER 방식에서 상위 모델(예: Sonnet)로 한 번 더 볼지 */
        public boolean needsRecheck() {
            return lowConfidence() || droppedMany();
        }

        /** LLM 스스로 많이 애매하다고 답했는가 */
        public boolean lowConfidence() {
            return "LOW".equals(confidence);
        }

        /** 검증이 값을 2개 이상 버렸는가 (근거를 지어낸 답) */
        public boolean droppedMany() {
            return issues.size() >= RECHECK_ISSUES;
        }
    }

    public static Validated validate(LlmReviewExtraction x, String title, String text, List<String> subjectNames) {
        List<String> issues = new ArrayList<>();
        String body = normalize((title == null ? "" : title) + "\n" + (text == null ? "" : text));

        Boolean passed = switch (x.passed()) {
            case "PASS" -> Boolean.TRUE;
            case "FAIL" -> Boolean.FALSE;
            default -> null;
        };
        ExamType examType = switch (x.examType()) {
            case "WRITTEN" -> ExamType.WRITTEN;
            case "PRACTICAL" -> ExamType.PRACTICAL;
            default -> null;
        };

        // 전공: 근거 구절이 본문에 있을 때만 인정
        MajorType major = switch (x.majorType()) {
            case "MAJOR" -> MajorType.MAJOR;
            case "NON_MAJOR" -> MajorType.NON_MAJOR;
            default -> null;
        };
        if (major != null && !found(x.majorEvidence(), body)) {
            issues.add("전공 근거가 본문에 없음 → 전공 값 버림");
            major = null;
        }

        // 시간: 근거 구절 확인 → 범위 확인 → 서로 모순 확인
        Integer prepDays = x.prepDays() > 0 ? x.prepDays() : null;
        Integer dailyMinutes = x.dailyMinutes() > 0 ? x.dailyMinutes() : null;
        BigDecimal totalHours = x.totalHours() > 0 ? scale(x.totalHours()) : null;
        boolean anyTime = prepDays != null || dailyMinutes != null || totalHours != null;
        if (anyTime && !found(x.timeEvidence(), body)) {
            issues.add("시간 근거가 본문에 없음 → 시간 값 버림");
            prepDays = null;
            dailyMinutes = null;
            totalHours = null;
        }
        if (prepDays != null && prepDays > 730) {
            issues.add("준비 기간 " + prepDays + "일은 범위 밖 → 버림");
            prepDays = null;
        }
        if (dailyMinutes != null && (dailyMinutes < 10 || dailyMinutes > 960)) {
            issues.add("하루 " + dailyMinutes + "분은 범위 밖 → 버림");
            dailyMinutes = null;
        }
        if (totalHours != null && totalHours.compareTo(new BigDecimal("3000")) > 0) {
            issues.add("총 " + totalHours + "시간은 범위 밖 → 버림");
            totalHours = null;
        }
        if (totalHours != null && prepDays != null && dailyMinutes != null) {
            double possible = prepDays * dailyMinutes / 60.0;
            if (totalHours.doubleValue() > possible * 1.5 + 5) {
                issues.add("총 공부시간이 기간 × 하루 시간보다 훨씬 큼 → 총 시간 버림");
                totalHours = null;
            }
        }

        // 과목: 목록 안의 이름 + 근거 구절 확인
        Set<String> allowed = new LinkedHashSet<>(subjectNames);
        List<ValidSubject> subjects = new ArrayList<>();
        Set<String> seen = new LinkedHashSet<>();
        for (LlmReviewExtraction.Subject s : x.subjects()) {
            if (!allowed.contains(s.subjectName())) {
                issues.add("목록에 없는 과목 '" + s.subjectName() + "' → 버림");
                continue;
            }
            if (!seen.add(s.subjectName())) continue;      // 같은 과목이 두 번 오면 처음 것만
            if (!found(s.evidence(), body)) {
                issues.add("과목 '" + s.subjectName() + "' 근거가 본문에 없음 → 버림");
                continue;
            }
            Difficulty d;
            try {
                d = Difficulty.valueOf(s.difficulty());
            } catch (IllegalArgumentException e) {
                d = Difficulty.NORMAL;
            }
            d = checkDifficultyCue(d, s.evidence(), body);
            BigDecimal hours = s.studyHours() > 0 && s.studyHours() <= 999 ? scale(s.studyHours()) : null;
            BigDecimal ratio = s.ratioPercent() > 0 && s.ratioPercent() <= 100 ? scale(s.ratioPercent()) : null;
            String ratioWhy = ratio == null ? null : ratioProblem(s.ratioPercent(), s.evidence());
            if (ratioWhy != null) {
                issues.add("과목 '" + s.subjectName() + "' 비중 " + ratioWhy + " → 비중 버림");
                ratio = null;
            }
            subjects.add(new ValidSubject(s.subjectName(), d, hours, ratio));
        }
        double ratioSum = subjects.stream().filter(s -> s.ratioPercent() != null)
                .mapToDouble(s -> s.ratioPercent().doubleValue()).sum();
        if (ratioSum > 105) {
            issues.add("과목 비중 합이 " + Math.round(ratioSum) + "% → 비중 버림");
            subjects = subjects.stream()
                    .map(s -> new ValidSubject(s.subjectName(), s.difficulty(), s.studyHours(), null)).toList();
        }

        return new Validated(x.personalReview(), passed, examType, major, prepDays, dailyMinutes, totalHours,
                List.copyOf(subjects), x.confidence(), List.copyOf(issues));
    }

    static final List<String> HARD_CUES = List.of("어렵", "어려", "헷갈", "힘들", "힘든", "과락", "약해", "약했", "약한",
            "몰라", "모르", "오래걸", "막막", "까다", "고생", "애먹", "난해", "부족", "낯설", "낯선", "반타작", "감점",
            "틀렸", "틀린", "까먹", "멘붕", "생소");
    static final List<String> EASY_CUES = List.of("쉽", "쉬웠", "쉬운", "쉬워", "수월", "금방", "만점", "거저", "할만",
            "무난", "편했", "점수받기좋", "효자", "다맞", "다 맞", "어렵지않", "익숙");
    /** [12-06 3차] 근거 구절 앞뒤로 이만큼(공백 뺀 글자 수)까지 난이도 표현을 찾는다 */
    static final int CUE_WINDOW = 80;

    /** [12-06 3차] 근거 구절과 그 앞뒤 본문에서 난이도 표현을 찾는다. 근거가 본문에서 안 보이면 근거 구절만 본다 */
    static Difficulty checkDifficultyCue(Difficulty d, String evidence, String normalizedBody) {
        if (d == Difficulty.NORMAL) return d;
        String e = normalize(evidence);
        int at = e.isEmpty() || normalizedBody == null ? -1 : normalizedBody.indexOf(e);
        String around = at < 0 ? evidence
                : normalizedBody.substring(Math.max(0, at - CUE_WINDOW), Math.min(normalizedBody.length(), at + e.length() + CUE_WINDOW));
        return checkDifficultyCue(d, around);
    }

    /** [12-06 2차] 근거 구절에 난이도 표현이 없으면 HARD·EASY 를 NORMAL 로 낮춘다 (과목 언급만 있는 경우) */
    static Difficulty checkDifficultyCue(Difficulty d, String evidence) {
        if (d == Difficulty.NORMAL) return d;
        String e = normalize(evidence);
        List<String> cues = d == Difficulty.HARD ? HARD_CUES : EASY_CUES;
        for (String c : cues) {
            if (e.contains(c)) return d;
        }
        return Difficulty.NORMAL;
    }

    /** 근거 구절이 본문(공백 제거)에 들어 있는가 */
    static boolean found(String evidence, String normalizedBody) {
        String e = normalize(evidence);
        return e.length() >= MIN_EVIDENCE_CHARS && normalizedBody.contains(e);
    }

    /** 공백·따옴표 차이로 근거 대조가 어긋나지 않게 지운다 */
    static String normalize(String s) {
        if (s == null) return "";
        return s.replaceAll("[\\s\"'“”‘’`]+", "");
    }

    /** [12-06] 시험 구성을 말하는 표현 (공부 비중이 아님): 배점 · 문항 · 출제 · 만점 · "70점" */
    private static final Pattern EXAM_SHARE = Pattern.compile("배점|문항|출제|만점|\\d+\\s*점");

    /**
     * [12-06] 과목 비중은 글쓴이가 그 과목에 쓴 공부 비중을 근거 구절에 직접 적은 경우만 둔다.
     * LLM 이 시험 배점(전산회계 이론 30/실무 70)·문항 비중(SQLD 20/80)을 비중으로 넣던 문제 (12-06 실험 912줄).
     * @return 버릴 이유, 괜찮으면 null
     */
    static String ratioProblem(double ratioPercent, String evidence) {
        if (evidence == null || evidence.isBlank()) return "근거 없음";
        if (EXAM_SHARE.matcher(evidence).find()) return "시험 배점·문항 비중으로 보임";
        String n = ratioPercent == Math.rint(ratioPercent) ? String.valueOf((long) ratioPercent) : String.valueOf(ratioPercent);
        Pattern sameNumber = Pattern.compile("(?<![\\d.])" + Pattern.quote(n) + "\\s*(%|퍼센트|프로)");
        return sameNumber.matcher(evidence).find() ? null : "근거 구절에 " + n + "% 가 없음";
    }

    private static BigDecimal scale(double v) {
        return BigDecimal.valueOf(v).setScale(2, RoundingMode.HALF_UP);
    }
}
