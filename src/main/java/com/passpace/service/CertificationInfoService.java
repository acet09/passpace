package com.passpace.service;

import com.passpace.constant.ExamType;
import com.passpace.dto.cert.CertificationViews.CertDetail;
import com.passpace.dto.cert.CertificationViews.CertSummary;
import com.passpace.dto.cert.CertificationViews.ExamInfo;
import com.passpace.dto.cert.CertificationViews.NextEvent;
import com.passpace.dto.cert.CertificationViews.Notes;
import com.passpace.dto.cert.CertificationViews.PassRate;
import com.passpace.dto.cert.CertificationViews.Round;
import com.passpace.repository.CertificationInfoQuery;
import com.passpace.repository.CertificationInfoQuery.CertRow;
import com.passpace.repository.CertificationInfoQuery.ExamInfoRow;
import org.springframework.beans.factory.annotation.Autowired;
import org.springframework.stereotype.Service;

import java.time.Clock;
import java.time.LocalDate;
import java.time.LocalDateTime;
import java.time.temporal.ChronoUnit;
import java.util.ArrayList;
import java.util.Comparator;
import java.util.LinkedHashSet;
import java.util.List;
import java.util.Locale;
import java.util.Map;
import java.util.Optional;
import java.util.Set;

/**
 * [11-26] 지원 자격증 정보 메뉴 (앱 홈 "지원 자격증" 섹션 → 목록 → 상세).
 * DB 값을 모아 응답을 만들기만 한다. 값이 없으면 null 그대로 (지어내지 않음).
 */
@Service
public class CertificationInfoService {

    /** 최근 합격률은 3개 회차까지 */
    static final int PASS_RATE_LIMIT = 3;
    /** [12-07] DB 에서 읽는 줄 수 (구분마다 PASS_RATE_LIMIT 줄을 고르기에 넉넉한 수) */
    static final int PASS_RATE_FETCH = 60;

    private final CertificationInfoQuery query;
    private final Clock clock;

    /** 생성자가 둘(테스트용 Clock)이라 Spring 이 쓸 생성자를 지정한다 */
    @Autowired
    public CertificationInfoService(CertificationInfoQuery query) {
        this(query, Clock.systemDefaultZone());
    }

    CertificationInfoService(CertificationInfoQuery query, Clock clock) {
        this.query = query;
        this.clock = clock;
    }

    /** 목록. category 는 분야(IT/데이터/사무·회계/안전), q 는 이름 검색 (둘 다 비우면 전체). 다음 일정이 가까운 순, 일정 없는 자격증은 뒤로 */
    public List<CertSummary> list(String category, String q) {
        LocalDate today = LocalDate.now(clock);
        Map<Long, List<Round>> rounds = query.findRoundsAll(today.getYear() - 1, today);
        Map<Long, List<String>> types = query.findExamTypes();
        String keyword = q == null ? "" : norm(q);
        return query.findActive().stream()
                .filter(r -> category == null || category.isBlank() || category.equals(r.category()))
                .filter(r -> keyword.isEmpty() || norm(r.name()).contains(keyword))
                .map(r -> summary(r, types.getOrDefault(r.certificationId(), List.of()),
                        rounds.getOrDefault(r.certificationId(), List.of()), today))
                .sorted(Comparator.comparing((CertSummary s) -> s.nextEvent() == null ? Long.MAX_VALUE : s.nextEvent().dDay())
                        .thenComparing(CertSummary::certificationId))
                .toList();
    }

    /** 상세. 없는 자격증이면 empty */
    public Optional<CertDetail> detail(long certificationId) {
        LocalDate today = LocalDate.now(clock);
        Optional<CertRow> found = query.findActive(certificationId);
        if (found.isEmpty()) return Optional.empty();
        CertRow r = found.get();

        List<Round> rounds = query.findRounds(certificationId, today.getYear(), today);
        Map<String, List<String>> subjects = query.findSubjects(certificationId);
        List<ExamInfoRow> infoRows = query.findExamInfos(certificationId);

        // 시험 구분: 시험 정보 행 + 과목 + 회차에 나오는 구분을 모두 (필기 → 실기 순)
        Set<String> typeSet = new LinkedHashSet<>();
        infoRows.forEach(e -> typeSet.add(e.examType().toUpperCase(Locale.ROOT)));
        typeSet.addAll(subjects.keySet());
        rounds.forEach(x -> { if (x.examType() != null) typeSet.add(x.examType()); });
        List<String> typeList = sortTypes(typeSet);

        List<ExamInfo> exams = new ArrayList<>();
        for (String type : typeList) {
            ExamInfoRow e = infoRows.stream().filter(x -> x.examType().equalsIgnoreCase(type)).findFirst().orElse(null);
            String criteria = e != null && e.passCriteria() != null ? e.passCriteria() : r.passCriteria();
            exams.add(new ExamInfo(type, label(type), e == null ? null : e.fee(), e == null ? null : e.questionCount(),
                    e == null ? null : e.durationMinutes(), e == null ? null : e.method(), criteria,
                    e == null ? null : e.scopeYear(), subjects.getOrDefault(type, List.of())));
        }

        Round nextExam = rounds.stream().filter(x -> !x.past()).findFirst().orElse(null);
        Notes notes = new Notes(r.writtenExemption(), r.requiredItems(), r.validity(), r.refundNote(), r.refundUrl(),
                r.resultNotice(), r.relatedCerts());
        return Optional.of(new CertDetail(summary(r, typeList, rounds, today), r.eligibility(), r.eligibilityCheckUrl(),
                r.officialUrl(), r.applyUrl(), r.infoVerifiedAt(), notes, exams, nextExam, rounds,
                passRates(certificationId, typeList.size())));
    }

    /** 상세 화면에 내려줄 최근 합격률 */
    private List<PassRate> passRates(long certificationId, int examTypeCount) {
        List<PassRate> own = query.findPassRates(certificationId, PASS_RATE_FETCH);
        if (!own.isEmpty()) return overallIfSingle(recentPerType(oneGranularity(own)), examTypeCount);
        // [12-07] 차수별 항목(리눅스마스터 2급 1차·2차)은 합격률이 원래 자격증 행에만 있다 → 그 값을 "최종 취득"으로 보여 준다
        //  (차수별 공식 통계는 없다. 1차·2차 합격률로 읽히지 않게 이름을 바꾼다)
        return query.findParentCertification(certificationId)
                .map(parent -> recentPerType(oneGranularity(query.findPassRates(parent, PASS_RATE_FETCH))).stream()
                        .map(r -> new PassRate(r.examYear(), r.roundNo(), OVERALL_LABEL,
                                r.applicantCount(), r.passCount(), r.passRate()))
                        .limit(PASS_RATE_LIMIT).toList())
                .orElse(List.of());
    }

    /**
     * [12-07] 한 시험 구분 안에서 회차별 값과 연도 합계가 같이 있으면 한 가지만 남긴다 (줄 수가 많은 쪽, 같으면 연도 합계).
     * 예: 빅데이터분석기사 실기에 "2025 11회 54.76%"와 "2025 62.4%(연도 합계)"가 나란히 나오면 무엇이 맞는지 헷갈린다.
     */
    static List<PassRate> oneGranularity(List<PassRate> rows) {
        Map<String, long[]> counts = new java.util.HashMap<>();   // 구분 → {연도 합계 줄 수, 회차 줄 수}
        for (PassRate r : rows) {
            long[] c = counts.computeIfAbsent(r.examTypeLabel() == null ? "" : r.examTypeLabel(), k -> new long[2]);
            c[r.roundNo() == null ? 0 : 1]++;
        }
        return rows.stream().filter(r -> {
            long[] c = counts.get(r.examTypeLabel() == null ? "" : r.examTypeLabel());
            if (c[0] == 0 || c[1] == 0) return true;
            boolean keepYearly = c[0] >= c[1];
            return keepYearly == (r.roundNo() == null);
        }).toList();
    }

    /** 필기·실기를 나누지 않은 연도별 최종 취득률의 표시 이름 */
    static final String OVERALL_LABEL = "최종 취득";

    /**
     * [12-07] 시험 구분이 둘 이상(필기·실기, 1차·2차)인 자격증인데 합격률이 한 구분으로만, 회차 없는 연도별 줄로만 있으면
     * 그 값은 구분별 합격률이 아니라 응시자 대비 최종 취득률이다 (민간자격정보서비스 출처: 리눅스마스터 1급·네트워크관리사 2급·ADP).
     * "필기"로 보여 주면 필기 합격률로 읽히므로 이름을 "최종 취득"으로 바꿔 준다. 저장 값은 그대로.
     */
    static List<PassRate> overallIfSingle(List<PassRate> rows, int examTypeCount) {
        if (examTypeCount < 2 || rows.isEmpty()) return rows;
        boolean yearlyOnly = rows.stream().allMatch(r -> r.roundNo() == null);
        long labels = rows.stream().map(PassRate::examTypeLabel).distinct().count();
        if (!yearlyOnly || labels != 1) return rows;
        return rows.stream().map(r -> new PassRate(r.examYear(), r.roundNo(), OVERALL_LABEL,
                r.applicantCount(), r.passCount(), r.passRate())).toList();
    }
    /**
     * [12-07] 합격률은 시험 구분(필기·실기)마다 최근 PASS_RATE_LIMIT 줄씩 돌려준다.
     * 예전에는 구분 없이 최근 3줄만 주어서 "2025 실기 · 2025 필기 · 2024 실기"처럼 한쪽이 잘려 섞였다.
     * 순서는 그대로(최근 연도 먼저). 앱은 고른 탭(필기/실기)의 줄만 보여 준다.
     */
    static List<PassRate> recentPerType(List<PassRate> rows) {
        Map<String, Integer> seen = new java.util.HashMap<>();
        List<PassRate> out = new ArrayList<>();
        for (PassRate r : rows) {
            String key = r.examTypeLabel() == null ? "" : r.examTypeLabel();
            if (seen.merge(key, 1, Integer::sum) <= PASS_RATE_LIMIT) out.add(r);
        }
        return out;
    }
    // ---------------------------------------------------------------------

    private static CertSummary summary(CertRow r, List<String> examTypes, List<Round> rounds, LocalDate today) {
        NextEvent next = r.alwaysOpen() ? null : nextEvent(rounds, today);
        return new CertSummary(r.certificationId(), r.name(), r.certType(), r.grade(), r.category(), r.issuingOrg(),
                r.summary(), examTypes, r.alwaysOpen(), next);
    }

    /** 오늘 이후 가장 가까운 일정 1개: 접수 중이면 마감일, 아니면 접수 시작·추가 접수·시험·발표 중 가장 빠른 날 */
    static NextEvent nextEvent(List<Round> rounds, LocalDate today) {
        NextEvent best = null;
        for (Round x : rounds) {
            List<NextEvent> c = new ArrayList<>();
            LocalDate regStart = day(x.regStartAt());
            LocalDate regEnd = day(x.regEndAt());
            if (regStart != null && regEnd != null && !today.isBefore(regStart) && !today.isAfter(regEnd)) {
                c.add(event("REG_OPEN", "원서 접수 마감", regEnd, today, x));
            } else if (regStart != null && regStart.isAfter(today)) {
                c.add(event("REG_START", "원서 접수 시작", regStart, today, x));
            }
            LocalDate addStart = day(x.addRegStartAt());
            if (addStart != null && addStart.isAfter(today)) c.add(event("ADD_REG", "추가 접수 시작", addStart, today, x));
            if (x.examStartDate() != null && !x.examStartDate().isBefore(today)) c.add(event("EXAM", "시험", x.examStartDate(), today, x));
            if (x.resultDate() != null && !x.resultDate().isBefore(today)) c.add(event("RESULT", "합격 발표", x.resultDate(), today, x));
            for (NextEvent e : c) {
                if (best == null || e.date().isBefore(best.date())) best = e;
            }
        }
        return best;
    }

    private static NextEvent event(String kind, String label, LocalDate date, LocalDate today, Round x) {
        String examLabel = x.examTypeLabel() == null ? "" : x.examTypeLabel() + " ";
        return new NextEvent(kind, examLabel + label, date, ChronoUnit.DAYS.between(today, date), x.examType(),
                x.examYear(), x.roundNo(), x.projected());
    }

    private static LocalDate day(LocalDateTime t) {
        return t == null ? null : t.toLocalDate();
    }

    private static List<String> sortTypes(Set<String> types) {
        return types.stream().filter(t -> ExamType.fromCode(t) != null)
                .sorted(Comparator.comparingInt(t -> ExamType.fromCode(t).ordinal())).toList();
    }

    private static String label(String examType) {
        ExamType t = ExamType.fromCode(examType);
        return t == null ? null : t.getLabel();
    }

    private static String norm(String s) {
        return s == null ? "" : s.replaceAll("\\s+", "").toLowerCase(Locale.ROOT);
    }
}
