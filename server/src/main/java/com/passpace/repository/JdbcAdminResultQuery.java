package com.passpace.repository;

import com.fasterxml.jackson.databind.JsonNode;
import com.fasterxml.jackson.databind.ObjectMapper;
import com.passpace.collect.llm.JdbcLlmExtractionRepository;
import com.passpace.collect.llm.LlmPrice;
import org.springframework.jdbc.core.JdbcTemplate;
import org.springframework.stereotype.Repository;

import java.sql.Timestamp;
import java.util.ArrayList;
import java.util.Comparator;
import java.util.Iterator;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;

/**
 * [용성 · 12-06] 관리자 앱 "결과" 탭 조회 (SELECT 만, DB 변경 없음)
 *
 *   llmSummary()      LLM 정제 결과: 결과별 건수 · 토큰 · 자격증별 공부 팁 / 난이도 수   (GET /admin/collect/overview/llm)
 *   llmTips(certId)   그 자격증의 과목별 공부 팁 (REVIEW_LLM_EXTRACTIONS.extra_json.subjectTips)  (… /overview/llm?certId=)
 *   reference()       저장된 참고 학습시간 STUDY_REFERENCE_STATS (자격증 단위 줄만)          (… /overview/reference)
 *
 * 숫자 정의는 운영 집계(llm_status_cert.sql)와 같다:
 *   tips = NOT_REVIEW 행도 포함해 subjectTips 가 비어 있지 않은 후기 수,
 *   hard/easy = 그 자격증 후기의 REVIEW_SUBJECT_MENTIONS DIFFICULT/EASY 줄 수 (규칙 + LLM).
 * REVIEW_LLM_EXTRACTIONS 테이블이 없는 DB(db/03 을 안 넣은 PC)면 available=false 와 빈 값 (오류 아님).
 * [12-06 비용 절감] 금액은 LlmPrice 단가로 낸 추정값: costUsd(누적), recentCostPerReviewUsd(최근 200건 건당 평균, 실행 전 예상용).
 */
@Repository
public class JdbcAdminResultQuery {

    private static final ObjectMapper JSON = new ObjectMapper();
    private static final List<String> RESULTS = List.of("APPLIED", "NOT_REVIEW", "NO_BODY", "FALLBACK");

    /** 공부 팁 원본 한 줄 (처리 시각 최신순으로 읽는다) */
    public record TipRow(long reviewId, String extraJson) {
    }

    private final JdbcTemplate jdbc;
    private final JdbcLlmExtractionRepository llm;

    public JdbcAdminResultQuery(JdbcTemplate jdbc, JdbcLlmExtractionRepository llm) {
        this.jdbc = jdbc;
        this.llm = llm;
    }

    /** LLM 정제 결과 요약 */
    public Map<String, Object> llmSummary() {
        Map<String, Object> m = new LinkedHashMap<>();
        if (!llm.tableExists()) {
            m.put("available", false);
            m.put("results", Map.of());
            m.put("inputTokens", 0L);
            m.put("outputTokens", 0L);
            m.put("lastProcessedAt", null);
            m.put("costUsd", 0.0);
            m.put("recentCostPerReviewUsd", null);
            m.put("byCert", List.of());
            return m;
        }
        Map<String, Long> results = new LinkedHashMap<>();
        for (String r : RESULTS) results.put(r, 0L);
        jdbc.query("SELECT result, COUNT(*) n FROM REVIEW_LLM_EXTRACTIONS GROUP BY result",
                rs -> { results.put(rs.getString("result"), rs.getLong("n")); });
        Map<String, Object> totals = jdbc.queryForMap("""
                SELECT COALESCE(SUM(input_tokens), 0) inp, COALESCE(SUM(output_tokens), 0) outp, MAX(processed_at) last_at
                FROM REVIEW_LLM_EXTRACTIONS
                """);

        // 자격증별 난이도 줄 수 (규칙 + LLM)
        Map<Long, long[]> level = new LinkedHashMap<>();
        jdbc.query("""
                SELECT r.certification_id cid, m.mention_type t, COUNT(*) n
                FROM REVIEW_SUBJECT_MENTIONS m JOIN PASS_REVIEWS r ON r.review_id = m.review_id
                WHERE m.mention_type IN ('DIFFICULT', 'EASY')
                GROUP BY r.certification_id, m.mention_type
                """, rs -> {
            long[] he = level.computeIfAbsent(rs.getLong("cid"), k -> new long[2]);
            he["DIFFICULT".equals(rs.getString("t")) ? 0 : 1] = rs.getLong("n");
        });
        List<Map<String, Object>> byCert = jdbc.query("""
                SELECT c.certification_id cid, c.cert_name, COUNT(*) processed,
                       SUM(e.extra_json LIKE '%subjectTips%' AND e.extra_json NOT LIKE '%"subjectTips":{}%') tips
                FROM REVIEW_LLM_EXTRACTIONS e
                JOIN PASS_REVIEWS r ON r.review_id = e.review_id
                JOIN CERTIFICATIONS c ON c.certification_id = r.certification_id
                GROUP BY c.certification_id, c.cert_name
                ORDER BY processed DESC, c.certification_id
                """, (rs, i) -> {
            long cid = rs.getLong("cid");
            long[] he = level.getOrDefault(cid, new long[2]);
            Map<String, Object> row = new LinkedHashMap<>();
            row.put("certId", cid);
            row.put("certName", rs.getString("cert_name"));
            row.put("processed", rs.getLong("processed"));
            row.put("tips", rs.getLong("tips"));
            row.put("hard", he[0]);
            row.put("easy", he[1]);
            return row;
        });

        m.put("available", true);
        m.put("results", results);
        m.put("inputTokens", ((Number) totals.get("inp")).longValue());
        m.put("outputTokens", ((Number) totals.get("outp")).longValue());
        m.put("lastProcessedAt", text(totals.get("last_at")));
        m.put("costUsd", round(costUsd(jdbc.queryForList("""
                SELECT model, rechecked_yn rechecked, SUM(input_tokens) inp, SUM(output_tokens) outp
                FROM REVIEW_LLM_EXTRACTIONS GROUP BY model, rechecked_yn
                """)), 2));
        List<Map<String, Object>> recent = jdbc.queryForList("""
                SELECT model, rechecked_yn rechecked, input_tokens inp, output_tokens outp FROM REVIEW_LLM_EXTRACTIONS
                ORDER BY processed_at DESC, review_id DESC LIMIT 200
                """);
        m.put("recentCostPerReviewUsd", recent.isEmpty() ? null : round(costUsd(recent) / recent.size(), 5));
        m.put("byCert", byCert);
        return m;
    }

    /** 모델별 토큰(model, rechecked, inp, outp)에 단가를 곱해 더한다 */
    static double costUsd(List<Map<String, Object>> rows) {
        double sum = 0;
        for (Map<String, Object> r : rows) {
            sum += LlmPrice.usd((String) r.get("model"), "Y".equals(r.get("rechecked")), num(r.get("inp")), num(r.get("outp")));
        }
        return sum;
    }

    private static long num(Object o) {
        return o instanceof Number n ? n.longValue() : 0L;
    }

    private static double round(double v, int digits) {
        return java.math.BigDecimal.valueOf(v).setScale(digits, java.math.RoundingMode.HALF_UP).doubleValue();
    }

    /** 그 자격증의 과목별 공부 팁 (과목당 최대 perSubject 개, 최근 처리 순) */
    public Map<String, Object> llmTips(long certId, int perSubject) {
        Map<String, Object> m = new LinkedHashMap<>();
        m.put("certId", certId);
        if (!llm.tableExists()) {
            m.put("available", false);
            m.put("certName", null);
            m.put("subjects", List.of());
            return m;
        }
        List<String> names = jdbc.queryForList(
                "SELECT cert_name FROM CERTIFICATIONS WHERE certification_id = ?", String.class, certId);
        List<TipRow> rows = jdbc.query("""
                SELECT e.review_id, e.extra_json
                FROM REVIEW_LLM_EXTRACTIONS e JOIN PASS_REVIEWS r ON r.review_id = e.review_id
                WHERE r.certification_id = ? AND e.extra_json LIKE '%subjectTips%'
                ORDER BY e.processed_at DESC, e.review_id DESC
                """, (rs, i) -> new TipRow(rs.getLong(1), rs.getString(2)), certId);
        m.put("available", true);
        m.put("certName", names.isEmpty() ? null : names.get(0));
        m.put("subjects", groupTips(rows, perSubject));
        return m;
    }

    /**
     * extra_json.subjectTips({"과목": "팁"}) 를 과목별로 모은다. 깨진 JSON · 빈 팁은 건너뛴다.
     * 과목 순서: 팁이 많은 과목 먼저 (같으면 먼저 나온 과목).
     */
    static List<Map<String, Object>> groupTips(List<TipRow> rows, int perSubject) {
        Map<String, List<Map<String, Object>>> bySubject = new LinkedHashMap<>();
        Map<String, Integer> totals = new LinkedHashMap<>();
        for (TipRow row : rows) {
            JsonNode tips;
            try {
                tips = row.extraJson() == null ? null : JSON.readTree(row.extraJson()).get("subjectTips");
            } catch (Exception e) {
                continue;
            }
            if (tips == null || !tips.isObject()) continue;
            for (Iterator<Map.Entry<String, JsonNode>> it = tips.fields(); it.hasNext(); ) {
                Map.Entry<String, JsonNode> e = it.next();
                String text = e.getValue().asText("").strip();
                if (text.isEmpty()) continue;
                totals.merge(e.getKey(), 1, Integer::sum);
                List<Map<String, Object>> list = bySubject.computeIfAbsent(e.getKey(), k -> new ArrayList<>());
                if (list.size() < perSubject) {
                    Map<String, Object> tip = new LinkedHashMap<>();
                    tip.put("text", text);
                    tip.put("reviewId", row.reviewId());
                    list.add(tip);
                }
            }
        }
        List<String> order = new ArrayList<>(bySubject.keySet());
        order.sort(Comparator.comparing((String k) -> -totals.get(k)));   // 안정 정렬: 같은 수면 먼저 나온 순
        List<Map<String, Object>> out = new ArrayList<>();
        for (String k : order) {
            Map<String, Object> s = new LinkedHashMap<>();
            s.put("subjectName", k);
            s.put("total", totals.get(k));
            s.put("tips", bySubject.get(k));
            out.add(s);
        }
        return out;
    }

    /**
     * 저장된 참고 학습시간 (자격증 단위 줄: 과목 구분 없음). 다시 계산하지 않는다.
     * 묶음(자격증·시험·전공)마다 학습계획이 실제로 쓰는 줄 하나만: 실측(VERIFIED)이 있으면 실측, 없으면 잠정값(PROVISIONAL)
     */
    public List<Map<String, Object>> reference() {
        return effectiveReference(jdbc.query("""
                SELECT s.certification_id, c.cert_name, s.exam_type, s.major_type, s.mean_hours, s.min_hours,
                       s.max_hours, s.sample_count, s.stat_status, s.updated_at
                FROM STUDY_REFERENCE_STATS s JOIN CERTIFICATIONS c ON c.certification_id = s.certification_id
                WHERE s.certification_subject_id IS NULL
                ORDER BY s.certification_id, s.exam_type DESC, s.major_type IS NOT NULL, s.major_type, s.stat_status DESC
                """, (rs, i) -> {
            Map<String, Object> row = new LinkedHashMap<>();
            row.put("certId", rs.getLong("certification_id"));
            row.put("certName", rs.getString("cert_name"));
            row.put("examType", rs.getString("exam_type"));
            row.put("majorType", rs.getString("major_type"));
            row.put("meanHours", rs.getObject("mean_hours"));
            row.put("minHours", rs.getObject("min_hours"));
            row.put("maxHours", rs.getObject("max_hours"));
            row.put("sampleCount", rs.getObject("sample_count"));
            row.put("status", rs.getString("stat_status"));
            row.put("updatedAt", text(rs.getObject("updated_at")));
            return row;
        }));
    }

    /** 묶음(certId·examType·majorType)마다 실측 줄을, 없으면 잠정값 줄을 남긴다. 처음 나온 묶음 순서를 지킨다 */
    static List<Map<String, Object>> effectiveReference(List<Map<String, Object>> rows) {
        Map<String, Map<String, Object>> best = new LinkedHashMap<>();
        for (Map<String, Object> r : rows) {
            String key = r.get("certId") + "|" + r.get("examType") + "|" + r.get("majorType");
            Map<String, Object> cur = best.get(key);
            if (cur == null || (!"VERIFIED".equals(cur.get("status")) && "VERIFIED".equals(r.get("status")))) {
                best.put(key, r);
            }
        }
        return new ArrayList<>(best.values());
    }

    private static String text(Object v) {
        if (v == null) return null;
        if (v instanceof Timestamp t) return t.toLocalDateTime().toString();
        return v.toString();
    }
}
