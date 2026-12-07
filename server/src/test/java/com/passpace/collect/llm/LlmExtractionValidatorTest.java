package com.passpace.collect.llm;

import com.passpace.collect.llm.LlmExtractionValidator.Difficulty;
import com.passpace.collect.llm.LlmExtractionValidator.Validated;
import com.passpace.constant.MajorType;
import org.junit.jupiter.api.Test;

import java.util.List;

import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.junit.jupiter.api.Assertions.assertFalse;
import static org.junit.jupiter.api.Assertions.assertNull;
import static org.junit.jupiter.api.Assertions.assertTrue;

/** [용성 · 12-06] LLM 추출값 Java 검증 테스트 - DB·Spring·네트워크 없이 실행된다 (본문은 테스트용으로 지어낸 글) */
class LlmExtractionValidatorTest {

    static final List<String> SUBJECTS = List.of("소프트웨어 개발", "데이터베이스 구축", "프로그래밍 언어 활용", "정보시스템 구축관리");
    static final String TITLE = "정보처리기사 필기 합격 후기";
    static final String TEXT = """
            저는 컴퓨터공학과 3학년이고 이번에 필기에 합격했습니다.
            공부는 2주 동안 하루 3시간 정도 했어요.
            데이터베이스 구축은 수업에서 배워서 쉬웠고, 프로그래밍 언어 활용은 포인터 문제가 헷갈려서 제일 오래 걸렸습니다.
            """;

    static LlmReviewExtraction good() {
        return new LlmReviewExtraction(true, "PASS", "WRITTEN", "MAJOR", "컴퓨터공학과 3학년",
                14, 180, 0, "2주 동안 하루 3시간",
                List.of(new LlmReviewExtraction.Subject("데이터베이스 구축", "EASY", 0, 0, "데이터베이스 구축은 수업에서 배워서 쉬웠고"),
                        new LlmReviewExtraction.Subject("프로그래밍 언어 활용", "HARD", 0, 0, "포인터 문제가 헷갈려서")),
                "HIGH");
    }

    @Test
    void 근거가_본문에_있으면_값을_그대로_둔다() {
        Validated v = LlmExtractionValidator.validate(good(), TITLE, TEXT, SUBJECTS);
        assertEquals(MajorType.MAJOR, v.majorType());
        assertEquals(14, v.prepDays());
        assertEquals(180, v.dailyMinutes());
        assertEquals(2, v.subjects().size());
        assertEquals(Difficulty.HARD, v.subjects().get(1).difficulty());
        assertTrue(v.issues().isEmpty());
        assertFalse(v.needsRecheck());
    }

    @Test
    void 공백이_달라도_근거로_인정한다() {
        LlmReviewExtraction x = new LlmReviewExtraction(true, "PASS", "WRITTEN", "MAJOR", "컴퓨터공학과  3 학년",
                0, 0, 0, "", List.of(), "HIGH");
        assertEquals(MajorType.MAJOR, LlmExtractionValidator.validate(x, TITLE, TEXT, SUBJECTS).majorType());
    }

    @Test
    void 본문에_없는_전공_근거는_버린다() {
        LlmReviewExtraction x = new LlmReviewExtraction(true, "PASS", "WRITTEN", "NON_MAJOR", "비전공자라 걱정했지만",
                0, 0, 0, "", List.of(), "HIGH");
        Validated v = LlmExtractionValidator.validate(x, TITLE, TEXT, SUBJECTS);
        assertNull(v.majorType());
        assertEquals(1, v.issues().size());
    }

    @Test
    void 시간_근거가_없으면_시간_값을_모두_버린다() {
        LlmReviewExtraction x = new LlmReviewExtraction(true, "PASS", "WRITTEN", "UNKNOWN", "",
                30, 120, 60, "한 달 동안 하루 2시간", List.of(), "HIGH");
        Validated v = LlmExtractionValidator.validate(x, TITLE, TEXT, SUBJECTS);
        assertNull(v.prepDays());
        assertNull(v.dailyMinutes());
        assertNull(v.totalHours());
    }

    @Test
    void 범위_밖_숫자와_모순된_총시간은_버린다() {
        LlmReviewExtraction x = new LlmReviewExtraction(true, "PASS", "WRITTEN", "UNKNOWN", "",
                14, 180, 500, "2주 동안 하루 3시간", List.of(), "HIGH");
        Validated v = LlmExtractionValidator.validate(x, TITLE, TEXT, SUBJECTS);
        assertEquals(14, v.prepDays());
        assertNull(v.totalHours());        // 14일 × 3시간 = 42시간인데 500시간
        LlmReviewExtraction y = new LlmReviewExtraction(true, "PASS", "WRITTEN", "UNKNOWN", "",
                0, 2000, 0, "하루 3시간", List.of(), "HIGH");
        assertNull(LlmExtractionValidator.validate(y, TITLE, TEXT, SUBJECTS).dailyMinutes());
    }

    @Test
    void 목록에_없는_과목과_근거_없는_과목은_버린다() {
        LlmReviewExtraction x = new LlmReviewExtraction(true, "PASS", "WRITTEN", "UNKNOWN", "", 0, 0, 0, "",
                List.of(new LlmReviewExtraction.Subject("전자계산기 구조", "HARD", 0, 0, "포인터 문제가 헷갈려서"),
                        new LlmReviewExtraction.Subject("소프트웨어 개발", "HARD", 0, 0, "설계 과목이 너무 어려웠다")),
                "HIGH");
        Validated v = LlmExtractionValidator.validate(x, TITLE, TEXT, SUBJECTS);
        assertTrue(v.subjects().isEmpty());
        assertEquals(2, v.issues().size());
        assertTrue(v.needsRecheck());
    }

    @Test
    void 확신이_낮으면_다시_본다() {
        LlmReviewExtraction x = new LlmReviewExtraction(true, "PASS", "WRITTEN", "UNKNOWN", "", 0, 0, 0, "",
                List.of(), "LOW");
        assertTrue(LlmExtractionValidator.validate(x, TITLE, TEXT, SUBJECTS).needsRecheck());
    }

    @Test
    void 과목_비중_합이_100을_넘으면_비중만_버린다() {
        String text = TEXT + "\n데이터베이스 구축 70% 프로그래밍 언어 활용 60% 정도로 나눠서 봤어요.";
        LlmReviewExtraction x = new LlmReviewExtraction(true, "PASS", "WRITTEN", "UNKNOWN", "", 0, 0, 0, "",
                List.of(new LlmReviewExtraction.Subject("데이터베이스 구축", "NORMAL", 0, 70, "데이터베이스 구축 70%"),
                        new LlmReviewExtraction.Subject("프로그래밍 언어 활용", "NORMAL", 0, 60, "프로그래밍 언어 활용 60%")),
                "HIGH");
        Validated v = LlmExtractionValidator.validate(x, TITLE, text, SUBJECTS);
        assertEquals(2, v.subjects().size());
        assertTrue(v.subjects().stream().allMatch(s -> s.ratioPercent() == null));
    }

    @Test
    void 응답_JSON을_읽는다() {
        LlmReviewExtraction x = LlmReviewExtraction.parse("""
                {"isPersonalReview":true,"passed":"PASS","examType":"PRACTICAL","majorType":"NON_MAJOR",
                 "majorEvidence":"비전공","prepDays":7,"dailyMinutes":120,"totalHours":0,"timeEvidence":"1주",
                 "subjects":[{"subjectName":"데이터베이스 구축","difficulty":"HARD","studyHours":5,"ratioPercent":0,"evidence":"DB"}],
                 "confidence":"MEDIUM"}""");
        assertEquals("PRACTICAL", x.examType());
        assertEquals(1, x.subjects().size());
        assertEquals(5.0, x.subjects().get(0).studyHours());
    }

    @Test
    void 난이도_표현이_없는_HARD_EASY는_NORMAL로_낮춘다() {
        assertEquals(Difficulty.NORMAL, LlmExtractionValidator.checkDifficultyCue(Difficulty.HARD, "프로그래밍 언어 활용은 전공자에게 유리"));
        assertEquals(Difficulty.NORMAL, LlmExtractionValidator.checkDifficultyCue(Difficulty.EASY, "데이터베이스 구축은 수업에서 배워서"));
        assertEquals(Difficulty.HARD, LlmExtractionValidator.checkDifficultyCue(Difficulty.HARD, "포인터 문제가 헷갈려서"));
        assertEquals(Difficulty.EASY, LlmExtractionValidator.checkDifficultyCue(Difficulty.EASY, "DB는 쉬웠고"));
    }

    @Test
    void 근거_바로_옆_문장의_난이도_표현은_인정한다() {
        LlmReviewExtraction x = new LlmReviewExtraction(true, "PASS", "WRITTEN", "MAJOR", "컴퓨터공학과 3학년",
                0, 0, 0, "",
                List.of(new LlmReviewExtraction.Subject("프로그래밍 언어 활용", "HARD", 0, 0, "프로그래밍 언어 활용은 포인터 문제가")),
                "HIGH");
        Validated v = LlmExtractionValidator.validate(x, TITLE, TEXT, SUBJECTS);
        assertEquals(Difficulty.HARD, v.subjects().get(0).difficulty());     // 바로 뒤 "헷갈려서" → HARD 유지 (3차)
    }

    @Test
    void 근거_주변에도_난이도_표현이_없으면_NORMAL() {
        String text = "정보처리기사 필기 합격했습니다. 정보시스템 구축관리 과목은 요약본으로 한 번 읽었습니다. "
                + "x".repeat(200) + " 데이터베이스 구축은 어려웠습니다.";
        LlmReviewExtraction x = new LlmReviewExtraction(true, "PASS", "WRITTEN", "UNKNOWN", "",
                0, 0, 0, "",
                List.of(new LlmReviewExtraction.Subject("정보시스템 구축관리", "HARD", 0, 0, "정보시스템 구축관리 과목은 요약본으로")),
                "HIGH");
        Validated v = LlmExtractionValidator.validate(x, TITLE, text, SUBJECTS);
        assertEquals(Difficulty.NORMAL, v.subjects().get(0).difficulty());   // 멀리 있는 "어려웠습니다" 는 다른 과목 이야기
    }

    // ── [12-06] 과목 비중: 글쓴이의 공부 비중만. 시험 배점·문항 비중(전산회계 이론 30/실무 70, SQLD 20/80)은 버린다 ──

    static Validated ratioOf(String extra, String subject, double ratio, String evidence) {
        LlmReviewExtraction x = new LlmReviewExtraction(true, "PASS", "WRITTEN", "UNKNOWN", "", 0, 0, 0, "",
                List.of(new LlmReviewExtraction.Subject(subject, "NORMAL", 0, ratio, evidence)), "HIGH");
        return LlmExtractionValidator.validate(x, TITLE, TEXT + System.lineSeparator() + extra, SUBJECTS);
    }

    @Test
    void 근거_구절에_같은_퍼센트가_있으면_공부_비중으로_둔다() {
        Validated v = ratioOf("데이터베이스 구축은 전체 공부의 70% 정도를 썼어요.", "데이터베이스 구축", 70,
                "데이터베이스 구축은 전체 공부의 70% 정도를");
        assertEquals(0, v.subjects().get(0).ratioPercent().compareTo(new java.math.BigDecimal("70")));
    }

    @Test
    void 근거_구절에_퍼센트가_없으면_비중을_버린다() {
        Validated v = ratioOf("데이터베이스 구축 위주로 공부했어요.", "데이터베이스 구축", 80, "데이터베이스 구축 위주로 공부했어요");
        assertEquals(1, v.subjects().size());
        assertNull(v.subjects().get(0).ratioPercent());
        assertTrue(v.issues().stream().anyMatch(s -> s.contains("비중")));
    }

    @Test
    void 시험_배점_문항_비중은_공부_비중이_아니다() {
        Validated v = ratioOf("데이터베이스 구축은 배점이 70%라서 먼저 봤어요.", "데이터베이스 구축", 70,
                "데이터베이스 구축은 배점이 70%라서");
        assertNull(v.subjects().get(0).ratioPercent());
        Validated w = ratioOf("문항 비중이 데이터베이스 구축 20% 입니다.", "데이터베이스 구축", 20, "문항 비중이 데이터베이스 구축 20%");
        assertNull(w.subjects().get(0).ratioPercent());
    }
}
