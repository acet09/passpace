package com.passpace.repository;

import org.springframework.jdbc.core.JdbcTemplate;
import org.springframework.stereotype.Repository;

import java.util.LinkedHashMap;
import java.util.Map;

/**
 * [동건 · 12-02] AI 학습전략의 근거 조회 (읽기 전용). 기획안 미구현 #1.
 * 읽기: PASS_REVIEWS(유효 합격 후기의 학습 방식), REVIEW_SUBJECT_MENTIONS(과목이 어렵다·쉽다·건너뛰었다는 언급)
 * 용성이 채운 테이블을 읽기만 한다. 테이블·수집 코드는 건드리지 않는다.
 */
@Repository
public class StrategyEvidenceQuery {

    /** 과목 한 개에 대한 후기 언급 수 (후기 건수) */
    public record SubjectMentions(int difficult, int easy, int skipped) {
    }

    private final JdbcTemplate jdbc;

    public StrategyEvidenceQuery(JdbcTemplate jdbc) {
        this.jdbc = jdbc;
    }

    /** 학습 방식(THEORY / PAST_EXAM / BALANCED) → 유효 합격 후기 수. majorType 이 null 이면 전공 구분 없이 센다. */
    public Map<String, Integer> methodCounts(long certificationId, String examType, String majorType) {
        Map<String, Integer> counts = new LinkedHashMap<>();
        String sql = """
                SELECT study_method, COUNT(*) AS n FROM PASS_REVIEWS
                WHERE certification_id = ? AND exam_type = ? AND review_status = 'VALID'
                  AND study_method IS NOT NULL""" + (majorType == null ? "" : " AND major_type = ?")
                + " GROUP BY study_method ORDER BY n DESC";
        if (majorType == null)
            jdbc.query(sql, rs -> { counts.put(rs.getString(1), rs.getInt(2)); }, certificationId, examType);
        else
            jdbc.query(sql, rs -> { counts.put(rs.getString(1), rs.getInt(2)); }, certificationId, examType, majorType);
        return counts;
    }

    /** 과목 이름 → 어렵다·쉽다·건너뛰었다고 말한 유효 후기 수 */
    public Map<String, SubjectMentions> subjectMentions(long certificationId, String examType) {
        Map<String, int[]> raw = new LinkedHashMap<>();
        jdbc.query("""
                SELECT m.subject_name, m.mention_type, COUNT(DISTINCT m.review_id) AS n
                FROM REVIEW_SUBJECT_MENTIONS m JOIN PASS_REVIEWS r ON r.review_id = m.review_id
                WHERE r.certification_id = ? AND r.exam_type = ? AND r.review_status = 'VALID'
                  AND m.mention_type IN ('DIFFICULT', 'EASY', 'SKIPPED')
                GROUP BY m.subject_name, m.mention_type
                """, rs -> {
            int[] n = raw.computeIfAbsent(rs.getString(1), k -> new int[3]);
            switch (rs.getString(2)) {
                case "DIFFICULT" -> n[0] = rs.getInt(3);
                case "EASY" -> n[1] = rs.getInt(3);
                default -> n[2] = rs.getInt(3);
            }
        }, certificationId, examType);
        Map<String, SubjectMentions> result = new LinkedHashMap<>();
        raw.forEach((name, n) -> result.put(name, new SubjectMentions(n[0], n[1], n[2])));
        return result;
    }

    /** 자격증 이름으로 ID 찾기 (계획 카드의 key 에 ID 가 없을 때) */
    public Long findCertificationId(String certName) {
        return jdbc.query("SELECT certification_id FROM CERTIFICATIONS WHERE cert_name = ? AND active_yn = 'Y' LIMIT 1",
                rs -> rs.next() ? rs.getLong(1) : null, certName);
    }
}
