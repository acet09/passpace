package com.passpace.chat;

import com.passpace.service.ProvisionalExamSchedule;
import org.junit.jupiter.api.Test;
import java.time.LocalDate;
import static org.junit.jupiter.api.Assertions.*;

class ProvisionalExamScheduleTest {
    @Test void nextYearProvisionalTargetsAreClearlyLabeled() {
        var today=LocalDate.of(2026,11,7);
        var ip=ProvisionalExamSchedule.forGoal("정보처리기사 필기 (2027~)",today);
        var sql=ProvisionalExamSchedule.forGoal("SQLD",today);
        assertEquals(LocalDate.of(2027,3,3),ip.targetDate());
        assertEquals(LocalDate.of(2027,3,7),sql.targetDate());
        assertTrue(ip.notice().contains("공식 시험일 아님"));
        assertTrue(sql.notice().contains("2026"));
    }
    @Test void adspUsesFirstRoundOf2026AndAnytimeExamGetsNoInventedDate() {
        var today=LocalDate.of(2026,11,15);
        var adsp=ProvisionalExamSchedule.forGoal("ADsP",today);
        assertEquals(LocalDate.of(2027,2,7),adsp.targetDate());
        assertTrue(adsp.notice().contains("공식 시험일 아님"));
        // 컴활은 상시시험: 날짜를 지어내지 않고 안내만 한다
        assertNull(ProvisionalExamSchedule.forGoal("컴퓨터활용능력 1급 필기",today));
        var anytime=ProvisionalExamSchedule.anytimeExam("컴퓨터활용능력 1급 실기");
        assertNull(anytime.targetDate());
        assertTrue(anytime.notice().contains("상시시험"));
        assertNull(ProvisionalExamSchedule.anytimeExam("ADsP"));
    }
    @Test void expiredYearOrUnknownCertificateNeverInventsFutureDate() {
        assertNull(ProvisionalExamSchedule.forGoal("SQLD",LocalDate.of(2028,1,1)));
        assertNull(ProvisionalExamSchedule.forGoal("기타",LocalDate.of(2026,11,7)));
    }
    /** [12-05] 새 11종은 팀 수집 자료의 2027년 첫 회차 예상 일정을 쓰고, 비슷한 이름의 예전 자격증과 섞이지 않는다. */
    @Test void added1205CertificatesUseProjected2027RoundsAndKeepOldOnesApart() {
        var today=LocalDate.of(2026,12,5);
        assertEquals(LocalDate.of(2027,3,5),ProvisionalExamSchedule.forGoal("정보보안기사 필기",today).targetDate());
        assertEquals(LocalDate.of(2027,4,25),ProvisionalExamSchedule.forGoal("정보보안기사 실기",today).targetDate());
        assertEquals(LocalDate.of(2027,3,2),ProvisionalExamSchedule.forGoal("정보처리산업기사 필기",today).targetDate());
        assertEquals(LocalDate.of(2027,3,3),ProvisionalExamSchedule.forGoal("정보처리기사 필기 (2027~)",today).targetDate());
        assertEquals(LocalDate.of(2027,3,6),ProvisionalExamSchedule.forGoal("SQLP",today).targetDate());
        assertEquals(LocalDate.of(2027,3,7),ProvisionalExamSchedule.forGoal("SQLD",today).targetDate());
        assertEquals(LocalDate.of(2027,2,6),ProvisionalExamSchedule.forGoal("ADP 필기",today).targetDate());
        assertEquals(LocalDate.of(2027,5,1),ProvisionalExamSchedule.forGoal("ADP 실기",today).targetDate());
        assertEquals(LocalDate.of(2027,2,7),ProvisionalExamSchedule.forGoal("ADsP",today).targetDate());
        assertEquals(LocalDate.of(2027,3,20),ProvisionalExamSchedule.forGoal("DAsP",today).targetDate());
        assertEquals(LocalDate.of(2027,3,13),ProvisionalExamSchedule.forGoal("리눅스마스터 2급",today).targetDate());
        assertTrue(ProvisionalExamSchedule.forGoal("네트워크관리사 2급 실기",today).notice().contains("공식 시험일 아님"));
        // 지난 날짜는 제안하지 않는다
        assertNull(ProvisionalExamSchedule.forGoal("웹디자인개발기능사 필기",LocalDate.of(2027,1,23)));
        // AWS SAA 는 회차가 없다: 날짜를 지어내지 않고 안내만 한다
        assertNull(ProvisionalExamSchedule.forGoal("AWS SAA",today));
        assertNull(ProvisionalExamSchedule.anytimeExam("AWS SAA").targetDate());
    }
}
