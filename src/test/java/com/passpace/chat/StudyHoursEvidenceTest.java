package com.passpace.chat;

import com.passpace.service.StudyHoursEvidence;
import org.junit.jupiter.api.Test;

import java.util.List;

import static org.junit.jupiter.api.Assertions.*;

/** [동건] 별도 추가 테스트: 데이터 표본 수, 공식 과목명, 잠정 값과 실제 측정의 구분. */
class StudyHoursEvidenceTest {
    @Test
    void informationProcessingWrittenUses2027FourSubjectsAndDisclosesNoDirect2027Sample() {
        var e = StudyHoursEvidence.informationProcessingWritten2027();
        assertEquals(List.of("소프트웨어 개발", "데이터베이스 구축", "프로그래밍 언어 활용", "정보시스템 구축관리"),
                e.subjects().stream().map(StudyHoursEvidence.SubjectEstimate::name).toList());
        assertEquals(0, e.matchingSyllabusAuthors());
        assertEquals(1, e.baselineAuthors());
        assertEquals(23.93, e.subjects().stream().mapToDouble(
                StudyHoursEvidence.SubjectEstimate::hours).sum(), 0.02);
        // [12-02] 합쳐진 '소프트웨어 개발'만 두 배가 되지 않게 4과목 균등 분배
        assertEquals(1, e.subjects().stream().map(StudyHoursEvidence.SubjectEstimate::hours).distinct().count());
        assertEquals(5.98, e.subjects().get(0).hours(), 0.001);
        assertTrue(e.warning().contains("평균"));
    }

    @Test
    void sqldKeepsOnlyCurrentTwoSubjectsAndDoesNotUseRetakeToComputeBaseline() {
        var e = StudyHoursEvidence.sqld();
        assertEquals(List.of("데이터 모델링의 이해", "SQL 기본 및 활용"),
                e.subjects().stream().map(StudyHoursEvidence.SubjectEstimate::name).toList());
        assertEquals(7.6, e.subjects().get(0).hours(), 0.01);
        assertEquals(11.4, e.subjects().get(1).hours(), 0.01);
        assertEquals(2, e.subjects().get(0).directAuthorCount());
        assertEquals(1, e.subjects().get(1).directAuthorCount());
        assertEquals(1, e.observations().stream().filter(
                StudyHoursEvidence.Observation::usedForBaseline).count());
    }

    @Test
    void newCertificatesSplitCollectedTotalByOfficialWeightsWithoutClaimingSubjectRecords() {
        var adsp = StudyHoursEvidence.adsp();
        assertEquals(List.of("데이터 이해", "데이터분석 기획", "데이터분석"),
                adsp.subjects().stream().map(StudyHoursEvidence.SubjectEstimate::name).toList());
        // 문항 수 10:10:30
        assertEquals(List.of(8.74, 8.74, 26.22),
                adsp.subjects().stream().map(StudyHoursEvidence.SubjectEstimate::hours).toList());
        var written = StudyHoursEvidence.computerLiteracy1Written();
        assertEquals(List.of("컴퓨터 일반", "스프레드시트 일반", "데이터베이스 일반"),
                written.subjects().stream().map(StudyHoursEvidence.SubjectEstimate::name).toList());
        assertEquals(2, written.observations().stream()
                .filter(StudyHoursEvidence.Observation::usedForBaseline).count());
        var practical = StudyHoursEvidence.computerLiteracy1Practical();
        assertEquals(List.of(30.0, 30.0),
                practical.subjects().stream().map(StudyHoursEvidence.SubjectEstimate::hours).toList());
        // 기준값 = 근거 9건 환산값의 중앙값
        double[] cases = practical.observations().stream()
                .mapToDouble(StudyHoursEvidence.Observation::totalHours).sorted().toArray();
        assertEquals(9, cases.length);
        assertEquals(practical.referenceTotalHours(), cases[4]);
        for (var e : List.of(adsp, written, practical)) {
            assertTrue(StudyHoursEvidence.usesOfficialWeights(e));
            assertEquals(e.referenceTotalHours(), e.subjects().stream().mapToDouble(
                    StudyHoursEvidence.SubjectEstimate::hours).sum(), 0.02);
            // 과목별로 직접 잰 기록은 없다고 표시한다
            assertTrue(e.subjects().stream().allMatch(s -> s.directAuthorCount() == 0
                    && s.directlyRecordedHours() == 0 && s.hours() > 0));
            assertTrue(e.baselineAuthors() < 50);
            assertTrue(e.warning().contains("50명"));
            assertTrue(e.observations().stream().allMatch(o -> o.url().isEmpty() || o.url().startsWith("https://")));
        }
        assertFalse(StudyHoursEvidence.usesOfficialWeights(StudyHoursEvidence.sqld()));
    }

    @Test
    void allSourcesAreExternalEvidenceAndNoSubjectClaimIsFiftyPersonAverage() {
        for (var e : List.of(StudyHoursEvidence.informationProcessingWritten2027(),
                StudyHoursEvidence.sqld(), StudyHoursEvidence.informationProcessingPractical())) {
            assertTrue(e.baselineAuthors() < 50);
            assertTrue(e.observations().stream().allMatch(o -> o.url().startsWith("https://")));
            assertTrue(e.subjects().stream().allMatch(s -> s.hours() > 0));
            assertTrue(e.warning().contains("50명"));
        }
    }

    @Test
    void newCertificatesUseTeamDbMedianSplitByOfficialWeights() {
        // [12-02] 산업안전기사·컴활 2급·빅데이터분석기사·전산회계: 팀 공용 DB(후기 69,670건)의 확정 중앙값을
        //         공식 문항 수·배점 비율로 나눈 기본값 (서버가 보는 DB 에 확정 행이 있으면 그 값이 우선)
        var safety = StudyHoursEvidence.industrialSafetyWritten();
        assertEquals(6, safety.subjects().size());
        assertEquals(45.5, safety.referenceTotalHours());
        assertEquals(113, safety.baselineAuthors());
        assertEquals(1, safety.subjects().stream().map(StudyHoursEvidence.SubjectEstimate::hours).distinct().count());
        assertEquals(List.of("컴퓨터 일반", "스프레드시트 일반"), StudyHoursEvidence.computerLiteracy2Written()
                .subjects().stream().map(StudyHoursEvidence.SubjectEstimate::name).toList());
        assertEquals(List.of(10.5, 10.5, 10.5, 10.5), StudyHoursEvidence.bigDataWritten()
                .subjects().stream().map(StudyHoursEvidence.SubjectEstimate::hours).toList());
        // 전산회계: 이론 30점 : 실무 70점
        assertEquals(List.of(31.5, 73.5), StudyHoursEvidence.accounting1()
                .subjects().stream().map(StudyHoursEvidence.SubjectEstimate::hours).toList());
        assertEquals(List.of(18.9, 44.1), StudyHoursEvidence.accounting2()
                .subjects().stream().map(StudyHoursEvidence.SubjectEstimate::hours).toList());
        assertEquals(List.of("이론 (회계원리)", "실무 (KcLep 프로그램)"), StudyHoursEvidence.accounting2()
                .subjects().stream().map(StudyHoursEvidence.SubjectEstimate::name).toList());
        for (var e : List.of(safety, StudyHoursEvidence.industrialSafetyPractical(),
                StudyHoursEvidence.computerLiteracy2Written(), StudyHoursEvidence.computerLiteracy2Practical(),
                StudyHoursEvidence.bigDataWritten(), StudyHoursEvidence.bigDataPractical(),
                StudyHoursEvidence.accounting1(), StudyHoursEvidence.accounting2())) {
            assertTrue(StudyHoursEvidence.usesOfficialWeights(e));
            assertEquals(e.referenceTotalHours(), e.subjects().stream().mapToDouble(
                    StudyHoursEvidence.SubjectEstimate::hours).sum(), 0.05);
            // 과목별로 직접 잰 기록은 없다 → 과목당 50명 기준 미충족을 알린다
            assertTrue(e.subjects().stream().allMatch(s -> s.directAuthorCount() == 0 && s.hours() > 0));
            assertTrue(e.warning().contains("50명"));
        }
    }

    /** [12-05] IT 자격증 11종: 과목 시간의 합이 총 시간과 같고, 배점이 다른 시험은 그 비율대로 나뉜다. */
    @org.junit.jupiter.api.Test
    void added1205EstimatesSplitTheMedianByOfficialWeights() {
        java.util.List<StudyHoursEvidence.CertificateEstimate> all = java.util.List.of(
                StudyHoursEvidence.infoSecurityWritten(), StudyHoursEvidence.infoSecurityPractical(),
                StudyHoursEvidence.infoProcessingIndustrialWritten(), StudyHoursEvidence.infoProcessingIndustrialPractical(),
                StudyHoursEvidence.officeAutomationWritten(), StudyHoursEvidence.officeAutomationPractical(),
                StudyHoursEvidence.webDesignWritten(), StudyHoursEvidence.webDesignPractical(),
                StudyHoursEvidence.computerGraphicsWritten(), StudyHoursEvidence.computerGraphicsPractical(),
                StudyHoursEvidence.networkAdmin2Written(), StudyHoursEvidence.networkAdmin2Practical(),
                StudyHoursEvidence.linuxMaster2(), StudyHoursEvidence.sqlp(), StudyHoursEvidence.adpWritten(),
                StudyHoursEvidence.adpPractical(), StudyHoursEvidence.dasp(), StudyHoursEvidence.awsSaa());
        for (StudyHoursEvidence.CertificateEstimate e : all) {
            double sum = e.subjects().stream().mapToDouble(StudyHoursEvidence.SubjectEstimate::hours).sum();
            org.junit.jupiter.api.Assertions.assertEquals(e.referenceTotalHours(), sum, 0.05, e.version());
            org.junit.jupiter.api.Assertions.assertTrue(StudyHoursEvidence.usesOfficialWeights(e), e.version());
            org.junit.jupiter.api.Assertions.assertTrue(e.observations().get(0).title().contains("2026-12-05"), e.version());
        }
        // SQLP 10 : 20 : 70, ADP 필기는 데이터분석이 60%
        org.junit.jupiter.api.Assertions.assertEquals(57.75, StudyHoursEvidence.sqlp().subjects().get(2).hours(), 0.001);
        org.junit.jupiter.api.Assertions.assertEquals(81.0, StudyHoursEvidence.adpWritten().subjects().get(3).hours(), 0.001);
        // 예전 자격증의 근거 문구는 그대로 2026-12-02 기준
        org.junit.jupiter.api.Assertions.assertTrue(
                StudyHoursEvidence.accounting1().observations().get(0).title().contains("2026-12-02"));
    }
}
