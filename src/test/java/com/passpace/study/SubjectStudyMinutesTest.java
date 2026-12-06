package com.passpace.study;

import com.passpace.study.StudyDtos.SubjectDayTotal;
import com.passpace.study.StudyDtos.SubjectStudyMinutes;
import org.junit.jupiter.api.Test;

import java.time.LocalDate;
import java.util.List;

import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.junit.jupiter.api.Assertions.assertFalse;
import static org.junit.jupiter.api.Assertions.assertNull;
import static org.junit.jupiter.api.Assertions.assertTrue;

/** [12-05 동건] 과목별 공부시간 묶음 (예전에는 앱이 기록을 전부 내려받아 같은 규칙으로 묶었다). */
class SubjectStudyMinutesTest {

    private static final LocalDate D5 = LocalDate.of(2026, 12, 5), D4 = LocalDate.of(2026, 12, 4);

    @Test
    void groupsBySubjectNumberAndSortsByMinutesThenName() {
        List<SubjectStudyMinutes> result = StudyServiceImpl.bySubject(List.of(
                new SubjectDayTotal(D5, true, 12L, "데이터베이스", "SQLD", 30),
                new SubjectDayTotal(D4, true, 12L, "데이터베이스", "SQLD", 45),
                new SubjectDayTotal(D5, true, 11L, "SQL 활용", "SQLD", 75),
                new SubjectDayTotal(D5, false, null, null, null, 20)));
        assertEquals(List.of("SQL 활용", "데이터베이스", "과목 미연결"), result.stream().map(SubjectStudyMinutes::name).toList());
        SubjectStudyMinutes database = result.get(1);
        assertEquals(75, database.durationMinutes());
        assertEquals("SQLD", database.certificationName());
        // 날짜별 조각은 날짜순, 공부한 날만
        assertEquals(List.of(D4, D5), database.dailyStudyMinutes().stream().map(StudyDtos.DailyStudyMinutes::studyDate).toList());
        assertEquals(45, database.dailyStudyMinutes().get(0).durationMinutes());
        assertTrue(database.linked());
        assertFalse(result.get(2).linked());
        assertNull(result.get(2).subjectId());
    }

    @Test
    void namelessLinkedRecordsBorrowTheNameOfTheSameSubjectAndStayApartFromUnlinkedOnes() {
        List<SubjectStudyMinutes> result = StudyServiceImpl.bySubject(List.of(
                new SubjectDayTotal(D5, true, 12L, null, "SQLD", 10),
                new SubjectDayTotal(D4, true, 12L, "데이터베이스", "SQLD", 10),
                new SubjectDayTotal(D5, true, null, null, null, 5),
                new SubjectDayTotal(D5, false, null, null, null, 7)));
        assertEquals(List.of("데이터베이스", "과목 미연결", "과목 이름 없음"),
                result.stream().map(SubjectStudyMinutes::name).toList());
        assertEquals(20, result.get(0).durationMinutes());
    }

    @Test
    void certificateIsLeftOutWhenOneSubjectMixesSeveral() {
        List<SubjectStudyMinutes> result = StudyServiceImpl.bySubject(List.of(
                new SubjectDayTotal(D5, true, null, "컴퓨터 일반", "컴퓨터활용능력 1급 필기", 10),
                new SubjectDayTotal(D4, true, null, "컴퓨터 일반", "컴퓨터활용능력 2급 필기", 10)));
        assertEquals(1, result.size());
        assertNull(result.get(0).certificationName());
        assertEquals(0, StudyServiceImpl.bySubject(List.of()).size());
    }

    @Test
    void 계획한_날_그날_할_일에_쓴_시간을_날짜별로_더한다() {
        // [12-06 병합] 통계 화면의 "계획 연결 시간": 그날 배정된 할 일에 연결한 기록만 센다
        List<SubjectStudyMinutes> result = StudyServiceImpl.bySubject(List.of(
                new SubjectDayTotal(D5, true, 12L, "데이터베이스", "SQLD", 30, 20),
                new SubjectDayTotal(D5, true, 12L, "데이터베이스", "SQLD 예전 이름", 15, 15),
                new SubjectDayTotal(D4, true, 12L, "데이터베이스", "SQLD", 45, 0)));
        var days = result.get(0).dailyStudyMinutes();
        assertEquals(D4, days.get(0).studyDate());
        assertEquals(0L, days.get(0).onPlanMinutes());
        assertEquals(45, days.get(1).durationMinutes());
        assertEquals(35L, days.get(1).onPlanMinutes());
    }

    @Test
    void 전체_날짜별_합계에는_계획_연결_시간이_없다() throws Exception {
        String json = new com.fasterxml.jackson.databind.ObjectMapper().findAndRegisterModules()
                .writeValueAsString(new StudyDtos.DailyStudyMinutes(D5, 30));
        assertFalse(json.contains("onPlanMinutes"), json);
    }
}
