package com.passpace.service;

import com.passpace.constant.CertScope;
import com.passpace.constant.ExamType;
import com.passpace.domain.ExtractedReview;

import java.util.Optional;
import java.util.regex.Pattern;
import java.util.LinkedHashSet;
import java.util.Set;

/**
 * [용성] 글이 어느 자격증 후기인지 판단 (기획안 7.1.1 "수집 대상 자격증만").
 * 결과는 CERTIFICATIONS.source_exam_code 값: "1320"(정보처리기사) / "SQLD" / "CA1"(컴활 1급) / "ADSP".
 * 둘 이상 나오면 제목 기준으로, 제목에도 둘 이상 있거나 없으면 판단 보류(Optional.empty).
 * "정보처리산업기사·기능사", "컴활 2급", "SQLP", "ADP"(데이터분석 전문가), 리눅스마스터는 다른 자격증이므로 제외한다.
 * [11-14] 컴활 1급·ADsP 추가. CA1·ADSP 코드는 팀 합의 전 임시값 (DB 의 CERTIFICATIONS 코드와 같아야 한다)
 * [11-26] 빅데이터분석기사(BIGDATA)·전산회계 1급(ACC1)·2급(ACC2) 추가. 다른 자격증과 함께 쓴 후기가 많아 그 자격증 구간만 잘라 판정(textFor).
 * [11-26] 산업안전기사(SAFETY)·컴활 2급(CA2) 추가 (DB 의 CERTIFICATIONS 코드와 같아야 한다).
 *         산업안전산업기사·건설안전기사는 다른 자격증이므로 지운 뒤 찾는다. 제목에 자격증이 둘 이상이면 판단 보류(기존 규칙).
 * [12-03] IT 자격증 11종 추가 (수기 자료 파일 manual_certs.json 의 코드와 같아야 한다):
 *         정보보안기사(SECENG)·정보처리산업기사(INFOIND)·사무자동화산업기사(OFFICEIND)·웹디자인개발기능사(WEBDESIGN)·
 *         컴퓨터그래픽기능사(CGRAPHIC)·네트워크관리사 2급(NETADMIN2)·리눅스마스터 2급(LINUX2)·SQLP·ADP·DAsP(DASP)·AWS SAA(AWSSAA).
 *         정보보안산업기사·네트워크관리사 1급·리눅스마스터 1급은 다른 자격증이므로 지운 뒤 찾는다.
 */
public final class CertificateDetector {

    static final String ENGINEER = "1320";
    static final String SQLD = "SQLD";
    static final String COMPUTER1 = "CA1";
    static final String ADSP = "ADSP";
    static final String SAFETY = CertScope.SAFETY;
    static final String COMPUTER2_CODE = "CA2";
    static final String BIGDATA = "BIGDATA";
    static final String ACCOUNTING1 = CertScope.ACCOUNTING1;
    static final String ACCOUNTING2 = CertScope.ACCOUNTING2;
    // [12-03] IT 자격증 11종
    static final String SECENG = "SECENG";
    static final String INFOIND = "INFOIND";
    static final String OFFICEIND = "OFFICEIND";
    static final String WEBDESIGN = "WEBDESIGN";
    static final String CGRAPHIC = "CGRAPHIC";
    static final String NETADMIN2 = "NETADMIN2";
    static final String LINUX2 = "LINUX2";
    /** [12-07] 리눅스마스터 1급 (1차 필기 → WRITTEN, 2차 실기 → PRACTICAL) */
    static final String LINUX1 = "LINUX1";
    static final String SQLP = "SQLP";
    static final String ADP = "ADP";
    static final String DASP = "DASP";
    static final String AWSSAA = "AWSSAA";
    /**
     * [12-07] IT 자격증이 아니라 대상에서 뺀 자격증 (산업안전기사·전산회계 1·2급).
     * 찾기는 계속한다: 다른 자격증과 함께 쓴 글은 지금처럼 보류하고, 구간을 자를 때 경계로 쓴다. 판정 결과로는 내지 않는다.
     */
    static final java.util.Set<String> OUT_OF_SCOPE = java.util.Set.copyOf(CertScope.OUT_OF_SCOPE_CODES);
    /** [11-26] 다른 자격증과 섞인 후기에서 그 자격증 구간만 잘라 판정하는 자격증 (기존 4종 판정은 바꾸지 않음) */
    public static final java.util.Set<String> SEGMENTED = java.util.Set.of(BIGDATA,
            SQLP, ADP, DASP);   // [12-03] SQLD·ADsP 와 함께 쓴 후기가 많은 상위·인접 자격증
    /** [11-26] 필기(이론+실무 1회 시험)만 있는 자격증: 시험 구분을 WRITTEN 으로 고정 */
    private static final java.util.Set<String> WRITTEN_ONLY = java.util.Set.of(SQLD, ADSP,
            SQLP, DASP, AWSSAA, LINUX2);   // [12-03] 리눅스마스터 2급은 1차·2차가 모두 필기라 WRITTEN 으로 고정

    private static final Pattern OTHER_GRADE = Pattern.compile("정보처리\\s*(?:산업기사|기능사)|정처산기|정처기능사");
    private static final Pattern ENGINEER_WORD = Pattern.compile("정보\\s*처리\\s*기사|정처기");
    private static final Pattern SQLD_WORD = Pattern.compile("(?i)\\bSQLD\\b|SQL\\s*개발자");
    /** 컴활 2급만 언급한 글은 제외: "컴활 2급"·"컴퓨터활용능력 2급" 을 지운 뒤 1급 표현을 찾는다 */
    private static final Pattern COMPUTER2 = Pattern.compile("(?:컴퓨터\\s*활용\\s*능력|컴활)\\s*2\\s*급");
    private static final Pattern COMPUTER1_WORD = Pattern.compile("(?:컴퓨터\\s*활용\\s*능력|컴활)\\s*1\\s*급");
    /** ADP(데이터분석 전문가)는 다른 자격증: "준전문가" 만 ADsP 로 본다 */
    private static final Pattern ADSP_WORD = Pattern.compile("(?i)\\bADsP\\b|데이터\\s*분석\\s*준\\s*전문가");

    /** [11-26] 산업안전기사. 산업안전"산업"기사·건설안전기사는 다른 자격증 */
    private static final Pattern SAFETY_OTHER = Pattern.compile("산업\\s*안전\\s*산업\\s*기사|건설\\s*안전\\s*기사");
    private static final Pattern SAFETY_WORD = Pattern.compile("산업\\s*안전\\s*기사|산안기");

    /** [11-26] 빅데이터분석기사·전산회계 1급·2급 ("전산회계 1·2급" 처럼 함께 쓰면 둘 다) */
    private static final Pattern BIGDATA_WORD = Pattern.compile("빅\\s*데이터\\s*분석\\s*기사|빅분기");
    private static final Pattern ACC1_WORD = Pattern.compile("전산\\s*회계\\s*1\\s*급|전회\\s*1\\s*급");
    private static final Pattern ACC2_WORD = Pattern.compile("전산\\s*회계\\s*2\\s*급|전회\\s*2\\s*급");
    private static final Pattern ACC_BOTH = Pattern.compile("전산\\s*회계\\s*1\\s*급?\\s*[·.,/&및와과]\\s*2\\s*급");

    // [12-03] IT 자격증 11종. 영문 약어는 앞뒤가 영문자가 아닐 때만 (\\b 는 한글 옆에서 자바 버전마다 다르게 동작)
    private static final Pattern INFOIND_WORD = Pattern.compile("정보\\s*처리\\s*산업\\s*기사|정처산기");
    private static final Pattern SEC_OTHER = Pattern.compile("정보\\s*보안\\s*산업\\s*기사");
    private static final Pattern SEC_WORD = Pattern.compile("정보\\s*보안\\s*기사");
    private static final Pattern OFFICE_WORD = Pattern.compile("사무\\s*자동화\\s*산업\\s*기사|사무\\s*자동화|사자산기");
    private static final Pattern WEBDESIGN_WORD = Pattern.compile("웹\\s*디자인\\s*(?:개발\\s*)?기능사");
    private static final Pattern CGRAPHIC_WORD = Pattern.compile("컴퓨터\\s*그래픽(?:스\\s*운용)?\\s*기능사|컴그기|컴그운");
    private static final Pattern NET_OTHER = Pattern.compile("(?:네트워크\\s*관리사|네관사)\\s*1\\s*급");
    private static final Pattern NET_WORD = Pattern.compile("네트워크\\s*관리사|네관사");
    private static final Pattern LINUX_OTHER = Pattern.compile("(?:리눅스\\s*마스터|리마)\\s*1\\s*급");
    private static final Pattern LINUX_WORD = Pattern.compile("리눅스\\s*마스터|리마\\s*2\\s*급");
    /** [12-07] 1급을 말한 글에서 2급은 "2급"을 붙여 쓴 경우만 2급으로 본다 ("리눅스마스터 공부"는 1급 글의 일부) */
    private static final Pattern LINUX2_EXPLICIT = Pattern.compile("(?:리눅스\\s*마스터|리마)\\s*2\\s*급");
    /** [12-07] 1급 차수: 2차는 실기(작업형 포함), 1차는 필기 */
    private static final Pattern ROUND_SECOND = Pattern.compile("2\\s*차|실기|작업형");
    private static final Pattern ROUND_FIRST = Pattern.compile("1\\s*차|필기");
    private static final Pattern SQLP_WORD = Pattern.compile("(?i)(?<![A-Za-z])SQLP(?![A-Za-z])|SQL\\s*전문가");
    private static final Pattern ADP_WORD = Pattern.compile("(?i)(?<![A-Za-z])ADP(?![A-Za-z])|데이터\\s*분석\\s*전문가");
    private static final Pattern DASP_WORD = Pattern.compile("(?i)(?<![A-Za-z])DAsP(?![A-Za-z])|데이터\\s*아키텍처\\s*준\\s*전문가");
    private static final Pattern AWSSAA_WORD = Pattern.compile("(?i)AWS\\s*SAA|(?<![A-Za-z])SAA[-\\s]?C0\\d|솔루션스?\\s*아키텍트\\s*어소시에이트"
            + "|Solutions\\s*Architect\\s*[-–]?\\s*Associate");

    private CertificateDetector() {
    }

    public static Optional<String> detect(String title, String text) {
        return detectAny(title, text).filter(code -> !OUT_OF_SCOPE.contains(code));
    }

    private static Optional<String> detectAny(String title, String text) {
        Optional<String> byTitle = decide(title == null ? "" : title);
        if (byTitle.isPresent()) return byTitle;
        String t = title == null ? "" : title;
        if (found(t).size() > 1) return Optional.empty();     // 제목에 둘 이상 → 보류
        return decide(text == null ? "" : text);
    }

    private static Optional<String> decide(String s) {
        Set<String> f = found(s);
        return f.size() == 1 ? Optional.of(f.iterator().next()) : Optional.empty();
    }

    private static Set<String> found(String s) {
        Set<String> f = new LinkedHashSet<>();
        if (hasEngineer(s)) f.add(ENGINEER);
        if (hasSqld(s)) f.add(SQLD);
        if (COMPUTER1_WORD.matcher(COMPUTER2.matcher(s).replaceAll(" ")).find()) f.add(COMPUTER1);
        if (ADSP_WORD.matcher(s).find()) f.add(ADSP);
        if (COMPUTER2.matcher(s).find()) f.add(COMPUTER2_CODE);
        if (SAFETY_WORD.matcher(SAFETY_OTHER.matcher(s).replaceAll(" ")).find()) f.add(SAFETY);
        if (BIGDATA_WORD.matcher(s).find()) f.add(BIGDATA);
        if (ACC1_WORD.matcher(s).find()) f.add(ACCOUNTING1);
        if (ACC2_WORD.matcher(s).find()) f.add(ACCOUNTING2);
        if (ACC_BOTH.matcher(s).find()) {
            f.add(ACCOUNTING1);
            f.add(ACCOUNTING2);
        }
        // [12-03] IT 자격증 11종
        if (INFOIND_WORD.matcher(s).find()) f.add(INFOIND);
        if (SEC_WORD.matcher(SEC_OTHER.matcher(s).replaceAll(" ")).find()) f.add(SECENG);
        if (OFFICE_WORD.matcher(s).find()) f.add(OFFICEIND);
        if (WEBDESIGN_WORD.matcher(s).find()) f.add(WEBDESIGN);
        if (CGRAPHIC_WORD.matcher(s).find()) f.add(CGRAPHIC);
        if (NET_WORD.matcher(NET_OTHER.matcher(s).replaceAll(" ")).find()) f.add(NETADMIN2);
        // [12-07] 리눅스마스터 1급도 대상. 1급을 말했으면 2급은 "2급"을 붙여 쓴 경우만 (둘 다 나오면 보류)
        String withoutLinux1 = LINUX_OTHER.matcher(s).replaceAll(" ");
        boolean linux1 = !withoutLinux1.equals(s);
        if (linux1 ? LINUX2_EXPLICIT.matcher(withoutLinux1).find() : LINUX_WORD.matcher(withoutLinux1).find()) f.add(LINUX2);
        if (linux1) f.add(LINUX1);
        if (SQLP_WORD.matcher(s).find()) f.add(SQLP);
        if (ADP_WORD.matcher(s).find()) f.add(ADP);
        if (DASP_WORD.matcher(s).find()) f.add(DASP);
        if (AWSSAA_WORD.matcher(s).find()) f.add(AWSSAA);
        return f;
    }

    /**
     * [12-07] 자격증에 맞게 시험 구분을 고친다 (수집·재판정이 같은 규칙을 쓴다).
     *  - 필기만 있는 자격증: WRITTEN 으로 고정
     *  - 리눅스마스터 1급: 제목(없으면 본문)에 "2차·실기·작업형"만 있으면 PRACTICAL, "1차·필기"만 있으면 WRITTEN.
     *    둘 다 있거나 둘 다 없으면 추출기 값을 그대로 둔다.
     */
    public static ExtractedReview adjustExamType(String code, ExtractedReview review, String title, String text) {
        if (code == null || review == null) return review;
        if (writtenOnly(code))
            return review.examType() == ExamType.WRITTEN ? review : RuleBasedReviewExtractor.withExamType(review, ExamType.WRITTEN);
        if (!LINUX1.equals(code)) return review;
        ExamType byRound = roundType(title);
        if (byRound == null) byRound = roundType(text);
        return byRound == null || byRound == review.examType() ? review : RuleBasedReviewExtractor.withExamType(review, byRound);
    }

    private static ExamType roundType(String s) {
        if (s == null) return null;
        boolean second = ROUND_SECOND.matcher(s).find(), first = ROUND_FIRST.matcher(s).find();
        return second == first ? null : second ? ExamType.PRACTICAL : ExamType.WRITTEN;
    }

    /** [11-26] 필기만 있는 자격증인가 (SQLD·ADsP, [12-03] SQLP·DAsP·AWS SAA·리눅스마스터 2급) */
    public static boolean writtenOnly(String code) {
        return code != null && WRITTEN_ONLY.contains(code);
    }

    /**
     * [11-26] 판정에 쓸 본문. SEGMENTED 자격증이고 본문에 다른 자격증이 함께 나오면 그 자격증 구간만,
     * 아니면 본문 그대로. 다른 자격증의 공부시간이 섞여 들어가지 않게 하기 위함 (구간에 시간이 없으면 품질 검사에서 제외됨).
     */
    public static String textFor(String code, String title, String text) {
        if (code == null || text == null || !SEGMENTED.contains(code)) return text;
        Set<String> all = found(text);
        all.remove(code);
        return all.isEmpty() ? text : segment(code, title, text);
    }

    /** 본문을 줄·문장으로 나눠, 가장 최근에 언급된 자격증이 code 인 구간만 모은다. 제목이 code 하나면 첫 언급 전도 code 구간 */
    static String segment(String code, String title, String text) {
        boolean own = code.equals(decide(title == null ? "" : title).orElse(null));
        StringBuilder sb = new StringBuilder();
        for (String piece : text.split("\\n+|(?<=[.!?。])\\s+")) {
            Set<String> f = found(piece);
            if (f.contains(code)) own = true;
            else if (!f.isEmpty()) own = false;
            if (own) sb.append(piece).append('\n');
        }
        return sb.toString().trim();
    }

    private static boolean hasEngineer(String s) {
        String cleaned = OTHER_GRADE.matcher(s).replaceAll(" ");
        return ENGINEER_WORD.matcher(cleaned).find();
    }

    private static boolean hasSqld(String s) {
        return SQLD_WORD.matcher(s).find();
    }
}
