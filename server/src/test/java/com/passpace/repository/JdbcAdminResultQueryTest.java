package com.passpace.repository;

import com.passpace.collect.llm.JdbcLlmExtractionRepository;
import com.passpace.repository.JdbcAdminResultQuery.TipRow;
import org.junit.jupiter.api.Test;
import org.springframework.jdbc.core.JdbcTemplate;

import java.util.List;
import java.util.Map;

import static org.assertj.core.api.Assertions.assertThat;
import static org.mockito.Mockito.mock;
import static org.mockito.Mockito.verifyNoInteractions;
import static org.mockito.Mockito.when;

/** [용성 · 12-06] 관리자 결과 탭: LLM 정제 결과·과목별 공부 팁 조회 (DB 없이) */
class JdbcAdminResultQueryTest {

    @Test
    void 테이블이_없으면_available_false_이고_DB_를_조회하지_않는다() {
        JdbcTemplate jdbc = mock(JdbcTemplate.class);
        JdbcLlmExtractionRepository llm = mock(JdbcLlmExtractionRepository.class);
        when(llm.tableExists()).thenReturn(false);
        var q = new JdbcAdminResultQuery(jdbc, llm);

        Map<String, Object> summary = q.llmSummary();
        assertThat(summary.get("available")).isEqualTo(false);
        assertThat((List<?>) summary.get("byCert")).isEmpty();
        assertThat((Map<?, ?>) summary.get("results")).isEmpty();
        assertThat(summary.get("costUsd")).isEqualTo(0.0);
        assertThat((List<?>) q.llmTips(1, 20).get("subjects")).isEmpty();
        verifyNoInteractions(jdbc);
    }

    @SuppressWarnings("unchecked")
    @Test
    void groupTips_과목별로_모으고_최대_개수와_깨진_줄을_처리한다() {
        List<Map<String, Object>> subjects = JdbcAdminResultQuery.groupTips(List.of(
                new TipRow(1, "{\"subjectTips\":{\"A\":\"팁1\",\"B\":\"팁2\"}}"),
                new TipRow(2, "{\"subjectTips\":{\"A\":\"팁3\"}}"),
                new TipRow(3, "{깨짐"),
                new TipRow(4, "{\"subjectTips\":{\"A\":\"  \"}}"),
                new TipRow(5, "{\"studyMethod\":\"X\"}"),
                new TipRow(6, "{\"subjectTips\":{\"A\":\"팁4\"}}")), 2);

        assertThat(subjects).extracting(m -> m.get("subjectName")).containsExactly("A", "B");
        List<Map<String, Object>> a = (List<Map<String, Object>>) subjects.get(0).get("tips");
        assertThat(a).extracting(m -> m.get("text")).containsExactly("팁1", "팁3");
        assertThat(a).extracting(m -> m.get("reviewId")).containsExactly(1L, 2L);
        List<Map<String, Object>> b = (List<Map<String, Object>>) subjects.get(1).get("tips");
        assertThat(b).extracting(m -> m.get("text")).containsExactly("팁2");
    }

    static Map<String, Object> tokens(String model, long in, long out) {
        Map<String, Object> m = new java.util.LinkedHashMap<>();
        m.put("model", model);
        m.put("inp", in);
        m.put("outp", out);
        return m;
    }

    @Test
    void 예전_소넷_재확인_줄은_토큰_절반을_1차_하이쿠_단가로_센다() {
        Map<String, Object> row = tokens("claude-sonnet-5-5", 2_000_000, 2_000_000);
        row.put("rechecked", "Y");
        double usd = JdbcAdminResultQuery.costUsd(List.of(row));
        assertThat(usd).isEqualTo((0.10 + 0.50) + (2.00 + 10.00), org.assertj.core.data.Offset.offset(1e-9));
    }

    @Test
    void 비용은_모델별_토큰에_단가를_곱해_더한다_모르는_모델과_본문_없음은_0() {
        double usd = JdbcAdminResultQuery.costUsd(List.of(
                tokens("claude-haiku-5-5", 1_000_000, 1_000_000),
                tokens("claude-sonnet-5-5", 1_000_000, 0),
                tokens(null, 0, 0),
                tokens("some-other-model", 5_000_000, 0)));
        assertThat(usd).isEqualTo(0.10 + 0.50 + 2.00, org.assertj.core.data.Offset.offset(1e-9));
    }

    static Map<String, Object> ref(long cert, String exam, String major, String status, double mean) {
        Map<String, Object> m = new java.util.LinkedHashMap<>();
        m.put("certId", cert);
        m.put("examType", exam);
        m.put("majorType", major);
        m.put("meanHours", mean);
        m.put("status", status);
        return m;
    }

    @Test
    void 참고시간은_묶음마다_실제로_쓰이는_줄만_남긴다_실측이_있으면_잠정값은_뺀다() {
        List<Map<String, Object>> rows = JdbcAdminResultQuery.effectiveReference(List.of(
                ref(1, "WRITTEN", null, "PROVISIONAL", 23.93),
                ref(1, "WRITTEN", null, "VERIFIED", 35),
                ref(1, "WRITTEN", "MAJOR", "VERIFIED", 21),
                ref(1, "PRACTICAL", null, "PROVISIONAL", 60.25),
                ref(2, "WRITTEN", null, "VERIFIED", 20)));
        assertThat(rows).extracting(m -> m.get("examType") + "/" + m.get("majorType") + "/" + m.get("status"))
                .containsExactly("WRITTEN/null/VERIFIED", "WRITTEN/MAJOR/VERIFIED", "PRACTICAL/null/PROVISIONAL",
                        "WRITTEN/null/VERIFIED");
    }
}
