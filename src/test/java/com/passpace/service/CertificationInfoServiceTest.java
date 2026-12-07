package com.passpace.service;

import com.passpace.dto.cert.CertificationViews.CertDetail;
import com.passpace.dto.cert.CertificationViews.CertSummary;
import com.passpace.dto.cert.CertificationViews.NextEvent;
import com.passpace.dto.cert.CertificationViews.PassRate;
import com.passpace.dto.cert.CertificationViews.Round;
import com.passpace.repository.CertificationInfoQuery;
import org.junit.jupiter.api.Test;

import java.time.Clock;
import java.time.LocalDate;
import java.time.LocalDateTime;
import java.time.ZoneId;
import java.util.List;
import java.util.Map;
import java.util.Optional;

import static org.junit.jupiter.api.Assertions.*;

/** [11-26] 지원 자격증 정보 메뉴: 다음 일정·정렬·빈 값 처리 (DB·Spring 없이 확인) */
class CertificationInfoServiceTest {

    private static final LocalDate TODAY = LocalDate.of(2026, 11, 26);
    private static final Clock CLOCK = Clock.fixed(TODAY.atStartOfDay(ZoneId.of("Asia/Seoul")).toInstant(), ZoneId.of("Asia/Seoul"));

    private static CertificationInfoQuery.CertRow cert(long id, String name, String category, boolean alwaysOpen) {
        return new CertificationInfoQuery.CertRow(id, name, "국가기술자격", "기관", "평균 60점 이상", null, category,
                null, null, null, alwaysOpen, null, null, null, null, null, null, null, null, null, null);
    }

    private static Round round(String type, String regStart, String regEnd, String exam, String result) {
        return new Round(2026, 1, type, "WRITTEN".equals(type) ? "필기" : "실기",
                regStart == null ? null : LocalDate.parse(regStart).atTime(9, 0),
                regEnd == null ? null : LocalDate.parse(regEnd).atTime(18, 0), null, null,
                exam == null ? null : LocalDate.parse(exam), exam == null ? null : LocalDate.parse(exam),
                result == null ? null : LocalDate.parse(result), false, false);
    }

    /** 메모리 가짜 조회 */
    private static CertificationInfoQuery fake(List<CertificationInfoQuery.CertRow> certs, Map<Long, List<Round>> rounds) {
        return new CertificationInfoQuery() {
            public List<CertRow> findActive() { return certs; }
            public Optional<CertRow> findActive(long id) { return certs.stream().filter(c -> c.certificationId() == id).findFirst(); }
            public List<ExamInfoRow> findExamInfos(long id) {
                return id == 1 ? List.of(new ExamInfoRow("WRITTEN", null, null, null, null, null, null)) : List.of();
            }
            public Map<String, List<String>> findSubjects(long id) {
                return id == 1 ? Map.of("WRITTEN", List.of("과목1", "과목2"), "PRACTICAL", List.of("실무")) : Map.of();
            }
            public Map<Long, List<String>> findExamTypes() { return Map.of(1L, List.of("WRITTEN", "PRACTICAL")); }
            public List<Round> findRounds(long id, int fromYear, LocalDate today) { return rounds.getOrDefault(id, List.of()); }
            public Map<Long, List<Round>> findRoundsAll(int fromYear, LocalDate today) { return rounds; }
            public List<PassRate> findPassRates(long id, int limit) { return List.of(); }
        };
    }

    @Test
    void 접수_중이면_마감일이_다음_일정() {
        NextEvent e = CertificationInfoService.nextEvent(
                List.of(round("WRITTEN", "2026-11-20", "2026-11-30", "2026-12-20", "2027-01-10")), TODAY);
        assertEquals("REG_OPEN", e.kind());
        assertEquals(LocalDate.of(2026, 11, 30), e.date());
        assertEquals(4, e.dDay());
        assertEquals("필기 원서 접수 마감", e.label());
    }

    @Test
    void 지난_일정은_건너뛰고_가장_가까운_날() {
        NextEvent e = CertificationInfoService.nextEvent(List.of(
                round("WRITTEN", "2026-10-01", "2026-10-05", "2026-11-01", "2026-12-05"),
                round("PRACTICAL", "2026-12-01", "2026-12-04", "2027-01-10", "2027-02-01")), TODAY);
        assertEquals("REG_START", e.kind());
        assertEquals(LocalDate.of(2026, 12, 1), e.date());
    }

    @Test
    void 일정이_없으면_null() {
        assertNull(CertificationInfoService.nextEvent(List.of(), TODAY));
    }

    @Test
    void 목록은_가까운_일정순_상시와_일정없음은_뒤로() {
        var svc = new CertificationInfoService(fake(
                List.of(cert(1, "정보처리기사", "IT", false), cert(2, "SQLD", "데이터", false), cert(3, "컴활 1급", "사무·회계", true)),
                Map.of(1L, List.of(round("WRITTEN", "2027-01-10", "2027-01-15", "2027-02-10", null)),
                        2L, List.of(round("WRITTEN", "2026-12-01", "2026-12-05", "2026-12-20", null)))), CLOCK);
        List<CertSummary> list = svc.list(null, null);
        assertEquals(List.of(2L, 1L, 3L), list.stream().map(CertSummary::certificationId).toList());
        assertNull(list.get(2).nextEvent(), "상시 시험은 다음 일정 없음");
        assertEquals(1, svc.list("IT", null).size());
        assertEquals(1, svc.list(null, "sq ld").size());
    }

    @Test
    void 상세는_빈_값을_null로_두고_합격기준은_자격증_문장으로_대신() {
        var svc = new CertificationInfoService(fake(List.of(cert(1, "정보처리기사", "IT", false)), Map.of()), CLOCK);
        CertDetail d = svc.detail(1).orElseThrow();
        assertEquals(2, d.exams().size());
        assertEquals("WRITTEN", d.exams().get(0).examType());
        assertNull(d.exams().get(0).fee(), "응시료를 지어내지 않는다");
        assertEquals("평균 60점 이상", d.exams().get(0).passCriteria());
        assertEquals(List.of("실무"), d.exams().get(1).subjects());
        assertNull(d.nextExam());
        assertTrue(svc.detail(99).isEmpty());
    }

    @Test
    void 합격률은_필기_실기마다_최근_3줄씩() {
        // DB 순서: 연도 내림차순, 같은 연도는 실기 → 필기 (예전에는 앞 3줄만 잘라 2024 필기가 빠졌다)
        List<PassRate> rows = new java.util.ArrayList<>();
        for (int y = 2025; y >= 2021; y--) {
            rows.add(new PassRate(y, null, "실기", 100, 10, 10.0));
            rows.add(new PassRate(y, null, "필기", 100, 30, 30.0));
        }
        List<PassRate> out = CertificationInfoService.recentPerType(rows);
        assertEquals(6, out.size());
        assertEquals(3, out.stream().filter(r -> "필기".equals(r.examTypeLabel())).count());
        assertEquals(3, out.stream().filter(r -> "실기".equals(r.examTypeLabel())).count());
        assertEquals(List.of(2025, 2025, 2024, 2024, 2023, 2023), out.stream().map(PassRate::examYear).toList());
        // 구분이 하나뿐인 자격증은 예전처럼 3줄
        assertEquals(3, CertificationInfoService.recentPerType(
                rows.stream().filter(r -> "필기".equals(r.examTypeLabel())).toList()).size());
    }

    @Test
    void 구분이_둘인데_연도별_한_구분뿐이면_최종_취득으로_표시() {
        List<PassRate> yearly = List.of(new PassRate(2025, null, "필기", 2314, 316, 13.66),
                new PassRate(2024, null, "필기", 2051, 184, 8.97));
        // 리눅스마스터 1급(필기·실기): 구분 없는 최종 취득률
        assertEquals(List.of("최종 취득", "최종 취득"),
                CertificationInfoService.overallIfSingle(yearly, 2).stream().map(PassRate::examTypeLabel).toList());
        // 필기만 있는 자격증(SQLD 등)은 그대로
        assertEquals("필기", CertificationInfoService.overallIfSingle(yearly, 1).get(0).examTypeLabel());
        // 필기·실기 값이 모두 있거나 회차별 값이면 그대로
        List<PassRate> both = List.of(new PassRate(2025, null, "실기", 100, 9, 8.8), new PassRate(2025, null, "필기", 100, 27, 26.9));
        assertEquals("실기", CertificationInfoService.overallIfSingle(both, 2).get(0).examTypeLabel());
        List<PassRate> rounds = List.of(new PassRate(2026, 3, "필기", 1000, 345, 34.5));
        assertEquals("필기", CertificationInfoService.overallIfSingle(rounds, 2).get(0).examTypeLabel());
    }

    @Test
    void 한_구분에_회차별과_연도_합계가_섞이면_한_가지만() {
        // 빅데이터분석기사 실기: 연도 합계 3줄 + 회차 2줄 → 연도 합계만
        List<PassRate> rows = List.of(new PassRate(2026, 12, "실기", 3783, 1749, 46.23),
                new PassRate(2025, 11, "실기", 4076, 2232, 54.76), new PassRate(2025, null, "실기", 9370, 5844, 62.4),
                new PassRate(2024, null, "실기", 8743, 4849, 55.5), new PassRate(2023, null, "실기", 7888, 4175, 52.9),
                new PassRate(2025, 3, "필기", 100, 60, 60.0), new PassRate(2025, 2, "필기", 100, 61, 61.0));
        List<PassRate> out = CertificationInfoService.oneGranularity(rows);
        assertEquals(3, out.stream().filter(r -> "실기".equals(r.examTypeLabel())).count());
        assertTrue(out.stream().filter(r -> "실기".equals(r.examTypeLabel())).allMatch(r -> r.roundNo() == null));
        // 회차별 값만 있는 구분은 그대로
        assertEquals(2, out.stream().filter(r -> "필기".equals(r.examTypeLabel())).count());
    }
}