package com.passpace.repository;

import com.passpace.service.ReferenceMath;
import com.passpace.service.StudyReferenceAggregator;

import com.passpace.constant.ExamType;
import com.passpace.constant.MajorType;
import com.passpace.domain.StudyReference;
import com.passpace.domain.StudyReference.SubjectHours;
import org.springframework.dao.DataAccessException;
import org.springframework.jdbc.core.JdbcTemplate;
import org.springframework.stereotype.Component;

import java.util.ArrayList;
import java.util.HashMap;
import java.util.List;
import java.util.Map;
import java.util.Optional;

/**
 * [용성 → 동건 제공] 공통 계약 StudyReferenceQuery 구현. STUDY_REFERENCE_STATS 를 읽는다.
 *
 * 1) 해당 전공 VERIFIED → 2) 전공 전체 VERIFIED → 3) PROVISIONAL 순서로 자격증 전체 시간을 고른다.
 * 과목별 시간은 VERIFIED 총시간(중앙값) × 잠정 과목 비율 (ReferenceMath.splitByRatio).
 * [11-16] 과목 비율은 동건 플래너가 정한다 (ReviewBasedPlannerController). 여기서는 기존 잠정 비율로만 나눈다.
 * 행 자체는 02_seed.sql(잠정값)과 StudyReferenceAggregator(후기 집계)가 만든다.
 */
@Component
public class JdbcStudyReferenceQuery implements StudyReferenceQuery {

    private final JdbcTemplate jdbc;

    public JdbcStudyReferenceQuery(JdbcTemplate jdbc) {
        this.jdbc = jdbc;
    }

    @Override
    public Optional<StudyReference> find(long certificationId, ExamType examType, MajorType major) {
        String exam = examType.name();
        Map<String, Object> verified = null;
        MajorType appliedMajor = null;
        if (major != null) {
            verified = totalRow(certificationId, exam, major.name(), "VERIFIED");
            if (verified != null) appliedMajor = major;
        }
        if (verified == null) {
            verified = totalRow(certificationId, exam, null, "VERIFIED");
        }
        Map<String, Object> provisional = totalRow(certificationId, exam, null, "PROVISIONAL");
        Map<String, Object> chosen = verified != null ? verified : provisional;

        // 과목 목록(순서) + 과목별 잠정 시간
        List<Map<String, Object>> subjectRows = jdbc.queryForList("""
                SELECT s.certification_subject_id AS subject_id, s.subject_name,
                       r.mean_hours AS provisional_hours, r.source_note
                FROM CERTIFICATION_SUBJECTS s
                LEFT JOIN STUDY_REFERENCE_STATS r
                       ON r.certification_subject_id = s.certification_subject_id
                      AND r.major_type IS NULL AND r.stat_status = 'PROVISIONAL'
                WHERE s.certification_id = ? AND s.exam_type = ?
                ORDER BY s.display_order, s.certification_subject_id
                """, certificationId, exam);
        if (chosen == null && subjectRows.stream().allMatch(r -> r.get("provisional_hours") == null)) {
            return Optional.empty();
        }

        List<Double> provisionalHours = new ArrayList<>();
        for (Map<String, Object> r : subjectRows) {
            provisionalHours.add(toDouble(r.get("provisional_hours")));
        }
        double total = chosen != null ? toDouble(chosen.get("mean_hours"))
                : provisionalHours.stream().filter(h -> h != null).mapToDouble(Double::doubleValue).sum();
        int sample = chosen != null && chosen.get("sample_count") != null ? ((Number) chosen.get("sample_count")).intValue() : 0;
        boolean isVerified = verified != null;

        List<SubjectHours> subjects = new ArrayList<>();
        if (isVerified) {
            List<Double> split = ReferenceMath.splitByRatio(total, provisionalHours);
            // [12-03] 수집한 후기에 과목별 공부시간이 적혀 있으면 그 비율로 다시 나눈다 (2과목 이상에 값이 있을 때).
            Map<Long, double[]> collected = collectedSubjectHours(certificationId, exam);
            boolean[] fromReviews = applyCollectedRatio(total, split, subjectRows, collected);
            for (int i = 0; i < subjectRows.size(); i++) {
                Map<String, Object> r = subjectRows.get(i);
                long subjectId = ((Number) r.get("subject_id")).longValue();
                String basis = fromReviews[i]
                        ? COLLECTED_RATIO + " (과목별 공부시간 언급 " + (int) collected.get(subjectId)[1] + "건 중앙값, 2024년 이후)"
                        : "총 학습시간 실측 " + sample + "건 중앙값 × 과목 비율(잠정)";
                subjects.add(new SubjectHours(subjectId, (String) r.get("subject_name"), split.get(i), basis));
            }
        } else {
            for (int i = 0; i < subjectRows.size(); i++) {
                Map<String, Object> r = subjectRows.get(i);
                Double h = provisionalHours.get(i);
                subjects.add(new SubjectHours(((Number) r.get("subject_id")).longValue(), (String) r.get("subject_name"),
                        h == null ? 0 : h, r.get("source_note") == null ? "잠정값" : "잠정값 · " + r.get("source_note")));
            }
        }
        String note = chosen == null ? "과목별 잠정값만 있음"
                : (String) chosen.get("source_note");
        return Optional.of(new StudyReference(certificationId, examType, appliedMajor, ReferenceMath.round2(total), sample,
                isVerified ? toDouble(chosen.get("min_hours")) : null,
                isVerified ? toDouble(chosen.get("max_hours")) : null,
                isVerified, note, List.copyOf(subjects)));
    }

    /** [12-03] 과목 시간의 근거가 "수집한 과목별 공부시간 비율"임을 알리는 표시 (ReviewBasedPlannerController 가 본다). */
    public static final String COLLECTED_RATIO = "수집 과목 비율";

    /**
     * [12-03] 과목별 공부시간 언급(REVIEW_SUBJECT_MENTIONS, HOURS)의 과목별 중앙값과 건수.
     * 합격 후기 · 제외되지 않은 글 · 2024년 이후 글만 본다. 읽지 못하면 빈 값(기존 비율 그대로).
     * 값: 과목 번호 → {중앙값(시간), 건수}
     */
    Map<Long, double[]> collectedSubjectHours(long certificationId, String exam) {
        Map<Long, List<Double>> hours = new HashMap<>();
        try {
            jdbc.query("""
                    SELECT m.certification_subject_id AS subject_id, m.study_hours
                    FROM REVIEW_SUBJECT_MENTIONS m
                    JOIN PASS_REVIEWS p ON p.review_id = m.review_id
                    JOIN CERTIFICATION_SUBJECTS s ON s.certification_subject_id = m.certification_subject_id
                    WHERE s.certification_id = ? AND s.exam_type = ?
                      AND m.mention_type = 'HOURS' AND m.study_hours > 0
                      AND p.pass_yn = 'Y' AND p.review_status IN ('VALID', 'PENDING')
                      AND (p.posted_at >= '2024-01-01' OR (p.posted_at IS NULL AND p.exam_year >= 2024))
                    """, (rs, n) -> {
                        hours.computeIfAbsent(rs.getLong("subject_id"), k -> new ArrayList<>()).add(rs.getDouble("study_hours"));
                        return null;
                    }, certificationId, exam);
        } catch (DataAccessException e) {
            return Map.of();
        }
        Map<Long, double[]> out = new HashMap<>();
        hours.forEach((id, list) -> out.put(id, new double[]{ReferenceMath.median(list), list.size()}));
        return out;
    }

    /**
     * [12-03] 수집한 과목별 시간이 2과목 이상에 있으면, 그 과목들이 차지하던 몫을 수집 비율대로 다시 나눈다.
     * 값이 없는 과목은 기존 몫을 그대로 둔다. 돌려주는 값: 과목마다 수집 비율을 썼는지.
     */
    static boolean[] applyCollectedRatio(double total, List<Double> split, List<Map<String, Object>> subjectRows,
                                         Map<Long, double[]> collected) {
        boolean[] used = new boolean[subjectRows.size()];
        double share = 0, sum = 0;
        int known = 0;
        for (int i = 0; i < subjectRows.size(); i++) {
            double[] c = collected.get(((Number) subjectRows.get(i).get("subject_id")).longValue());
            if (c != null && c[0] > 0) {
                known++;
                share += split.get(i);
                sum += c[0];
            }
        }
        if (known < 2 || !(sum > 0) || !(share > 0)) return used;
        for (int i = 0; i < subjectRows.size(); i++) {
            double[] c = collected.get(((Number) subjectRows.get(i).get("subject_id")).longValue());
            if (c != null && c[0] > 0) {
                split.set(i, ReferenceMath.round2(share * c[0] / sum));
                used[i] = true;
            }
        }
        return used;
    }

    /** 자격증 전체(과목 NULL) 행 하나. major 가 null 이면 전공 구분 없는 행 */
    private Map<String, Object> totalRow(long certId, String exam, String major, String status) {
        List<Map<String, Object>> rows = jdbc.queryForList("""
                SELECT mean_hours, min_hours, max_hours, sample_count, source_note
                FROM STUDY_REFERENCE_STATS
                WHERE certification_id = ? AND exam_type = ? AND certification_subject_id IS NULL
                  AND stat_status = ? AND (major_type <=> ?)
                ORDER BY updated_at DESC LIMIT 1
                """, certId, exam, status, major);
        return rows.isEmpty() ? null : rows.get(0);
    }

    private static Double toDouble(Object v) {
        return v == null ? null : ((Number) v).doubleValue();
    }
}
