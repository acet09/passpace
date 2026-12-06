package com.passpace.collect.llm;

import com.passpace.repository.PassReviewRepository.RejudgeTarget;
import org.slf4j.Logger;
import org.slf4j.LoggerFactory;
import org.springframework.dao.DataAccessException;
import org.springframework.jdbc.core.JdbcTemplate;
import org.springframework.stereotype.Repository;

import java.sql.Date;
import java.util.ArrayDeque;
import java.util.ArrayList;
import java.util.HashMap;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;

/**
 * [용성 · 12-06] LLM 보정 대상 고르기와 처리 기록 (REVIEW_LLM_EXTRACTIONS, db/03_llm_extraction.sql).
 *
 *  - 대상: 아직 LLM 으로 보지 않은 VALID 후기와 '확인 필요'로 멈춘 PENDING 후기 ([12-06 비용 절감] pick 참고).
 *          통계에 쓰이는 후기는 모두, 나머지는 자격증마다 최대 per-cert-cap 건(처리한 것 포함)까지.
 *  - 기록: 후기마다 모델·재처리 여부·토큰 수·결과를 남긴다 → 다시 고르지 않고, 실제 비용을 셀 수 있다.
 *  - 테이블이 없으면(옛 DB) 대상은 0건이고 아무것도 쓰지 않는다.
 */
@Repository
public class JdbcLlmExtractionRepository {

    private static final Logger log = LoggerFactory.getLogger(JdbcLlmExtractionRepository.class);

    private final JdbcTemplate jdbc;

    public JdbcLlmExtractionRepository(JdbcTemplate jdbc) {
        this.jdbc = jdbc;
    }

    public boolean tableExists() {
        try {
            Integer n = jdbc.queryForObject("""
                    SELECT COUNT(*) FROM information_schema.TABLES
                    WHERE TABLE_SCHEMA = DATABASE() AND UPPER(TABLE_NAME) = 'REVIEW_LLM_EXTRACTIONS'
                    """, Integer.class);
            return n != null && n > 0;
        } catch (DataAccessException e) {
            return false;
        }
    }

    public String certName(long certificationId) {
        List<String> names = jdbc.queryForList(
                "SELECT cert_name FROM CERTIFICATIONS WHERE certification_id = ?", String.class, certificationId);
        return names.isEmpty() ? "" : names.get(0);
    }

    public List<String> subjectNames(long certificationId) {
        return jdbc.queryForList("""
                SELECT subject_name FROM CERTIFICATION_SUBJECTS WHERE certification_id = ?
                ORDER BY display_order IS NULL, display_order, certification_subject_id
                """, String.class, certificationId);
    }

    /** 대상 수 (네트워크 요청 없음) */
    public int countTargets(int perCertCap) {
        return targets(perCertCap, Integer.MAX_VALUE).size();
    }

    /** [12-06 비용 절감] 대상 등급: 통계에 쓰이는 VALID 후기 / '확인 필요'로 멈춘 후기 / 나머지 VALID */
    static final int STATS = 1, NEEDS_CHECK = 2, OTHER = 3;

    /** 고를 후보 1건 */
    record Candidate(RejudgeTarget target, int tier) {
    }

    /**
     * @param perCertCap 자격증마다 LLM 으로 볼 최대 건수 (이미 본 것 포함). 통계에 쓰이는 후기에는 적용하지 않는다
     * @param limit      이번 실행 최대 건수
     */
    public List<RejudgeTarget> targets(int perCertCap, int limit) {
        if (!tableExists()) return List.of();
        Map<Long, Integer> done = new HashMap<>();
        jdbc.query("""
                SELECT p.certification_id, COUNT(*) n FROM REVIEW_LLM_EXTRACTIONS e
                JOIN PASS_REVIEWS p ON p.review_id = e.review_id GROUP BY p.certification_id
                """, rs -> {
            done.put(rs.getLong(1), rs.getInt(2));
        });
        // 통계(StudyReferenceAggregator.loadSamples)에 들어가는 후기: VALID·합격·최근·시간 직접 계산 가능(총 시간 또는 기간×하루)
        List<Candidate> rows = jdbc.query("""
                SELECT p.review_id, p.source_url, p.certification_id, c.source_exam_code, p.posted_at,
                       CASE WHEN p.review_status = 'VALID' AND p.pass_yn = 'Y'
                                 AND (p.total_hours IS NOT NULL OR (p.prep_days IS NOT NULL AND p.daily_minutes IS NOT NULL))
                                 AND (p.posted_at >= '2024-01-01' OR (p.posted_at IS NULL AND p.exam_year >= 2024)) THEN 1
                            WHEN p.review_status = 'PENDING' THEN 2
                            ELSE 3 END tier
                FROM PASS_REVIEWS p JOIN CERTIFICATIONS c ON c.certification_id = p.certification_id
                WHERE p.source_url IS NOT NULL
                  AND (p.review_status = 'VALID'
                       OR (p.review_status = 'PENDING' AND p.exclude_reason LIKE '%확인 필요%'))
                  AND NOT EXISTS (SELECT 1 FROM REVIEW_LLM_EXTRACTIONS e WHERE e.review_id = p.review_id)
                ORDER BY tier, p.certification_id, (p.pass_yn = 'Y') DESC, p.review_id
                """, (rs, i) -> {
            Date posted = rs.getDate("posted_at");
            return new Candidate(new RejudgeTarget(
                    rs.getLong("review_id"), rs.getString("source_url"), rs.getLong("certification_id"),
                    rs.getString("source_exam_code"), posted == null ? null : posted.toLocalDate()), rs.getInt("tier"));
        });
        return pick(rows, done, perCertCap, limit);
    }

    /**
     * [12-06 비용 절감] 돈 대비 효과가 큰 후기부터 고른다.
     *  1) 통계에 쓰이는 후기: 사용자에게 보이는 참고시간을 바로 바꾸므로 상한 없이
     *  2) '확인 필요'로 멈춘 후기: 표본을 늘린다. 자격증 상한 안에서
     *  3) 나머지 VALID 후기: 공부 팁·난이도 재료. 자격증 상한 안에서
     * 등급 안에서는 자격증을 번갈아 고른다(건수 제한이 있을 때 고르게). 결과는 우선순위 순서 → 자르고 나서 groupByCert.
     */
    static List<RejudgeTarget> pick(List<Candidate> rows, Map<Long, Integer> done, int perCertCap, int limit) {
        Map<Long, Integer> room = new HashMap<>();
        List<RejudgeTarget> out = new ArrayList<>();
        for (int tier : new int[]{STATS, NEEDS_CHECK, OTHER}) {
            Map<Long, ArrayDeque<RejudgeTarget>> byCert = new LinkedHashMap<>();
            for (Candidate c : rows) {
                if (c.tier() != tier) continue;
                long cert = c.target().certificationId();
                byCert.computeIfAbsent(cert, k -> new ArrayDeque<>()).add(c.target());
                room.computeIfAbsent(cert, k -> Math.max(0, perCertCap - done.getOrDefault(k, 0)));
            }
            boolean capped = tier != STATS;
            boolean added = true;
            while (out.size() < limit && added) {
                added = false;
                for (Map.Entry<Long, ArrayDeque<RejudgeTarget>> e : byCert.entrySet()) {
                    if (out.size() >= limit) break;
                    if (capped && room.get(e.getKey()) <= 0) continue;
                    RejudgeTarget t = e.getValue().poll();
                    if (t == null) continue;
                    out.add(t);
                    room.merge(e.getKey(), -1, Integer::sum);
                    added = true;
                }
            }
        }
        return out;
    }

    /** 처리 순서: 자격증끼리 묶는다(같은 스키마·과목 목록이 이어져 프롬프트 캐시가 잘 맞게). 자격증 안 순서는 유지 */
    public static List<RejudgeTarget> groupByCert(List<RejudgeTarget> targets) {
        List<RejudgeTarget> grouped = new ArrayList<>(targets);
        grouped.sort(java.util.Comparator.comparingLong(RejudgeTarget::certificationId));   // 안정 정렬
        return grouped;
    }

    /**
     * 처리 기록 1건 (같은 후기면 덮어씀).
     *
     * @param result APPLIED(LLM 값 반영) / NOT_REVIEW(개인 후기 아님으로 제외) / FALLBACK(LLM 실패, 규칙 값 유지) / NO_BODY(본문 없음)
     */
    public void record(long reviewId, String result, String model, boolean rechecked, Boolean personalReview,
                       long inputTokens, long outputTokens, int issueCount, String note) {
        record(reviewId, result, model, rechecked, personalReview, inputTokens, outputTokens, issueCount, note, null);
    }

    private volatile Boolean extraColumn;

    /** [3차] extra_json 칸(db/03 의 ALTER)이 있는가. 없으면 추가 정보는 저장하지 않는다 */
    boolean hasExtraColumn() {
        if (extraColumn == null) {
            try {
                Integer n = jdbc.queryForObject("""
                        SELECT COUNT(*) FROM information_schema.columns
                        WHERE table_schema = DATABASE() AND UPPER(table_name) = 'REVIEW_LLM_EXTRACTIONS'
                          AND column_name = 'extra_json'
                        """, Integer.class);
                extraColumn = n != null && n > 0;
            } catch (DataAccessException e) {
                extraColumn = false;
            }
        }
        return extraColumn;
    }

    /** @param extraJson 학습 방식·과목별 공부법 (LlmReviewExtras.toJson). null 이면 비움 */
    public void record(long reviewId, String result, String model, boolean rechecked, Boolean personalReview,
                       long inputTokens, long outputTokens, int issueCount, String note, String extraJson) {
        if (hasExtraColumn()) {
            try {
                jdbc.update("""
                        INSERT INTO REVIEW_LLM_EXTRACTIONS
                          (review_id, result, model, rechecked_yn, personal_review_yn, input_tokens, output_tokens, issue_count, note, extra_json)
                        VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
                        ON DUPLICATE KEY UPDATE result = VALUES(result), model = VALUES(model), rechecked_yn = VALUES(rechecked_yn),
                          personal_review_yn = VALUES(personal_review_yn), input_tokens = VALUES(input_tokens),
                          output_tokens = VALUES(output_tokens), issue_count = VALUES(issue_count), note = VALUES(note),
                          extra_json = VALUES(extra_json), processed_at = CURRENT_TIMESTAMP
                        """,
                        reviewId, result, model, rechecked ? "Y" : "N",
                        personalReview == null ? null : (personalReview ? "Y" : "N"),
                        inputTokens, outputTokens, issueCount, note == null ? null : cut(note, 500), extraJson);
            } catch (DataAccessException e) {
                log.warn("LLM 처리 기록 실패 review_id={}: {}", reviewId, e.getMostSpecificCause().getMessage());
            }
            return;
        }
        try {
            jdbc.update("""
                    INSERT INTO REVIEW_LLM_EXTRACTIONS
                      (review_id, result, model, rechecked_yn, personal_review_yn, input_tokens, output_tokens, issue_count, note)
                    VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)
                    ON DUPLICATE KEY UPDATE result = VALUES(result), model = VALUES(model), rechecked_yn = VALUES(rechecked_yn),
                      personal_review_yn = VALUES(personal_review_yn), input_tokens = VALUES(input_tokens),
                      output_tokens = VALUES(output_tokens), issue_count = VALUES(issue_count), note = VALUES(note),
                      processed_at = CURRENT_TIMESTAMP
                    """,
                    reviewId, result, model, rechecked ? "Y" : "N",
                    personalReview == null ? null : (personalReview ? "Y" : "N"),
                    inputTokens, outputTokens, issueCount, note == null ? null : cut(note, 500));
        } catch (DataAccessException e) {
            log.warn("LLM 처리 기록 실패 review_id={}: {}", reviewId, e.getMostSpecificCause().getMessage());
        }
    }

    /** LLM 값으로 다시 채우기 전에 그 후기의 과목 언급을 지운다 (LLM 결과를 쓸 때만 부른다) */
    public int clearMentions(long reviewId) {
        try {
            return jdbc.update("DELETE FROM REVIEW_SUBJECT_MENTIONS WHERE review_id = ?", reviewId);
        } catch (DataAccessException e) {
            return 0;
        }
    }

    private static String cut(String s, int max) {
        return s.length() > max ? s.substring(0, max) : s;
    }
}
