package com.passpace.collect.llm;

import com.passpace.constant.ExamType;
import com.passpace.constant.MajorType;
import com.passpace.domain.ExtractedReview;
import com.passpace.error.exception.LlmUnavailableException;
import com.passpace.service.SubjectStudyExtractor.Mention;
import com.passpace.service.SubjectStudyExtractor.MentionType;
import org.junit.jupiter.api.Test;

import java.math.BigDecimal;
import java.util.ArrayDeque;
import java.util.ArrayList;
import java.util.Deque;
import java.util.List;
import java.util.Map;

import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.junit.jupiter.api.Assertions.assertFalse;
import static org.junit.jupiter.api.Assertions.assertNull;
import static org.junit.jupiter.api.Assertions.assertSame;
import static org.junit.jupiter.api.Assertions.assertTrue;

/** [용성 · 12-06] Haiku 1차 → 애매하면 Sonnet 재처리 → 실패하면 규칙 값 유지. 가짜 LLM 으로 실행 (네트워크·키 없음) */
class LlmReviewRefinerTest {

    static final String HAIKU = "claude-haiku-5-5";
    static final String SONNET = "claude-sonnet-5-5";
    static final List<String> SUBJECTS = LlmExtractionValidatorTest.SUBJECTS;
    static final String TITLE = LlmExtractionValidatorTest.TITLE;
    static final String TEXT = LlmExtractionValidatorTest.TEXT;

    /** 규칙 추출이 전공을 비전공으로 잘못 본 상황 */
    static final ExtractedReview RULE = new ExtractedReview(true, ExamType.WRITTEN, 2026, 1, MajorType.NON_MAJOR,
            14, null, null, "데이터베이스 구축", null, false, "규칙 요약");
    static final List<Mention> RULE_MENTIONS = List.of(
            new Mention("데이터베이스 구축", MentionType.HOURS, new BigDecimal("6"), null, false, "규칙"));

    static final String GOOD = """
            {"isPersonalReview":true,"passed":"PASS","examType":"WRITTEN","majorType":"MAJOR",
             "majorEvidence":"컴퓨터공학과 3학년","prepDays":14,"dailyMinutes":180,"totalHours":0,
             "timeEvidence":"2주 동안 하루 3시간",
             "subjects":[{"subjectName":"데이터베이스 구축","difficulty":"EASY","studyHours":0,"ratioPercent":0,
                          "evidence":"데이터베이스 구축은 수업에서 배워서 쉬웠고"},
                         {"subjectName":"프로그래밍 언어 활용","difficulty":"HARD","studyHours":0,"ratioPercent":0,
                          "evidence":"포인터 문제가 헷갈려서"}],
             "confidence":"HIGH"}""";

    /** 근거를 지어낸 응답 (전공·시간 근거가 본문에 없음 → 값 2개 버림 → 재처리 대상) */
    static final String MADE_UP = """
            {"isPersonalReview":true,"passed":"PASS","examType":"WRITTEN","majorType":"NON_MAJOR",
             "majorEvidence":"비전공자라 걱정했지만","prepDays":30,"dailyMinutes":60,"totalHours":0,
             "timeEvidence":"한 달 동안 하루 1시간","subjects":[],"confidence":"MEDIUM"}""";

    static final class FakeCaller implements LlmCaller {
        final Map<String, Deque<Object>> replies;
        final List<String> calledModels = new ArrayList<>();
        final List<String> userContents = new ArrayList<>();
        boolean available = true;

        FakeCaller(Map<String, List<Object>> byModel) {
            this.replies = new java.util.HashMap<>();
            byModel.forEach((k, v) -> replies.put(k, new ArrayDeque<>(v)));
        }

        @Override
        public boolean isAvailable() {
            return available;
        }

        @Override
        public LlmReply call(String model, String systemPrompt, String userContent, Map<String, Object> jsonSchema) {
            calledModels.add(model);
            userContents.add(userContent);
            assertTrue(userContent.contains("[과목 목록] 소프트웨어 개발 | 데이터베이스 구축"));
            Object r = replies.getOrDefault(model, new ArrayDeque<>()).poll();
            if (r instanceof RuntimeException e) throw e;
            return new LlmReply((String) r, 3000, 300);
        }
    }

    private static LlmReviewRefiner refiner(FakeCaller caller) {
        return new LlmReviewRefiner(caller, HAIKU, SONNET);
    }

    private static LlmReviewRefiner cheap(FakeCaller caller, String mode) {
        return new LlmReviewRefiner(caller, HAIKU, SONNET, mode);
    }

    // ---- [12-06 비용 절감] 재확인 방식: RETRY(같은 모델로 한 번 더, 기본) / UPPER(상위 모델) / OFF ----

    @Test
    void RETRY_는_근거가_틀리면_소넷_대신_같은_모델에_버린_값을_알려_주고_한_번_더_묻는다() {
        FakeCaller caller = new FakeCaller(Map.of(HAIKU, List.of(MADE_UP, GOOD)));
        LlmReviewRefiner.Outcome o = cheap(caller, "RETRY").refine("정보처리기사", SUBJECTS, TITLE, TEXT, RULE, RULE_MENTIONS);
        assertEquals(List.of(HAIKU, HAIKU), caller.calledModels);
        assertFalse(caller.userContents.get(0).contains("[다시 확인]"));
        assertTrue(caller.userContents.get(1).contains("[다시 확인]"));
        assertTrue(caller.userContents.get(1).contains("전공"));             // 버린 값의 이유를 알려 준다
        assertTrue(o.rechecked());
        assertEquals(HAIKU, o.model());
        assertEquals(MajorType.MAJOR, o.review().majorType());
        assertEquals(6000, o.inputTokens());
    }

    @Test
    void RETRY_는_형식이_깨지면_같은_모델로_다시_본다() {
        FakeCaller caller = new FakeCaller(Map.of(HAIKU, List.of("not json", GOOD)));
        LlmReviewRefiner.Outcome o = cheap(caller, "RETRY").refine("정보처리기사", SUBJECTS, TITLE, TEXT, RULE, RULE_MENTIONS);
        assertEquals(List.of(HAIKU, HAIKU), caller.calledModels);
        assertTrue(o.used());
    }

    @Test
    void RETRY_는_결과가_좋으면_한_번만_부른다() {
        FakeCaller caller = new FakeCaller(Map.of(HAIKU, List.of(GOOD)));
        LlmReviewRefiner.Outcome o = cheap(caller, "RETRY").refine("정보처리기사", SUBJECTS, TITLE, TEXT, RULE, RULE_MENTIONS);
        assertEquals(List.of(HAIKU), caller.calledModels);
        assertFalse(o.rechecked());
    }

    @Test
    void RETRY_는_확신이_낮은_후기_아님_판정으로_후기를_빼지_않는다() {
        String weak = GOOD.replace("\"isPersonalReview\":true", "\"isPersonalReview\":false")
                .replace("\"confidence\":\"HIGH\"", "\"confidence\":\"LOW\"");
        FakeCaller caller = new FakeCaller(Map.of(HAIKU, List.of(weak)));
        LlmReviewRefiner.Outcome o = cheap(caller, "RETRY").refine("정보처리기사", SUBJECTS, TITLE, TEXT, RULE, RULE_MENTIONS);
        assertEquals(List.of(HAIKU), caller.calledModels);                   // 같은 답이 나올 재질문은 하지 않는다
        assertTrue(o.used());
        assertNull(o.personalReview());                                        // 규칙 판정에 맡긴다
    }

    @Test
    void 재확인_방식_이름이_틀리면_서버를_멈추지_않고_RETRY_로_돈다() {
        FakeCaller caller = new FakeCaller(Map.of(HAIKU, List.of(MADE_UP, GOOD)));
        cheap(caller, "retyr").refine("정보처리기사", SUBJECTS, TITLE, TEXT, RULE, RULE_MENTIONS);
        assertEquals(List.of(HAIKU, HAIKU), caller.calledModels);
    }

    @Test
    void OFF_는_다시_묻지_않는다() {
        FakeCaller caller = new FakeCaller(Map.of(HAIKU, List.of(MADE_UP)));
        LlmReviewRefiner.Outcome o = cheap(caller, "OFF").refine("정보처리기사", SUBJECTS, TITLE, TEXT, RULE, RULE_MENTIONS);
        assertEquals(List.of(HAIKU), caller.calledModels);
        assertTrue(o.used());
        assertEquals(MajorType.NON_MAJOR, o.review().majorType());
    }

    @Test
    void UPPER_는_예전처럼_상위_모델로_다시_본다() {
        FakeCaller caller = new FakeCaller(Map.of(HAIKU, List.of(MADE_UP), SONNET, List.of(GOOD)));
        LlmReviewRefiner.Outcome o = cheap(caller, "UPPER").refine("정보처리기사", SUBJECTS, TITLE, TEXT, RULE, RULE_MENTIONS);
        assertEquals(List.of(HAIKU, SONNET), caller.calledModels);
        assertEquals(SONNET, o.model());
    }

    @Test
    void 꺼져_있으면_규칙_값을_그대로_쓴다() {
        FakeCaller caller = new FakeCaller(Map.of());
        caller.available = false;
        LlmReviewRefiner.Outcome o = refiner(caller).refine("정보처리기사", SUBJECTS, TITLE, TEXT, RULE, RULE_MENTIONS);
        assertFalse(o.used());
        assertSame(RULE, o.review());
        assertTrue(caller.calledModels.isEmpty());
    }

    @Test
    void 하이쿠_결과가_좋으면_한_번만_부르고_규칙_값을_보정한다() {
        FakeCaller caller = new FakeCaller(Map.of(HAIKU, List.of(GOOD)));
        LlmReviewRefiner.Outcome o = refiner(caller).refine("정보처리기사", SUBJECTS, TITLE, TEXT, RULE, RULE_MENTIONS);
        assertTrue(o.used());
        assertEquals(List.of(HAIKU), caller.calledModels);
        assertFalse(o.rechecked());
        assertEquals(MajorType.MAJOR, o.review().majorType());          // 규칙의 비전공 → 전공으로 보정
        assertEquals(180, o.review().dailyMinutes());
        assertEquals(2026, o.review().examYear());                         // 연도·회차는 규칙 값 유지
        assertEquals("데이터베이스 구축,프로그래밍 언어 활용", o.review().studySubjects());
        assertTrue(o.mentions().stream().anyMatch(m -> m.subjectName().equals("프로그래밍 언어 활용")
                && m.type() == MentionType.DIFFICULT));
        assertTrue(o.mentions().stream().anyMatch(m -> m.subjectName().equals("데이터베이스 구축")
                && m.type() == MentionType.EASY));
        assertTrue(o.mentions().stream().anyMatch(m -> m.type() == MentionType.HOURS));   // LLM 이 안 다룬 규칙 시간 언급은 남긴다
        assertTrue(o.review().evidenceText().contains("LLM 보정(" + HAIKU + ")"));
        assertFalse(o.review().evidenceText().contains("포인터"));        // 원문 구절은 저장하지 않는다
        assertEquals(3000, o.inputTokens());
    }

    @Test
    void 근거가_틀리면_소넷으로_다시_보고_더_나은_결과를_쓴다() {
        FakeCaller caller = new FakeCaller(Map.of(HAIKU, List.of(MADE_UP), SONNET, List.of(GOOD)));
        LlmReviewRefiner.Outcome o = refiner(caller).refine("정보처리기사", SUBJECTS, TITLE, TEXT, RULE, RULE_MENTIONS);
        assertEquals(List.of(HAIKU, SONNET), caller.calledModels);
        assertTrue(o.rechecked());
        assertEquals(SONNET, o.model());
        assertEquals(MajorType.MAJOR, o.review().majorType());
        assertEquals(6000, o.inputTokens());
    }

    @Test
    void 응답_형식이_깨지면_소넷으로_다시_본다() {
        FakeCaller caller = new FakeCaller(Map.of(HAIKU, List.of("not json"), SONNET, List.of(GOOD)));
        LlmReviewRefiner.Outcome o = refiner(caller).refine("정보처리기사", SUBJECTS, TITLE, TEXT, RULE, RULE_MENTIONS);
        assertTrue(o.used());
        assertEquals(SONNET, o.model());
    }

    @Test
    void 둘_다_형식이_깨지면_규칙_값을_쓴다() {
        FakeCaller caller = new FakeCaller(Map.of(HAIKU, List.of("not json"), SONNET, List.of("{}")));
        LlmReviewRefiner.Outcome o = refiner(caller).refine("정보처리기사", SUBJECTS, TITLE, TEXT, RULE, RULE_MENTIONS);
        assertFalse(o.used());
        assertSame(RULE, o.review());
        assertTrue(o.failReason().startsWith("LLM 응답 형식"));
    }

    @Test
    void 호출_실패는_규칙_값으로_넘기고_이유를_남긴다() {
        FakeCaller caller = new FakeCaller(Map.of(HAIKU, List.of(new LlmUnavailableException("Claude API 요청 한도 초과", null))));
        LlmReviewRefiner.Outcome o = refiner(caller).refine("정보처리기사", SUBJECTS, TITLE, TEXT, RULE, RULE_MENTIONS);
        assertFalse(o.used());
        assertEquals("Claude API 요청 한도 초과", o.failReason());
        assertEquals(List.of(HAIKU), caller.calledModels);
    }

    @Test
    void 개인_후기가_아니라고_보면_표시한다() {
        String guide = GOOD.replace("\"isPersonalReview\":true", "\"isPersonalReview\":false");
        FakeCaller caller = new FakeCaller(Map.of(HAIKU, List.of(guide)));
        LlmReviewRefiner.Outcome o = refiner(caller).refine("정보처리기사", SUBJECTS, TITLE, TEXT, RULE, RULE_MENTIONS);
        assertTrue(o.used());
        assertEquals(Boolean.FALSE, o.personalReview());
    }

    @Test
    void LLM이_전공을_모른다고_하면_규칙의_전공도_쓰지_않는다() {
        String unknown = GOOD.replace("\"majorType\":\"MAJOR\"", "\"majorType\":\"UNKNOWN\"");
        FakeCaller caller = new FakeCaller(Map.of(HAIKU, List.of(unknown)));
        LlmReviewRefiner.Outcome o = refiner(caller).refine("정보처리기사", SUBJECTS, TITLE, TEXT, RULE, RULE_MENTIONS);
        assertNull(o.review().majorType());
    }

    @Test
    void 재처리_모델을_비우면_다시_부르지_않는다() {
        FakeCaller caller = new FakeCaller(Map.of(HAIKU, List.of(MADE_UP)));
        LlmReviewRefiner.Outcome o = new LlmReviewRefiner(caller, HAIKU, "").refine("정보처리기사", SUBJECTS, TITLE, TEXT, RULE, RULE_MENTIONS);
        assertEquals(List.of(HAIKU), caller.calledModels);
        assertTrue(o.used());
        assertEquals(MajorType.NON_MAJOR, o.review().majorType());   // 근거 없는 LLM 전공은 버리고 규칙 값 유지
    }

    @Test
    void 스키마는_과목_목록_안에서만_고르게_한다() {
        Map<String, Object> schema = ReviewExtractionPrompt.schema(SUBJECTS);
        assertEquals(false, schema.get("additionalProperties"));
        String s = schema.toString();
        assertTrue(s.contains("enum=[소프트웨어 개발, 데이터베이스 구축, 프로그래밍 언어 활용, 정보시스템 구축관리]"));
        assertTrue(((List<?>) schema.get("required")).contains("confidence"));
    }

    @Test
    void 추가정보는_공부방식과_과목별_공부법만_남긴다() {
        String json = GOOD.replace("\"confidence\":\"HIGH\"}",
                "\"studyMethod\":\"BALANCED\",\"methodEvidence\":\"수업에서 배워서\",\"materials\":[\"수제비\",\"포인터\"],\"confidence\":\"HIGH\"}")
                .replace("\"evidence\":\"포인터 문제가 헷갈려서\"}", "\"evidence\":\"포인터 문제가 헷갈려서\",\"studyTip\":\"포인터 문제를 반복해서 풀었다\"}");
        FakeCaller caller = new FakeCaller(Map.of(HAIKU, List.of(json)));
        LlmReviewRefiner.Outcome o = refiner(caller).refine("정보처리기사", SUBJECTS, TITLE, TEXT, RULE, RULE_MENTIONS);
        LlmReviewExtras x = o.extras();
        assertEquals(com.passpace.constant.StudyMethod.BALANCED, x.studyMethod());
        assertFalse(x.toJson().contains("materials"));                    // 교재·강의 이름은 모으지 않음
        assertEquals("포인터 문제를 반복해서 풀었다", x.subjectTips().get("프로그래밍 언어 활용"));
        assertEquals(com.passpace.constant.StudyMethod.BALANCED, o.review().studyMethod());   // 규칙 값이 없으면 채움
        assertTrue(x.toJson().contains("subjectTips"));
    }
}
