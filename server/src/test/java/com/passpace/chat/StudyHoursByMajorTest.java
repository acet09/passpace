package com.passpace.chat;

import com.passpace.controller.MultiGoalPlannerController;
import com.passpace.controller.MultiGoalPlannerController.CatalogResponse;
import com.passpace.service.StudyHoursByMajor;
import com.passpace.service.StudyHoursByMajor.Qualification;
import com.passpace.dto.ResponseDto;
import com.passpace.jwt.JwtPrincipal;
import com.passpace.constant.MajorType;
import org.junit.jupiter.api.Test;
import org.springframework.jdbc.core.JdbcTemplate;
import org.springframework.http.ResponseEntity;

import java.util.List;
import java.util.Map;

import static org.junit.jupiter.api.Assertions.*;
import org.springframework.jdbc.core.RowMapper;
//import static org.mockito.ArgumentMatchers.anyString;
//import static org.mockito.Mockito.*;

/** [동건] 전공 그룹 통계와 개인 이해도는 별개이며 세션으로 그룹을 결정한다. */
class StudyHoursByMajorTest {

    @Test
    void sourceCasesAreSeparatedWithoutInventingNonMajorAverage() {
        var counts = StudyHoursByMajor.counts(Qualification.IP_WRITTEN_2027);
        assertEquals(1, counts.major());
        assertEquals(0, counts.nonMajor());
        assertEquals(0, counts.sameSyllabusMajor());
        assertEquals(0, counts.sameSyllabusNonMajor());
        assertEquals(1, StudyHoursByMajor.subjectAuthors(Qualification.IP_WRITTEN_2027,
                MajorType.MAJOR, "소프트웨어 개발", false));
        assertEquals(0, StudyHoursByMajor.subjectAuthors(Qualification.IP_WRITTEN_2027,
                MajorType.MAJOR, "소프트웨어 개발", true));
        assertEquals(0, StudyHoursByMajor.subjectAuthors(Qualification.IP_WRITTEN_2027,
                MajorType.NON_MAJOR, "소프트웨어 개발", false));
    }

    @Test
    void unknownMajorSqldObservationsNeverBecomeMajorOrNonMajor() {
        var counts = StudyHoursByMajor.counts(Qualification.SQLD);
        assertEquals(0, counts.major());
        assertEquals(0, counts.nonMajor());
        assertEquals(2, counts.unclassified());
        var major = StudyHoursByMajor.resolve(Qualification.SQLD, MajorType.MAJOR);
        var nonMajor = StudyHoursByMajor.resolve(Qualification.SQLD, MajorType.NON_MAJOR);
        assertTrue(major.fallback());
        assertTrue(nonMajor.fallback());
        assertEquals(0, major.groupAuthors());
        assertEquals(0, nonMajor.groupAuthors());
        assertEquals("UNCLASSIFIED", nonMajor.sourceGroup());
        assertTrue(nonMajor.warning().contains("평균이 아닙니다"));
    }

    @Test
    void relatedMajorIsNotSilentlyMergedWithMajor() {
        var related = StudyHoursByMajor.resolve(Qualification.IP_WRITTEN_2027, MajorType.RELATED);
        assertEquals(0, related.groupAuthors());
        assertTrue(related.fallback());
        var major = StudyHoursByMajor.resolve(Qualification.IP_WRITTEN_2027, MajorType.MAJOR);
        assertEquals(1, major.groupAuthors());
        assertFalse(major.fallback());
        assertThrows(IllegalArgumentException.class,
                () -> StudyHoursByMajor.resolve(Qualification.SQLD, null));
    }

    @Test
    void catalogSelectsGroupFromSessionAndNotFromClient() {
//        JdbcTemplate jdbc = mock(JdbcTemplate.class);
//        when(jdbc.queryForList(anyString())).thenReturn(List.of());
        JdbcTemplate jdbc = new JdbcTemplate() {
            @Override
            public List<Map<String, Object>> queryForList(String sql) { return List.of(); }
            @Override
            public <T> List<T> query(String sql, RowMapper<T> rm, Object... args) { return List.of(); }
        };
        var controller = new MultiGoalPlannerController(jdbc);

        // [JWT] 응답은 {status, code, data} 로 감싸져 있으므로 data 를 꺼낸다
        CatalogResponse major = (CatalogResponse) ((ResponseDto<?>) controller.catalog(loginUser(MajorType.MAJOR)).getBody()).getData();
        CatalogResponse nonMajor = (CatalogResponse) ((ResponseDto<?>) controller.catalog(loginUser(MajorType.NON_MAJOR)).getBody()).getData();
        assertNotNull(major);
        assertNotNull(nonMajor);
        assertEquals("MAJOR", major.loginMajor());
        assertEquals("NON_MAJOR", nonMajor.loginMajor());
        assertEquals(1, major.goals().stream().filter(g -> g.certificationName().startsWith("정보처리기사 필기"))
                .findFirst().orElseThrow().majorEvidence().groupAuthors());
        assertEquals(0, nonMajor.goals().stream().filter(g -> g.certificationName().startsWith("정보처리기사 필기"))
                .findFirst().orElseThrow().majorEvidence().groupAuthors());
        assertTrue(nonMajor.goals().stream().filter(g -> g.certificationName().startsWith("정보처리기사 필기"))
                .findFirst().orElseThrow().majorEvidence().fallback());
    }

    @Test
    void catalogOffersAdspAndComputerLiteracyNextToExistingCertificates() {
        JdbcTemplate jdbc = new JdbcTemplate() {
            @Override
            public List<Map<String, Object>> queryForList(String sql) { return List.of(); }
            @Override
            public <T> List<T> query(String sql, RowMapper<T> rm, Object... args) { return List.of(); }
        };
        CatalogResponse catalog = (CatalogResponse) ((ResponseDto<?>) new MultiGoalPlannerController(jdbc)
                .catalog(loginUser(MajorType.NON_MAJOR)).getBody()).getData();
        // 기존 3개의 이름·키·순서는 그대로, 새 자격증은 그 뒤에 붙는다
        assertEquals(List.of("demo-SQLD-WRITTEN", "demo-IPE-WRITTEN", "demo-IPE-PRACTICAL",
                        "demo-ADSP-WRITTEN", "demo-CA1-WRITTEN", "demo-CA1-PRACTICAL",
                        // [12-02] 컴활 2급·빅데이터분석기사 ([12-07] 산업안전기사·전산회계는 IT 아님 → 뺐다)
                        "demo-CA2-WRITTEN", "demo-CA2-PRACTICAL",
                        "demo-BIGDATA-WRITTEN", "demo-BIGDATA-PRACTICAL",
                        // [12-05] IT 자격증 11종
                        "demo-SECENG-WRITTEN", "demo-SECENG-PRACTICAL", "demo-INFOIND-WRITTEN", "demo-INFOIND-PRACTICAL",
                        "demo-OFFICEIND-WRITTEN", "demo-OFFICEIND-PRACTICAL", "demo-WEBDESIGN-WRITTEN",
                        "demo-WEBDESIGN-PRACTICAL", "demo-CGRAPHIC-WRITTEN", "demo-CGRAPHIC-PRACTICAL",
                        "demo-NETADMIN2-WRITTEN", "demo-NETADMIN2-PRACTICAL", "demo-LINUX2-WRITTEN",
                        // [12-07] 리눅스마스터 2급 1차·2차는 전체(LINUX2) 바로 뒤에 온다
                        "demo-LINUX2_1-WRITTEN", "demo-LINUX2_2-WRITTEN", "demo-LINUX1-WRITTEN", "demo-LINUX1-PRACTICAL", "demo-SQLP-WRITTEN",
                        "demo-ADP-WRITTEN", "demo-ADP-PRACTICAL", "demo-DASP-WRITTEN", "demo-AWSSAA-WRITTEN"),
                catalog.goals().stream().map(MultiGoalPlannerController.GoalCatalog::key).toList());
        assertEquals(List.of("SQLD", "정보처리기사 필기 (2027~)", "정보처리기사 실기",
                        "ADsP", "컴퓨터활용능력 1급 필기", "컴퓨터활용능력 1급 실기",
                        "컴퓨터활용능력 2급 필기", "컴퓨터활용능력 2급 실기",
                        "빅데이터분석기사 필기", "빅데이터분석기사 실기",
                        "정보보안기사 필기", "정보보안기사 실기", "정보처리산업기사 필기", "정보처리산업기사 실기",
                        "사무자동화산업기사 필기", "사무자동화산업기사 실기", "웹디자인개발기능사 필기", "웹디자인개발기능사 실기",
                        "컴퓨터그래픽기능사 필기", "컴퓨터그래픽기능사 실기", "네트워크관리사 2급 필기", "네트워크관리사 2급 실기",
                        "리눅스마스터 2급", "리눅스마스터 2급 1차", "리눅스마스터 2급 2차", "리눅스마스터 1급 1차", "리눅스마스터 1급 2차", "SQLP", "ADP 필기", "ADP 실기", "DAsP", "AWS SAA"),
                catalog.goals().stream().map(MultiGoalPlannerController.GoalCatalog::certificationName).toList());
        for (var goal : catalog.goals()) {
            assertFalse(goal.subjects().isEmpty());
            assertTrue(goal.subjects().stream().allMatch(s -> s.baseHours() > 0), goal.certificationName());
        }
        var computer = catalog.goals().get(5);
        assertNull(computer.suggestedExamDate());                 // 상시시험: 날짜를 지어내지 않는다
        assertTrue(computer.scheduleNotice().contains("상시시험"));
        assertTrue(catalog.goals().get(3).majorEvidence().fallback());
        assertEquals(0, StudyHoursByMajor.counts(Qualification.ADSP).unclassified());
    }

    /** [JWT] 예전에는 세션에 LoginUser 를 넣었다. 이제는 JwtFilter 가 토큰에서 만들어 주는 JwtPrincipal 을 직접 만든다 */
    private JwtPrincipal loginUser(MajorType major) {
        return new JwtPrincipal(1L, "test", "테스트", major, "USER");
    }
}
