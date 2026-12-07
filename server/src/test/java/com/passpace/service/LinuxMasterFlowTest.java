package com.passpace.service;

import com.passpace.dto.chat.ChatDtos.ChatRequest;
import com.passpace.dto.chat.ChatDtos.ChatResponse;
import com.passpace.dto.chat.ChatDtos.ChatTurn;
import com.passpace.dto.chat.ChatDtos.PlanPeriod;
import com.passpace.jwt.JwtPrincipal;
import com.passpace.repository.ChatPlanStore;
import com.passpace.repository.ChatRepository;
import com.passpace.repository.StudyReferenceQuery;
import com.passpace.repository.UserStudyProfileQuery;
import com.passpace.service.LinuxMasterFlow.Action;
import com.passpace.service.LinuxMasterFlow.Decision;
import com.passpace.service.LinuxMasterFlow.Round;
import com.passpace.service.LinuxMasterFlow.State;
import org.junit.jupiter.api.Test;

import java.time.LocalDate;
import java.util.ArrayList;
import java.util.List;
import java.util.Optional;

import static org.assertj.core.api.Assertions.assertThat;
import static org.mockito.ArgumentMatchers.any;
import static org.mockito.ArgumentMatchers.anyInt;
import static org.mockito.ArgumentMatchers.anyLong;
import static org.mockito.ArgumentMatchers.anyString;
import static org.mockito.Mockito.mock;
import static org.mockito.Mockito.never;
import static org.mockito.Mockito.verify;
import static org.mockito.Mockito.when;

/** [동건 · 12-07] 리눅스마스터 상담: 꼬리 질문으로 등급·차수 확정 → 학습계획 카드 (작업 지시의 확인 테스트 1~6) */
class LinuxMasterFlowTest {

    private static final LocalDate TODAY = LocalDate.of(2026, 12, 7);

    // ------------------------------------------------------------------
    // 대화 흉내: 사용자 글을 차례로 보내고, Java 가 보낸 답을 앞 대화로 쌓는다
    // ------------------------------------------------------------------

    private final List<ChatTurn> history = new ArrayList<>();

    private Decision say(String message) {
        Decision d = LinuxMasterFlow.decide(List.copyOf(history), message, TODAY);
        history.add(new ChatTurn("user", message));
        if (d != null) history.add(new ChatTurn("assistant", d.action() == Action.ANSWER_INFO ? "(답)" + d.suffix() : d.text()));
        return d;
    }

    private static void assertCard(Decision d, String... exams) {
        assertThat(d).isNotNull();
        assertThat(d.opensCard()).as("카드로 마무리").isTrue();
        assertThat(d.exams()).containsExactly(exams);
    }

    // 1. "리마" → 1급/2급 → "2급" → 1차/2차 → "1차" → 확정 문장 → 카드
    @Test
    void 리마_2급_1차는_카드까지_간다() {
        Decision grade = say("리마");
        assertThat(grade.action()).isEqualTo(Action.ASK_GRADE);
        assertThat(grade.text()).contains(LinuxMasterFlow.MARK_GRADE, "1. 1급", "2. 2급");

        Decision round = say("2급");
        assertThat(round.action()).isEqualTo(Action.ASK_ROUND);
        assertThat(round.text()).contains(LinuxMasterFlow.MARK_ROUND2, "1. 1차 · 리눅스 일반",
                "2. 2차 · 리눅스 운영 및 관리, 리눅스 활용").doesNotContain("둘 다");

        Decision card = say("1차");
        assertThat(card.action()).isEqualTo(Action.OPEN_CARD);
        assertThat(card.text()).startsWith("리눅스마스터 2급 1차 시험으로 학습계획을 만들게요.");
        assertCard(card, "리눅스마스터 2급 1차");
    }

    @Test
    void 번호로_답해도_카드까지_간다() {
        say("리눅스마스터");
        assertThat(say("2").action()).isEqualTo(Action.ASK_ROUND);
        assertCard(say("2번"), "리눅스마스터 2급 2차");
    }

    // 2. "리눅스 마스터 공부하려고" → 같은 흐름 → 카드
    @Test
    void 리눅스_마스터_공부하려고도_카드까지_간다() {
        assertThat(say("리눅스 마스터 공부하려고").action()).isEqualTo(Action.ASK_GRADE);
        assertThat(say("1급").text()).contains(LinuxMasterFlow.MARK_ROUND1, "1. 1차 필기", "2. 2차 실기");
        Decision card = say("1차");
        assertThat(card.text()).startsWith("리눅스마스터 1급 1차 시험으로 학습계획을 만들게요.").contains("잠정 기준");
        assertCard(card, "리눅스마스터 1급 1차");
    }

    // 3. "리마 하루2시간 계획추천" → 등급 → 차수 → 카드 (하루 2시간 채워진 상태)
    @Test
    void 처음에_말한_하루_시간은_카드에_채운다() {
        assertThat(say("리마 하루2시간 계획추천").action()).isEqualTo(Action.ASK_GRADE);
        assertThat(say("2급").action()).isEqualTo(Action.ASK_ROUND);
        Decision card = say("2차");
        assertCard(card, "리눅스마스터 2급 2차");
        assertThat(card.context()).contains("하루2시간");
        assertThat(ChatPlanQuestion.setup(card.context(), card.exams(), null, TODAY).dailyMinutes()).isEqualTo(120);
    }

    // 4. "리눅스마스터 1급 2차" → 질문 없이 확정 문장 → 카드 (과목: 실기)
    @Test
    void 등급과_차수를_함께_말하면_바로_카드() {
        Decision d = say("리눅스마스터 1급 2차");
        assertThat(d.action()).isEqualTo(Action.OPEN_CARD);
        assertThat(d.text()).startsWith("리눅스마스터 1급 2차 시험으로 학습계획을 만들게요.").contains("과목: 실기");
        assertCard(d, "리눅스마스터 1급 2차");
        assertThat(StudyHoursEvidence.linuxMaster1Second().subjects())
                .extracting(StudyHoursEvidence.SubjectEstimate::name).containsExactly(StudyHoursEvidence.LINUX1_PRACTICAL_SUBJECT);
        for (String message : List.of("리마2 1차", "리마 2 2차", "리마1 실기", "리눅스마스터 1급 필기 계획", "리마 2급 온라인 시험 준비"))
            assertThat(LinuxMasterFlow.decide(List.of(), message, TODAY).action()).as(message).isEqualTo(Action.OPEN_CARD);
        // 2급 2차 카드에는 1차 과목이 나오지 않는다
        assertThat(LinuxMasterFlow.decide(List.of(), "리마2 2차", TODAY).text()).doesNotContain("리눅스 일반");
    }

    // 5. 중간에 "응시료 얼마야?" → 답한 뒤 남은 질문 또는 카드로 복귀
    @Test
    void 정보_질문은_답한_뒤_남은_질문이나_카드로_돌아온다() {
        say("리마");
        Decision beforeGrade = say("응시료 얼마야?");
        assertThat(beforeGrade.action()).isEqualTo(Action.ANSWER_INFO);
        assertThat(beforeGrade.suffix()).contains(LinuxMasterFlow.MARK_GRADE);
        assertThat(beforeGrade.opensCard()).isFalse();

        say("2급");
        Decision beforeRound = say("2차 실기도 있어?");
        // "2차"를 말했으니 차수가 정해져 답 뒤에 카드로 간다. 자료에는 "2급은 실기 없음"이 들어 있다
        assertThat(beforeRound.action()).isEqualTo(Action.ANSWER_INFO);
        assertThat(beforeRound.note()).contains("리눅스마스터 2급 2차", "2급에는 실기가 없습니다");
        assertCard(beforeRound, "리눅스마스터 2급 2차");
        assertThat(beforeRound.suffix()).contains("리눅스마스터 2급 2차 " + LinuxMasterFlow.MARK_CARD);

        history.clear();
        say("리눅스마스터 2급");
        Decision mid = say("응시료 얼마야?");
        assertThat(mid.suffix()).contains(LinuxMasterFlow.MARK_ROUND2);
        assertThat(mid.note()).contains("차수 미정");
        assertCard(say("1차"), "리눅스마스터 2급 1차");
    }

    // 6. 어떤 경우에도 안내문만으로 끝나지 않는다: 흐름 안의 모든 답은 다음 질문이나 카드로 이어진다
    @Test
    void 흐름_안의_답은_항상_다음_질문이나_카드로_이어진다() {
        List<List<String>> conversations = List.of(
                List.of("리마", "2급", "1차"),
                List.of("리마", "합격률 알려줘", "1급", "일정 언제야?", "2차"),
                List.of("리눅스 마스터 공부하려고", "음", "2급", "모르겠어", "2차"),
                List.of("linux master 계획", "2", "1"),
                List.of("리마 하루 3시간", "1급", "필기"));
        for (List<String> conversation : conversations) {
            history.clear();
            Decision last = null;
            for (String message : conversation) {
                last = say(message);
                assertThat(last).as(conversation + " / " + message).isNotNull();
                String tail = last.action() == Action.ANSWER_INFO ? last.suffix() : last.text();
                assertThat(last.opensCard()
                        || tail.contains(LinuxMasterFlow.MARK_GRADE) || tail.contains(LinuxMasterFlow.MARK_ROUND1)
                        || tail.contains(LinuxMasterFlow.MARK_ROUND2)).as(conversation + " / " + message).isTrue();
            }
            assertThat(last.opensCard()).as(conversation.toString()).isTrue();
        }
    }

    @Test
    void 바꾸면_새_등급_차수로_이어_간다() {
        say("리마2 1차");
        assertCard(say("2차로 바꿀래"), "리눅스마스터 2급 2차");
        assertCard(say("아니 1급 필기로"), "리눅스마스터 1급 1차");
        // 카드를 연 뒤의 "고마워"·정보 질문은 평소 상담으로
        assertThat(say("고마워")).isNull();
    }

    @Test
    void 둘_다라고_하면_1차_뒤에_2차를_두는_카드() {
        say("리눅스마스터 2급");
        Decision d = say("둘 다");
        assertCard(d, "리눅스마스터 2급 1차", "리눅스마스터 2급 2차");
        assertThat(d.periods()).containsEntry("리눅스마스터 2급 1차", new PlanPeriod("리눅스마스터 2급 1차", "2026-12-07", "2027-02-04"))
                .containsEntry("리눅스마스터 2급 2차", new PlanPeriod("리눅스마스터 2급 2차", "2027-02-05", "2027-03-13"));
    }

    @Test
    void 리눅스마스터가_아니면_평소_흐름으로() {
        assertThat(LinuxMasterFlow.decide(List.of(), "리마인드 해줘", TODAY)).isNull();
        assertThat(LinuxMasterFlow.decide(List.of(), "리마스터 앨범", TODAY)).isNull();
        assertThat(LinuxMasterFlow.decide(List.of(), "정처기 계획", TODAY)).isNull();
        assertThat(LinuxMasterFlow.decide(List.of(), "SQLD랑 리눅스마스터 2급 2차 같이 계획 짜줘", TODAY)).isNull();
        say("리마");
        assertThat(say("SQLD 계획 짜줘")).isNull();
        // 다른 자격증과 함께 말하면 평소 카드가 리눅스마스터 시험을 알아본다
        assertThat(ChatPlanQuestion.setup("SQLD랑 리마2 2차 계획", null, null, TODAY).exams())
                .containsExactly("SQLD", "리눅스마스터 2급 2차");
        assertThat(ChatPlanQuestion.setup("SQLD랑 리마1 실기 계획", null, null, TODAY).exams())
                .containsExactly("SQLD", "리눅스마스터 1급 2차");
    }

    @Test
    void 상태는_등급이_바뀌면_차수를_다시_정한다() {
        assertThat(LinuxMasterFlow.apply(new State(2, Round.FIRST), "1급", null)).isEqualTo(new State(1, null));
    }

    // ------------------------------------------------------------------
    // ChatServiceImpl 에 붙인 모양 (진짜 LLM·DB 없이)
    // ------------------------------------------------------------------

    private final ChatRepository repo = mock(ChatRepository.class);
    private final ChatAssistant assistant = mock(ChatAssistant.class);
    private final ChatCertFacts certFacts = mock(ChatCertFacts.class);
    private final JwtPrincipal user = new JwtPrincipal(1L, "user", "닉네임", null, "USER");

    private ChatServiceImpl service(List<ChatTurn> before) {
        when(repo.findCertificationId(anyString())).thenReturn(Optional.of(1L));
        when(repo.isOwner(anyLong(), anyLong())).thenReturn(true);
        when(repo.findRecentTurns(anyLong(), anyInt())).thenReturn(before);
        when(repo.findRecentUserMessages(anyLong(), anyInt())).thenReturn(List.of());
        when(repo.findPassCriteria(anyLong())).thenReturn(Optional.empty());
        when(assistant.enabled()).thenReturn(true);
        when(certFacts.text()).thenReturn("● 리눅스마스터 2급 1차 / 이 앱의 학습계획: 만들 수 있음\n");
        return new ChatServiceImpl(mock(ConditionExtractor.class), mock(StatsAnalyzer.class), mock(AnswerComposer.class),
                repo, mock(UserStudyProfileQuery.class), mock(StudyReferenceQuery.class), assistant,
                mock(ChatPlanStore.class), certFacts, "IPE");
    }

    @Test
    void 서비스는_되묻기를_LLM_없이_하고_카드에_하루_시간을_채운다() {
        ChatResponse ask = service(List.of()).answer(new ChatRequest("리마 하루2시간 계획추천", 9L), user);
        assertThat(ask.answer()).contains(LinuxMasterFlow.MARK_GRADE);
        assertThat(ask.notice()).isNull();
        verify(assistant, never()).reply(anyString(), any(), any(), any(), any(), any(), any());

        List<ChatTurn> before = List.of(new ChatTurn("user", "리마 하루2시간 계획추천"),
                new ChatTurn("assistant", LinuxMasterFlow.GRADE_QUESTION),
                new ChatTurn("user", "2급"), new ChatTurn("assistant", LinuxMasterFlow.ROUND2_QUESTION));
        ChatResponse card = service(before).answer(new ChatRequest("1차", 9L), user);
        assertThat(card.answer()).startsWith("리눅스마스터 2급 1차 시험으로 학습계획을 만들게요.");
        assertThat(card.notice()).isEqualTo("AUTO_PLAN_SETUP");
        assertThat(card.planSetup().exams()).containsExactly("리눅스마스터 2급 1차");
        assertThat(card.planSetup().dailyMinutes()).isEqualTo(120);
        assertThat(card.planGoals()).containsExactly("리눅스마스터 2급 1차");
    }

    @Test
    void 서비스는_정보_답_뒤에_카드를_연다() {
        ChatServiceImpl service = service(List.of());
        when(assistant.reply(anyString(), any(), any(), any(), any(), any(), any())).thenReturn(Optional.of(
                new ChatAssistant.Result(ChatAssistant.Intent.ANSWER, "1급 2차 응시료는 77,000원이에요.", null)));
        ChatResponse r = service.answer(new ChatRequest("리마1 2차 응시료 얼마야?", 9L), user);
        assertThat(r.answer()).startsWith("1급 2차 응시료는 77,000원이에요.")
                .contains("리눅스마스터 1급 2차 " + LinuxMasterFlow.MARK_CARD);
        assertThat(r.notice()).isEqualTo("AUTO_PLAN_SETUP");
        assertThat(r.planSetup().exams()).containsExactly("리눅스마스터 1급 2차");
        assertThat(r.llmUsed()).isTrue();
    }
}
