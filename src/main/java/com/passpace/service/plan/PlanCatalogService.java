package com.passpace.service.plan;

import com.passpace.constant.ExamType;
import com.passpace.constant.MajorType;
import com.passpace.controller.MultiGoalPlannerController;
import com.passpace.controller.MultiGoalPlannerController.CatalogResponse;
import com.passpace.controller.MultiGoalPlannerController.GoalCatalog;
import com.passpace.controller.MultiGoalPlannerController.SubjectCatalog;
import com.passpace.domain.StudyReference;
import com.passpace.domain.StudyReference.SubjectHours;
import com.passpace.dto.ResponseDto;
import com.passpace.jwt.JwtPrincipal;
import com.passpace.repository.StudyReferenceQuery;
import com.passpace.service.MultiGoalPlanCalculator.GoalInput;
import com.passpace.service.MultiGoalPlanCalculator.PlanRequest;
import com.passpace.service.MultiGoalPlanCalculator.SubjectInput;
import com.passpace.service.StudyHoursByMajor;
import com.passpace.service.StudyHoursEvidence;
import org.slf4j.Logger;
import org.slf4j.LoggerFactory;
import org.springframework.dao.DataAccessException;
import org.springframework.stereotype.Service;

import java.util.ArrayList;
import java.util.HashMap;
import java.util.List;
import java.util.Locale;
import java.util.Map;
import java.util.regex.Matcher;
import java.util.regex.Pattern;

/**
 * [동건] 계획을 짤 수 있는 자격증 목록(카탈로그)과 과목별 기준시간.
 *
 *   크롤링 → PASS_REVIEWS → (StudyReferenceAggregator) → STUDY_REFERENCE_STATS 의 VERIFIED 행
 *          → StudyReferenceQuery → 여기 → MultiGoalPlanCalculator
 *
 *  - 과목별 기준시간 = 합격 후기 총 학습시간 평균 × 과목 비율. 후기 표본이 모자란 자격증은 기존 잠정값 그대로.
 *  - 앱이 보낸 계획 요청은 {@link #withServerHours} 로 검증하고 기준시간을 서버 값으로 바꾼 뒤 계산한다.
 *
 * [12-06] ReviewBasedPlannerController 안에 있던 코드를 그대로 옮겼다 (컨트롤러는 요청만 받는다).
 */
@Service
public class PlanCatalogService {

    /** 후기 실측 평균이 적용된 자격증의 evidence.status */
    public static final String REVIEW_STATUS = "REVIEW_VERIFIED";

    private static final Logger log = LoggerFactory.getLogger(PlanCatalogService.class);
    private static final Pattern DB_KEY = Pattern.compile("db-(\\d+)-(WRITTEN|PRACTICAL)");

    // 과목 목록·시험 목표일·로그인 전공 확인은 기존 플래너의 카탈로그를 그대로 쓴다.
    private final MultiGoalPlannerController legacy;
    private final StudyReferenceQuery referenceQuery;

    public PlanCatalogService(MultiGoalPlannerController legacy, StudyReferenceQuery referenceQuery) {
        this.legacy = legacy;
        this.referenceQuery = referenceQuery;
    }

    /** 로그인한 사용자의 카탈로그: 기존 카탈로그에 후기 실측값을 덮어쓴다. */
    public CatalogResponse catalog(JwtPrincipal loginUser) {
        CatalogResponse base = (CatalogResponse) ((ResponseDto<?>) legacy.catalog(loginUser).getBody()).getData();
        MajorType major = loginUser.getMajorType();
        List<GoalCatalog> goals = new ArrayList<>();
        int applied = 0;
        for (GoalCatalog goal : base.goals()) {
            GoalCatalog replaced = applyReference(goal, findReference(goal, major), major);
            if (replaced != goal) applied++;
            goals.add(replaced);
        }
        List<String> notices = new ArrayList<>();
        notices.add(applied == 0
                ? "크롤링한 합격 후기가 아직 최소 표본에 못 미쳐 모든 자격증에 잠정 기준시간을 사용합니다."
                : "과목별 기준시간: " + applied + "개 시험은 크롤링한 합격 후기의 실측 평균으로 계산했습니다. "
                + "나머지는 후기 표본이 부족해 잠정 기준시간을 사용합니다.");
        notices.addAll(base.notices());
        return new CatalogResponse(List.copyOf(goals), List.copyOf(notices), base.loginMajor(),
                base.loginMajorLabel(), base.profileDailyMinutes(), base.dailyTimeSource());
    }

    /** DB 에 등록된 자격증(key = db-{자격증ID}-{시험구분})만 후기 통계를 찾는다. 조회 실패는 "후기 없음"으로 본다. */
    private StudyReference findReference(GoalCatalog goal, MajorType major) {
        Matcher m = DB_KEY.matcher(goal.key() == null ? "" : goal.key());
        if (!m.matches()) return null;
        try {
            return referenceQuery.find(Long.parseLong(m.group(1)), ExamType.valueOf(m.group(2)), major).orElse(null);
        } catch (DataAccessException e) {
            log.warn("참고 학습시간 조회 실패 → 기존 잠정값 사용 ({}): {}", goal.key(), e.getMessage());
            return null;
        }
    }

    /**
     * 후기 실측 평균(VERIFIED)이 있으면 과목별 기준시간과 근거 설명을 그 값으로 바꾼 사본을 만든다.
     * 과목별 시간은 ref.subjects() 의 시간(수집 데이터 기반 비율)을 그대로 쓴다.
     * 실측이 없거나 과목 목록·과목 시간이 서로 맞지 않으면 받은 goal(고정 비율 값)을 그대로 돌려준다 (Spring·DB 없이 테스트 가능).
     */
    public static GoalCatalog applyReference(GoalCatalog goal, StudyReference ref, MajorType userMajor) {
        if (ref == null || !ref.verified() || ref.totalHours() <= 0 || ref.subjects() == null) return goal;
        Map<String, SubjectHours> measured = new HashMap<>();
        for (SubjectHours s : ref.subjects()) measured.put(normalize(s.subjectName()), s);
        if (measured.size() != goal.subjects().size()) return goal;
        for (SubjectCatalog s : goal.subjects()) {
            SubjectHours h = measured.get(normalize(s.name()));
            if (h == null || !(h.hours() > 0)) return goal;
        }

        // [11-22] 과목별 시간 = ref.subjects() 의 시간을 그대로 쓴다 (용성 집계: 수집 데이터 총 학습시간 × 과목 비율).
        // 고정 비율(StudyHoursEvidence = 기존 카탈로그 값)은 위 검사에서 걸러진 경우에만 쓰인다:
        // 후기 실측이 없거나, 과목 수·과목 이름이 맞지 않거나, 과목 시간이 비어 있으면 받은 goal 을 그대로 돌려준다.
        // [12-02] 예외: 카탈로그가 공식 문항 수·배점 비율로 나눈 시험(전산회계 이론 30 : 실무 70 등)은
        // 후기 실측 총 시간 × 그 공식 비율로 나눈다. DB 에 과목 비율 행이 없으면 집계가 과목 수대로 똑같이 나누기 때문이다.
        // (과목당 문항 수가 같은 시험과 ADsP 는 두 방식의 결과가 같다.)
        double catalogTotal = goal.subjects().stream()
                .mapToDouble(s -> s.baseHours() == null ? 0 : s.baseHours()).sum();
        boolean officialRatio = goal.evidence() != null && StudyHoursEvidence.usesOfficialWeights(goal.evidence())
                && catalogTotal > 0 && goal.subjects().stream().allMatch(s -> s.baseHours() != null && s.baseHours() > 0);
        Map<String, Double> split = new HashMap<>();
        for (SubjectCatalog s : goal.subjects()) {
            split.put(normalize(s.name()), officialRatio
                    ? Math.round(ref.totalHours() * s.baseHours() / catalogTotal * 100) / 100.0
                    : measured.get(normalize(s.name())).hours());
        }

        int samples = ref.sampleCount();
        boolean sameGroup = ref.appliedMajor() != null && ref.appliedMajor() == userMajor;
        // 수집된 정보처리기사 필기 후기는 2026년 이전(5과목) 시험이다. 2027년 4과목의 직접 기록은 아니다.
        boolean olderSyllabus = goal.certificationName().startsWith("정보처리기사 필기");
        int sameSyllabus = olderSyllabus ? 0 : samples;
        String total = hoursText(ref.totalHours());
        String group = sameGroup ? userMajor.getLabel() + " 합격 후기" : "전공 구분 없는 전체 합격 후기";

        List<SubjectCatalog> subjects = new ArrayList<>();
        List<StudyHoursEvidence.SubjectEstimate> estimates = new ArrayList<>();
        for (SubjectCatalog s : goal.subjects()) {
            SubjectHours h = measured.get(normalize(s.name()));
            double hours = split.get(normalize(s.name()));
            String type = "크롤링 합격 후기 " + samples + "건 실측 평균 × 과목 비율";
            String derivation = group + " " + samples + "건의 총 학습시간 평균 " + total + "시간 × 이 과목 비율 "
                    + Math.round(hours / ref.totalHours() * 100) + "% = " + hoursText(hours) + "시간. "
                    + (goal.subjects().size() == 1 ? "과목이 하나라 총 평균을 그대로 사용."
                    : "과목 비율은 수집 데이터 집계 기준"
                    + (h.basis() == null || h.basis().isBlank() ? "." : " (" + h.basis() + ")."));
            subjects.add(new SubjectCatalog(h.subjectId(), s.name(), hours, true, type, 0, samples,
                    sameSyllabus, derivation, sameGroup ? samples : 0, sameGroup ? sameSyllabus : 0));
            estimates.add(new StudyHoursEvidence.SubjectEstimate(s.name(), hours, 0, samples,
                    sameSyllabus, type, derivation));
        }

        String range = ref.minHours() == null || ref.maxHours() == null ? ""
                : " 후기별 총 학습시간 범위는 " + hoursText(ref.minHours()) + "~" + hoursText(ref.maxHours()) + "시간으로 개인차가 큽니다.";
        String syllabusNote = olderSyllabus
                ? " 수집된 후기는 2026년 이전 5과목 시험 기준이며 2027년 4과목에 그대로 적용했습니다." : "";
        String method = (ref.sourceNote() == null ? "합격 후기 " + samples + "건 실측 평균" : ref.sourceNote())
                + (goal.subjects().size() == 1 ? "" : " → 과목별 시간 = 총 평균 × 과목 비율(잠정)");
        String warning = "총 학습시간은 크롤링한 합격 후기 " + samples + "건의 평균입니다."
                + (goal.subjects().size() == 1 ? "" : " 과목별 배분 비율은 아직 잠정값입니다.") + range + syllabusNote;
        StudyHoursEvidence.CertificateEstimate estimate = new StudyHoursEvidence.CertificateEstimate(
                goal.evidence() == null ? goal.certificationName() : goal.evidence().version(),
                method, warning, ref.totalHours(), samples, sameSyllabus, REVIEW_STATUS,
                List.of(), List.copyOf(estimates));

        String groupWarning = sameGroup
                ? userMajor.getLabel() + " 합격 후기 " + samples + "건의 실측 평균을 사용합니다." + syllabusNote
                : (userMajor == null ? "" : userMajor.getLabel() + " 합격 후기는 최소 표본에 못 미쳐 ")
                + "전공 구분 없는 전체 합격 후기 " + samples + "건의 평균을 사용합니다." + syllabusNote;
        StudyHoursByMajor.GroupBaseline baseline = new StudyHoursByMajor.GroupBaseline(
                userMajor, userMajor == null ? null : userMajor.getLabel(),
                ref.appliedMajor() == null ? "ALL" : ref.appliedMajor().name(),
                sameGroup ? samples : 0, sameGroup ? sameSyllabus : 0, sameGroup, !sameGroup,
                sameGroup ? "REVIEW_VERIFIED_SAME_GROUP" : "REVIEW_VERIFIED_ALL_MAJORS", groupWarning,
                goal.majorEvidence() == null ? null : goal.majorEvidence().groupCounts(), estimate);

        return new GoalCatalog(goal.key(), goal.certificationName(), goal.examType(), goal.temporaryCatalog(),
                List.copyOf(subjects), estimate, baseline, goal.suggestedExamDate(), goal.scheduleNotice(),
                goal.scheduleBasisUrl());
    }

    /**
     * 앱이 보낸 계획 요청을 검증하고, 과목별 기준시간을 서버 값(카탈로그)으로 바꾼다.
     * 앱이 보낸 기준시간은 믿지 않는다. 목록에 없는 자격증·과목 누락·중복은 거절한다.
     * 자격증 수는 제한하지 않는다 (시간이 모자라면 계산기가 알린다).
     */
    public static PlanRequest withServerHours(PlanRequest request, List<GoalCatalog> catalog) {
        if (request == null || request.goals() == null)
            throw new IllegalArgumentException("계획할 자격증이 없습니다.");
        Map<String, GoalCatalog> byKey = new HashMap<>();
        for (GoalCatalog g : catalog) byKey.put(g.key(), g);
        List<GoalInput> acceptedGoals = new ArrayList<>();
        for (GoalInput goal : request.goals()) {
            if (goal == null || goal.certificationName() == null || goal.subjects() == null)
                throw new IllegalArgumentException("자격증 및 과목 입력이 올바르지 않습니다.");
            GoalCatalog known = byKey.get(goal.key());
            if (known == null || !known.certificationName().equals(goal.certificationName()))
                throw new IllegalArgumentException("현재 지원하지 않는 자격증·시험 구분입니다: " + goal.certificationName());
            Map<String, SubjectInput> given = new HashMap<>();
            for (SubjectInput s : goal.subjects()) {
                if (s == null || s.name() == null || given.putIfAbsent(normalize(s.name()), s) != null)
                    throw new IllegalArgumentException("과목이 없거나 중복되었습니다.");
            }
            if (given.size() != known.subjects().size())
                throw new IllegalArgumentException(goal.certificationName() + ": 과목 수가 출제기준과 다릅니다.");
            List<SubjectInput> accepted = new ArrayList<>();
            for (SubjectCatalog s : known.subjects()) {
                SubjectInput selected = given.get(normalize(s.name()));
                if (selected == null)
                    throw new IllegalArgumentException("공식 과목 누락: " + s.name());
                // [12-05] 기준시간은 서버 값만 쓴다 (앱은 보내지 않는다). 아직 없는 과목은 여기서 알린다.
                if (s.baseHours() == null || s.baseHours() <= 0)
                    throw new IllegalArgumentException(s.name() + " 과목의 기준시간이 아직 준비되지 않았어요.");
                accepted.add(new SubjectInput(s.name(), s.baseHours(), selected.familiarity(),
                        selected.progressPercent(), selected.actualMinutes()));
            }
            // 날짜는 사용자가 자유롭게 정한다 (시험일이 아니어도 됨). 범위 검사는 계산기가 한다: 끝 날짜는 내일~540일 이내, 시작일은 끝 날짜 이전
            acceptedGoals.add(new GoalInput(goal.key(), goal.certificationName(), goal.examDate(),
                    List.copyOf(accepted), goal.startDate(), goal.dailyMinutes()));
        }
        return new PlanRequest(request.dailyMinutes(), List.copyOf(acceptedGoals), request.studyWeekdays(),
                request.weekdayMinutes(), request.stretch());
    }

    /** 후기 실측 평균이 적용된 자격증인가 */
    public static boolean isReviewBased(GoalCatalog goal) {
        return goal.evidence() != null && REVIEW_STATUS.equals(goal.evidence().status());
    }

    /** 어느 집단의 후기 평균인가: 내 전공 집단이면 그 이름, 표본 부족으로 전체를 썼으면 "전공 구분 없는 전체" */
    static String groupLabel(GoalCatalog goal) {
        var group = goal.majorEvidence();
        return group == null || group.fallback() || group.userMajorLabel() == null
                ? "전공 구분 없는 전체" : group.userMajorLabel();
    }

    static String hoursText(double hours) {
        return String.format(Locale.ROOT, "%.1f", hours);
    }

    private static String normalize(String name) {
        return name == null ? "" : name.replaceAll("\\s+", "").trim();
    }
}
