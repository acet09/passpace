package com.passpace.service;

import com.fasterxml.jackson.databind.ObjectMapper;
import com.passpace.dto.cert.CertificationViews.CertDetail;
import com.passpace.dto.cert.CertificationViews.CertSummary;
import com.passpace.dto.cert.CertificationViews.ExamInfo;
import com.passpace.dto.cert.CertificationViews.NextEvent;
import com.passpace.dto.cert.CertificationViews.Notes;
import com.passpace.dto.cert.CertificationViews.PassRate;
import com.passpace.repository.StrategyEvidenceQuery.SubjectMentions;
import com.passpace.service.MultiGoalPlanCalculator.GoalInput;
import com.passpace.service.MultiGoalPlanCalculator.PlanRequest;
import com.passpace.service.MultiGoalPlanCalculator.PlanResponse;
import com.passpace.service.MultiGoalPlanCalculator.SubjectInput;
import org.junit.jupiter.api.Test;

import java.time.LocalDate;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;

import static org.assertj.core.api.Assertions.assertThat;

/** [동건 · 12-02] 기획안 미구현 목록 구현분(#1 학습전략, #2 재편성 설명, #5·#10 자격증 정보)의 계산·검증 (LLM·DB 없이). */
class PlanGapServiceTest {

    private static final LocalDate TODAY = LocalDate.of(2026, 12, 2);
    private final ObjectMapper mapper = new ObjectMapper();

    // ---------------- #10 · #5 자격증 정보 글 ----------------

    @Test
    void certFactsListDbValuesAndMarkWhichCertificatesCanBePlanned() {
        CertSummary sqld = new CertSummary(2, "SQLD", "국가공인 민간자격", null, "데이터", "한국데이터산업진흥원",
                "SQL 활용 능력을 검정하는 입문 자격", List.of("WRITTEN"), false,
                new NextEvent("REG_START", "필기 원서 접수 시작", LocalDate.of(2027, 2, 1), 61, "WRITTEN", 2027, 1, true));
        CertDetail detail = new CertDetail(sqld, "제한 없음", null, "https://www.dataq.or.kr", null, null,
                new Notes(null, null, "합격 후 2년", null, null, null, "SQLP, ADsP"),
                List.of(new ExamInfo("WRITTEN", "필기", 50000, 50, 90, "객관식", "총점 60점 이상", null,
                        List.of("데이터 모델링의 이해", "SQL 기본 및 활용"))),
                null, List.of(), List.of(new PassRate(2026, 3, "필기", 1000, 345, 34.5)));
        CertSummary account = new CertSummary(99, "전산세무 2급", "국가공인 민간자격", null, "사무·회계", "한국세무사회",
                null, List.of("WRITTEN"), false, null);
        CertDetail other = new CertDetail(account, null, null, null, null, null, null, List.of(), null, List.of(), List.of());

        String text = ChatCertFacts.describe(List.of(detail, other),
                Map.of(2L, List.of(new ChatCertFacts.Reference("필기", 40.0, 25, true))), ChatAssistant.GOAL_NAMES);

        assertThat(text).contains("● SQLD (분야 데이터, 종류 국가공인 민간자격, 시행기관 한국데이터산업진흥원) / 이 앱의 학습계획: 만들 수 있음");
        assertThat(text).contains("응시료 50,000원", "50문항", "시험 시간 90분(1시간 30분)", "합격 기준 총점 60점 이상");
        assertThat(text).contains("최근 합격률: 2026년 3회 필기 34.5%");
        assertThat(text).contains("다음 일정: 필기 원서 접수 시작 2027-02-01 (61일 남음, 지난 일정으로 짐작한 예상 날짜");
        assertThat(text).contains("참고 공부시간: 필기 40시간 (합격 후기 25건의 중간값)");
        assertThat(text).contains("● 전산세무 2급", "아직 만들 수 없음 (정보만 제공)");
        // 상담 자료에 들어가면 예전의 "자료 없음" 줄 대신 이 글이 쓰인다
        String facts = ChatAssistant.facts(TODAY, null, text);
        assertThat(facts).contains("[자격증 정보]").doesNotContain("다른 시험의 합격 기준·문항 수·시험 시간: 자료 없음");
        assertThat(ChatAssistant.facts(TODAY, null, null)).contains("자료 없음");
    }

    @Test
    void recommendationAnswerKeepsOnlySupportedGoalsUpToThree() throws Exception {
        var node = mapper.readTree("""
                {"intent":"ANSWER","answer":"데이터 쪽이라면 ADsP와 SQLD를 권해요.",
                 "planGoals":["ADsP","SQLD","ADsP","없는 시험","정보처리기사 실기","컴퓨터활용능력 1급 필기"]}""");
        var result = ChatAssistant.parse(node, null, TODAY).orElseThrow();
        assertThat(result.intent()).isEqualTo(ChatAssistant.Intent.ANSWER);
        assertThat(result.goals()).containsExactly("ADsP", "SQLD", "정보처리기사 실기");
    }

    // ---------------- #2 재편성 설명 ----------------

    @Test
    void replanAdviceMaterialAndFallbackUseOnlyJavaNumbers() {
        PlanResponse proposal = new MultiGoalPlanCalculator().calculate(new PlanRequest(120, List.of(
                new GoalInput("replan|SQLD", "SQLD", TODAY.plusDays(20), List.of(
                        new SubjectInput("데이터 모델링의 이해", 6.0, 2, 0, 0),
                        new SubjectInput("SQL 기본 및 활용", 9.0, 2, 0, 0)), TODAY))), TODAY);
        PlanReplanner.Status status = new PlanReplanner.Status(true, 1800, 900, 300, 600, 33, 20);

        String content = ReplanAdvisor.content(ReplanAdvisor.Reason.HARD, "SQL 조인이 어려워요", status, proposal, null);
        assertThat(content).contains("[지연 사유]", "고른 사유: 과목이 어려워서 진도가 느렸어요", "직접 쓴 말: SQL 조인이 어려워요");
        assertThat(content).contains("밀린 시간 600분(10시간) (전체 계획의 33%)");
        assertThat(content).contains("남은 공부량 900분(15시간)", "기간 안에 넣지 못한 시간 0분", "- SQLD 남은 과목: ");
        assertThat(content).contains("[내 학습 현황]\n자료 없음");

        ReplanAdvisor.Advice advice = ReplanAdvisor.fallback(ReplanAdvisor.Reason.HARD, null, status, proposal);
        assertThat(advice.llmUsed()).isFalse();
        assertThat(advice.modelName()).isEqualTo("RULE");
        assertThat(advice.tips()).hasSize(2);
        // 기본 문장의 숫자는 모두 자료에 있는 숫자다
        NumberGuard guard = new NumberGuard();
        assertThat(guard.findViolations(advice.analysis() + advice.plan() + String.join("", advice.tips()),
                guard.allowedNumbers(content))).isEmpty();
        assertThat(ReplanAdvisor.clean("  a\n b  ")).isEqualTo("a b");
        assertThat(ReplanAdvisor.clean("x".repeat(500))).hasSize(ReplanAdvisor.MAX_DETAIL);
        assertThat(ReplanAdvisor.clean("   ")).isNull();
    }

    // ---------------- #1 학습전략 ----------------

    private static StudyStrategyAdvisor.Evidence sqldEvidence(int theory, int past, int balanced) {
        var goal = new StudyStrategyAdvisor.GoalInput("db-2-WRITTEN", "SQLD", List.of(
                new StudyStrategyAdvisor.SubjectInput("데이터 모델링의 이해", 3, 480),
                new StudyStrategyAdvisor.SubjectInput("SQL 기본 및 활용", 1, 900)));
        Map<String, Integer> counts = new LinkedHashMap<>();
        counts.put("THEORY", theory);
        counts.put("PAST_EXAM", past);
        counts.put("BALANCED", balanced);
        return StudyStrategyAdvisor.evidence(goal, counts, "비전공자", Map.of(
                "SQL 기본 및 활용", new SubjectMentions(4, 3, 1),
                "예전 과목", new SubjectMentions(9, 0, 0)), 10);
    }

    @Test
    void strategyEvidenceComputesSharesAndMarksSmallSamplesAsReference() {
        var e = sqldEvidence(139, 39, 100);
        assertThat(e.sampleSize()).isEqualTo(278);
        assertThat(e.reference()).isFalse();
        assertThat(e.methods().get(0).label()).isEqualTo("이론 위주");
        assertThat(e.methods().get(0).percent()).isEqualTo(50);
        assertThat(e.mentions()).containsOnlyKeys("SQL 기본 및 활용");   // 계획 카드에 없는 과목의 언급은 버린다
        String content = StudyStrategyAdvisor.content(List.of(e));
        assertThat(content).contains("[시험 key=db-2-WRITTEN] SQLD");
        assertThat(content).contains("- SQL 기본 및 활용: 이해도 낯섦, 계획에 넣은 시간 900분(15시간), 후기 언급: 어렵다 4건 · 쉽다 3건 · 건너뛰었다 1건");
        assertThat(content).contains("이론 위주 50% (139건)", "근거: SQLD 비전공자 유효 합격 후기 278건");

        var small = sqldEvidence(3, 2, 1);
        assertThat(small.reference()).isTrue();
        assertThat(StudyStrategyAdvisor.content(List.of(small))).contains("참고(표본 부족)");
        assertThat(sqldEvidence(0, 0, 0).methods()).isEmpty();
    }

    @Test
    void strategyRejectsOrdersThatDropOrInventSubjectsAndFallsBackToRules() throws Exception {
        var e = sqldEvidence(139, 39, 100);
        var good = StudyStrategyAdvisor.parse(mapper.readTree("""
                {"goals":[{"key":"db-2-WRITTEN","order":["SQL 기본 및 활용","데이터 모델링의 이해"],
                  "orderReason":"어렵다는 언급이 4건이라 먼저 둡니다.","method":"합격 후기의 50%가 이론 위주였어요.",
                  "tips":[{"subject":"데이터 모델링의 이해","tip":"문제로 확인하세요."},
                          {"subject":"없는 과목","tip":"버려진다"},
                          {"subject":"SQL 기본 및 활용","tip":"개념부터 보세요."}]}]}"""), List.of(e));
        assertThat(good.get(0).llmUsed()).isTrue();
        assertThat(good.get(0).order()).containsExactly("SQL 기본 및 활용", "데이터 모델링의 이해");
        assertThat(good.get(0).tips()).extracting(StudyStrategyAdvisor.Tip::subject)
                .containsExactly("SQL 기본 및 활용", "데이터 모델링의 이해");

        for (String order : List.of("[\"SQL 기본 및 활용\"]", "[\"SQL 기본 및 활용\",\"SQL 기본 및 활용\"]",
                "[\"SQL 기본 및 활용\",\"데이터 모델링의 이해\",\"새 과목\"]")) {
            var bad = StudyStrategyAdvisor.parse(mapper.readTree("{\"goals\":[{\"key\":\"db-2-WRITTEN\",\"order\":" + order
                    + ",\"orderReason\":\"r\",\"method\":\"m\",\"tips\":[]}]}"), List.of(e));
            assertThat(bad.get(0).llmUsed()).isFalse();
            // 규칙: 어렵다는 언급이 많은 과목 먼저, 과목은 정확히 한 번씩
            assertThat(bad.get(0).order()).containsExactly("SQL 기본 및 활용", "데이터 모델링의 이해");
            assertThat(bad.get(0).method()).contains("(50%)", "이론 위주");
        }
        // 답에 그 시험이 없으면 기본 전략
        assertThat(StudyStrategyAdvisor.parse(mapper.readTree("{\"goals\":[]}"), List.of(e)).get(0).llmUsed()).isFalse();
    }

    @Test
    void strategyInputIsSanitized() {
        var goals = StudyStrategyAdvisor.sanitize(List.of(
                new StudyStrategyAdvisor.GoalInput("db-2-WRITTEN", " SQLD ", List.of(
                        new StudyStrategyAdvisor.SubjectInput("A", 9, -5),
                        new StudyStrategyAdvisor.SubjectInput("A", 1, 60),
                        new StudyStrategyAdvisor.SubjectInput(" ", 1, 60))),
                new StudyStrategyAdvisor.GoalInput("db-2-WRITTEN", "중복 키", List.of(
                        new StudyStrategyAdvisor.SubjectInput("B", 1, 60))),
                new StudyStrategyAdvisor.GoalInput("db-4-WRITTEN", "ADsP", List.of())));
        assertThat(goals).hasSize(1);
        assertThat(goals.get(0).certificationName()).isEqualTo("SQLD");
        assertThat(goals.get(0).subjects()).containsExactly(new StudyStrategyAdvisor.SubjectInput("A", null, null));
        assertThat(StudyStrategyAdvisor.sanitize(null)).isEmpty();
    }
}
