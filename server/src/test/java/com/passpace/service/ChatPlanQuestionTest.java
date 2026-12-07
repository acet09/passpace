package com.passpace.service;

import com.passpace.dto.chat.ChatDtos.PlanChange;
import com.passpace.dto.chat.ChatDtos.PlanSetup;
import com.passpace.service.ChatPlanQuestion.CertAsk;
import com.passpace.service.ChatPlanQuestion.Period;
import org.junit.jupiter.api.Test;

import java.time.LocalDate;
import java.util.List;
import java.util.Map;
import java.util.Set;
import java.util.stream.Collectors;

import static org.assertj.core.api.Assertions.assertThat;
import static org.assertj.core.api.Assertions.assertThatThrownBy;

/**
 * [동건·12-05] 계획을 요청한 질문 글 읽기. 앱(test/chat_plan_test.dart, chat_adjust_test.dart)에 있던 사례를 그대로 옮겼다
 * — 읽는 곳이 앱에서 서버로 바뀌어도 같은 질문은 같은 값으로 읽혀야 한다.
 */
class ChatPlanQuestionTest {

    private static final LocalDate TODAY = LocalDate.of(2026, 11, 17);

    @Test
    void readsStudyPeriodFromDates() {
        Period both = ChatPlanQuestion.dates("11월 20일부터 1월 10일까지 SQLD 계획", TODAY);
        assertThat(both.start()).isEqualTo(LocalDate.of(2026, 11, 20));
        assertThat(both.end()).isEqualTo(LocalDate.of(2027, 1, 10));
        assertThat(ChatPlanQuestion.dates("2027-03-20 시험", TODAY).end()).isEqualTo(LocalDate.of(2027, 3, 20));
        assertThat(ChatPlanQuestion.dates("2월 30일까지", TODAY).end()).isNull();
        Period reversed = ChatPlanQuestion.dates("2027-03-20부터 2027-03-01까지", TODAY);
        assertThat(reversed.start()).isNull();
        assertThat(reversed.end()).isNull();
        assertThat(ChatPlanQuestion.dates("하루 2시간 공부", TODAY).start()).isNull();
    }

    @Test
    void readsDailyMinutesButNotTheTotalBudget() {
        assertThat(ChatPlanQuestion.dailyMinutes("하루 2시간이면 정보처리기사 필기를 어떻게")).isEqualTo(120);
        assertThat(ChatPlanQuestion.dailyMinutes("매일 90분씩 SQLD 계획")).isEqualTo(90);
        assertThat(ChatPlanQuestion.dailyMinutes("하루에 1시간 30분 공부")).isEqualTo(90);
        assertThat(ChatPlanQuestion.dailyMinutes("하루 2시간 반 정처기")).isEqualTo(150);
        assertThat(ChatPlanQuestion.dailyMinutes("하루 1.5시간")).isEqualTo(90);
        assertThat(ChatPlanQuestion.dailyMinutes("3시간씩 공부할게")).isEqualTo(180);
        assertThat(ChatPlanQuestion.dailyMinutes("총 100시간으로 SQLD 계획")).isNull();
        assertThat(ChatPlanQuestion.dailyMinutes("하루 20분")).isNull();
        assertThat(ChatPlanQuestion.dailyMinutes("SQLD 계획 세워줘")).isNull();
    }

    @Test
    void readsAvailableAndUnavailableWeekdays() {
        assertThat(ChatPlanQuestion.weekdays("월수금만 가능해")).containsExactly(1, 3, 5);
        assertThat(ChatPlanQuestion.weekdays("월, 수, 금에 공부할게")).containsExactly(1, 3, 5);
        assertThat(ChatPlanQuestion.weekdays("화요일이랑 목요일은 안 돼")).containsExactly(1, 3, 5, 6, 7);
        assertThat(ChatPlanQuestion.weekdays("주말은 안 되고 평일만 가능")).containsExactly(1, 2, 3, 4, 5);
        assertThat(ChatPlanQuestion.weekdays("주말 빼고 계획 세워줘")).containsExactly(1, 2, 3, 4, 5);
        assertThat(ChatPlanQuestion.weekdays("주말에만 공부할 수 있어")).containsExactly(6, 7);
        assertThat(ChatPlanQuestion.weekdays("월~금 하루 2시간 가능")).containsExactly(1, 2, 3, 4, 5);
        assertThat(ChatPlanQuestion.weekdays("월요일부터 목요일까지만 돼")).containsExactly(1, 2, 3, 4);
        assertThat(ChatPlanQuestion.weekdays("월수금은 되는데 화목은 안돼")).containsExactly(1, 3, 5);
        assertThat(ChatPlanQuestion.weekdays("평일은 되는데 수요일은 못 해")).containsExactly(1, 2, 4, 5);
        assertThat(ChatPlanQuestion.weekdays("토요일은 공부 못 해")).containsExactly(1, 2, 3, 4, 5, 7);
        assertThat(ChatPlanQuestion.weekdays("일요일만 쉬고 싶어")).containsExactly(1, 2, 3, 4, 5, 6);
        assertThat(ChatPlanQuestion.weekdays("평일엔 2시간, 주말에도 1시간 가능")).containsExactly(1, 2, 3, 4, 5, 6, 7);
        // 요일 이야기가 아니거나, 되는지 안 되는지 알 수 없는 말은 읽지 않는다.
        assertThat(ChatPlanQuestion.weekdays("SQLD 계획 세워줘")).isNull();
        assertThat(ChatPlanQuestion.weekdays("11월 20일부터 1월 10일까지 하루 2시간")).isNull();
        assertThat(ChatPlanQuestion.weekdays("일일 2시간씩 공부 가능")).isNull();
        assertThat(ChatPlanQuestion.weekdays("매일 일정이 바빠서 수목원은 못 가")).isNull();
        assertThat(ChatPlanQuestion.weekdays("이번 주말까지 끝내고 싶어")).isNull();
        assertThat(ChatPlanQuestion.weekdays("그럴 일 수 있어")).isNull();
    }

    @Test
    void readsDifferentMinutesPerWeekday() {
        assertThat(ChatPlanQuestion.weekdayMinutes("평일엔 2시간, 주말엔 4시간 가능"))
                .isEqualTo(Map.of(1, 120, 2, 120, 3, 120, 4, 120, 5, 120, 6, 240, 7, 240));
        assertThat(ChatPlanQuestion.weekdayMinutes("월수금 1시간씩 토요일은 3시간 반"))
                .isEqualTo(Map.of(1, 60, 3, 60, 5, 60, 6, 210));
        assertThat(ChatPlanQuestion.weekdayMinutes("평일 1시간 주말 3시간인데 일요일은 안 돼"))
                .isEqualTo(Map.of(1, 60, 2, 60, 3, 60, 4, 60, 5, 60, 6, 180));
        // 시간이 하나뿐이면 요일과 하루 시간으로 따로 읽는다.
        assertThat(ChatPlanQuestion.weekdayMinutes("월수금 하루 2시간 가능")).isNull();
        assertThat(ChatPlanQuestion.weekdayMinutes("평일 2시간 주말도 2시간")).isNull();
        assertThat(ChatPlanQuestion.weekdayMinutes("SQLD 계획 세워줘")).isNull();
    }

    @Test
    void readsMinutesPerCertificate() {
        assertThat(ChatPlanQuestion.examMinutes("SQLD 1시간, 정처기는 하루 2시간 30분으로 계획"))
                .isEqualTo(Map.of("SQLD", 60, "IPE", 150));
        // 한쪽 자격증에만 붙은 시간은 뒤 자격증에만 적는다 (하루 총 시간으로 읽게 된다).
        assertThat(ChatPlanQuestion.examMinutes("정처기랑 SQLD 하루 2시간 계획")).isEqualTo(Map.of("SQLD", 120));
        assertThat(ChatPlanQuestion.examMinutes("SQLD 계획 세워줘")).isEmpty();
        assertThat(ChatPlanQuestion.examMinutes("ADsP 1시간 컴활 1급 필기는 하루 90분"))
                .isEqualTo(Map.of("ADSP", 60, "CA1", 90));
        // "각각"이면 이어 말한 자격증 모두 같은 시간.
        // 급수(2급·1급)는 시간으로 읽지 않고 그 뒤의 시간을 그 자격증의 것으로 읽는다
        assertThat(ChatPlanQuestion.examMinutes("네트워크관리사 2급 1시간, 리눅스마스터 2급 2시간 계획"))
                .isEqualTo(Map.of("NETADMIN2", 60, "LINUX2", 120));
        assertThat(ChatPlanQuestion.examMinutes("컴활 2급 필기 하루 90분, SQLD 1시간"))
                .isEqualTo(Map.of("CA2", 90, "SQLD", 60));
        assertThat(ChatPlanQuestion.examMinutes("네트워크관리사 2급이랑 리눅스마스터 2급 각각 1시간씩"))
                .isEqualTo(Map.of("NETADMIN2", 60, "LINUX2", 60));
        assertThat(ChatPlanQuestion.examMinutes("정처기랑 SQLD 각각 1시간씩 계획 짜줘"))
                .isEqualTo(Map.of("IPE", 60, "SQLD", 60));
        assertThat(ChatPlanQuestion.examMinutes("정처기랑 SQLD랑 ADsP 각각 하루 1시간씩"))
                .isEqualTo(Map.of("IPE", 60, "SQLD", 60, "ADSP", 60));
        // 다른 자격증에 따로 시간을 적었으면 묶어 말한 쪽도 각자의 시간.
        assertThat(ChatPlanQuestion.examMinutes("정처기 2시간, SQLD랑 ADsP는 1시간씩"))
                .isEqualTo(Map.of("IPE", 120, "SQLD", 60, "ADSP", 60));
        // 이름과 시간 사이 말이 길어도 같은 절이면 읽는다.
        assertThat(ChatPlanQuestion.examMinutes("정처기는 평일 저녁에 퇴근하고 하루 2시간, SQLD는 1시간"))
                .isEqualTo(Map.of("IPE", 120, "SQLD", 60));
        // 앞에서 이름만 나열한 것은 뒤의 시간과 묶지 않는다.
        assertThat(ChatPlanQuestion.examMinutes("정처기 필기랑 SQLD 같이 계획 짜줘. 정처기 2시간 SQLD 1시간"))
                .isEqualTo(Map.of("IPE", 120, "SQLD", 60));
    }

    private static String read(String message) {
        return ChatPlanQuestion.certs(message).stream()
                .map(c -> c.id() + (c.written() ? " 필기" : "") + (c.practical() ? " 실기" : ""))
                .collect(Collectors.joining(", "));
    }

    @Test
    void readsCertificatesWithWrittenOrPractical() {
        assertThat(read("정처기 필기랑 컴활 실기, ADsP 계획")).isEqualTo("IPE 필기, CA1 실기, ADSP 필기");
        assertThat(read("정처기 필기 실기 둘 다")).isEqualTo("IPE 필기 실기");
        assertThat(read("데이터분석 준전문가 준비")).isEqualTo("ADSP 필기");
        assertThat(read("컴퓨터활용능력 1급 실기 계획")).isEqualTo("CA1 실기");
        // 2급은 2급, 급수를 말하지 않으면 1급
        assertThat(read("컴활 2급 계획")).isEqualTo("CA2 필기");
        assertThat(read("컴활 계획")).isEqualTo("CA1 필기");
        assertThat(read("빅분기 필기 계획 짜줘")).isEqualTo("BIGDATA 필기");
        assertThat(ChatPlanQuestion.certs("정보보안기사 실기 준비")).containsExactly(new CertAsk("SECENG", false, true));
        // [12-07] 산업안전기사·전산회계는 IT 자격증이 아니라 대상에서 뺐다
        assertThat(read("산업안전기사 실기 준비")).isEmpty();
        assertThat(read("전산회계 1급 계획")).isEmpty();
        assertThat(read("토익 계획")).isEmpty();
    }

    /** [12-05] IT 자격증 11종. 이름이 비슷한 자격증과 섞지 않는다. */
    @Test
    void readsAdded1205CertificatesWithoutConfusingSimilarNames() {
        assertThat(read("정보보안기사 필기 계획 짜줘")).isEqualTo("SECENG 필기");
        assertThat(read("정처산기 계획")).isEqualTo("INFOIND 필기");
        assertThat(read("정보처리산업기사 실기 계획")).isEqualTo("INFOIND 실기");
        assertThat(read("정처기 계획")).isEqualTo("IPE 필기");
        assertThat(read("사무자동화산업기사 계획")).isEqualTo("OFFICEIND 필기");
        assertThat(read("웹디자인개발기능사 필기 계획")).isEqualTo("WEBDESIGN 필기");
        assertThat(read("컴그기 계획")).isEqualTo("CGRAPHIC 필기");
        assertThat(read("네트워크관리사 계획")).isEqualTo("NETADMIN2 필기");
        assertThat(read("리눅스마스터 2급 계획")).isEqualTo("LINUX2 필기");
        assertThat(read("sqlp 계획")).isEqualTo("SQLP 필기");
        assertThat(read("SQLD 계획")).isEqualTo("SQLD 필기");
        assertThat(read("ADP 계획")).isEqualTo("ADP 필기");
        assertThat(read("adsp 계획")).isEqualTo("ADSP 필기");
        assertThat(read("dasp 계획")).isEqualTo("DASP 필기");
        assertThat(read("aws saa 계획")).isEqualTo("AWSSAA 필기");
        // 지원하지 않는 급수는 찾지 않는다
        assertThat(ChatPlanQuestion.certs("네트워크관리사 1급 계획")).isEmpty();
        assertThat(ChatPlanQuestion.certs("리눅스마스터 1급 계획")).isEmpty();
        // 실기가 따로 있는 것과 없는 것
        assertThat(ChatPlanQuestion.certs("ADP 실기 준비")).containsExactly(new CertAsk("ADP", false, true));
        assertThat(ChatPlanQuestion.certs("SQLP 실기 준비")).containsExactly(new CertAsk("SQLP", true, false));
        assertThat(ChatPlanQuestion.certs("ADP랑 SQLP, 정보보안기사 같이 계획")).extracting(CertAsk::id)
                .containsExactly("ADP", "SQLP", "SECENG");
    }

    /** [12-07] 리눅스마스터 2급: 1차·2차 중 하나만 말하면 그 시험, 둘 다 말하거나 차수가 없으면 전체 */
    @Test
    void readsLinuxMasterFirstAndSecondExams() {
        assertThat(read("리눅스마스터 2급 1차 계획 짜줘")).isEqualTo("LINUX2_1 필기");
        assertThat(read("리눅스마스터 1차 준비")).isEqualTo("LINUX2_1 필기");
        assertThat(read("리마 2급 1차 계획")).isEqualTo("LINUX2_1 필기");
        assertThat(read("리눅스마스터 2급 2차 계획")).isEqualTo("LINUX2_2 필기");
        assertThat(read("리눅스 마스터 2 급 2 차 응시료 알려줘")).isEqualTo("LINUX2_2 필기");
        // 둘 다 말했거나 차수가 없으면 1차+2차 전체
        assertThat(read("리눅스마스터 2급 1차랑 2차 계획")).isEqualTo("LINUX2 필기");
        assertThat(read("리눅스마스터 1·2차 계획")).isEqualTo("LINUX2 필기");
        assertThat(read("리눅스마스터 2급 1, 2차 일정")).isEqualTo("LINUX2 필기");
        assertThat(read("리눅스마스터 계획")).isEqualTo("LINUX2 필기");
        assertThat(read("리마 2급 계획")).isEqualTo("LINUX2 필기");
        // [12-07] 1급은 차수를 말했을 때 1차(필기)·2차(실기)로 (차수가 없으면 상담 흐름이 묻는다)
        assertThat(read("리눅스마스터 1급 1차 계획")).isEqualTo("LINUX1_1 필기");
        assertThat(read("리마1 실기")).isEqualTo("LINUX1_2 필기");
        assertThat(ChatPlanQuestion.certs("리눅스마스터 1급 계획")).isEmpty();
        // 다른 자격증과 함께
        assertThat(read("SQLD랑 리눅스마스터 2급 2차 같이 계획")).isEqualTo("SQLD 필기, LINUX2_2 필기");
        assertThat(setup("리눅스마스터 2급 1차 계획").exams()).containsExactly("리눅스마스터 2급 1차");
        assertThat(setup("리눅스마스터 2급 2차 계획").exams()).containsExactly("리눅스마스터 2급 2차");
        assertThat(setup("리눅스마스터 2급 계획").exams()).containsExactly("리눅스마스터 2급");
    }

    /** 찾는 말 목록의 시험 이름은 상담 도우미·플래너 카탈로그의 이름과 같아야 카드가 열린다. */
    @Test
    void everyCertificateMapsToCatalogGoalNames() {
        List<String> mapped = ChatPlanQuestion.CERTS.stream()
                .flatMap(c -> c.practical() == null ? java.util.stream.Stream.of(c.written())
                        : java.util.stream.Stream.of(c.written(), c.practical()))
                .toList();
        assertThat(mapped).containsExactlyInAnyOrderElementsOf(ChatAssistant.GOAL_NAMES);
    }

    private static PlanSetup setup(String message) {
        return ChatPlanQuestion.setup(message, null, null, TODAY);
    }

    @Test
    void setupPicksExamsFromTheQuestion() {
        assertThat(setup("정처기랑 sqld 계획").exams()).containsExactly("정보처리기사 필기 (2027~)", "SQLD");
        assertThat(setup("정보처리기사 실기 준비").exams()).containsExactly("정보처리기사 실기");
        assertThat(setup("빅분기 필기랑 컴활 2급 계획").exams()).containsExactly("컴퓨터활용능력 2급 필기", "빅데이터분석기사 필기");
        assertThat(setup("토익 계획")).isNull();
        assertThat(setup("정처기 필기 실기랑 SQLD, ADsP 계획").exams()).hasSize(4);
        // [12-06] 자격증 수는 제한하지 않는다: 말한 자격증을 모두 카드에 넣는다.
        assertThat(setup("정처기, SQLD, ADsP, 컴활 계획").exams()).hasSize(4);
        assertThat(setup("정처기, SQLD, ADsP, 컴활 1급, 빅분기, 정보보안기사, SQLP, 리눅스마스터 계획").exams())
                .hasSize(8);
    }

    @Test
    void setupUsesGoalsReadByTheAssistant() {
        // 찾는 말 목록에 없는 표현: 질문 글에서는 못 찾지만 상담 도우미가 읽어 준 이름으로 연다.
        assertThat(setup("에스큐엘디 계획 짜줘")).isNull();
        assertThat(ChatPlanQuestion.setup("에스큐엘디 계획 짜줘", List.of("SQLD"), null, TODAY).exams())
                .containsExactly("SQLD");
        assertThat(ChatPlanQuestion.setup("빅데이터 기사 필기 실기 둘 다",
                List.of("빅데이터분석기사 필기", "빅데이터분석기사 실기"), null, TODAY).exams()).hasSize(2);
        // 목록이 비었거나 모르는 이름이면 질문 글에서 찾는다.
        assertThat(ChatPlanQuestion.setup("SQLD 계획", List.of(), null, TODAY).exams()).containsExactly("SQLD");
        assertThat(ChatPlanQuestion.setup("SQLD 계획", List.of("없는 시험"), null, TODAY).exams())
                .containsExactly("SQLD");
        assertThat(ChatPlanQuestion.setup("전부",
                List.of("SQLD", "빅데이터분석기사 필기", "정보보안기사 필기", "컴퓨터활용능력 2급 필기"), null, TODAY).exams())
                .hasSize(4);

        // 이름을 틀리게 써서 글에서는 시간을 한쪽만 읽지만, 상담 도우미가 읽어 준 값으로 둘 다 넣는다.
        PlanSetup told = ChatPlanQuestion.setup("에스큐엘디 1시간, 빅분기 2시간 계획",
                List.of("SQLD", "빅데이터분석기사 필기"), Map.of("SQLD", 60, "빅데이터분석기사 필기", 120), TODAY);
        assertThat(told.examMinutes()).isEqualTo(Map.of("SQLD", 60, "빅데이터분석기사 필기", 120));
        assertThat(told.dailyMinutes()).isEqualTo(180);
        // 일부 시험의 시간만 읽어 줬으면 나누지 않는다.
        PlanSetup partial = ChatPlanQuestion.setup("에스큐엘디랑 빅분기 계획",
                List.of("SQLD", "빅데이터분석기사 필기"), Map.of("SQLD", 60), TODAY);
        assertThat(partial.examMinutes()).isNull();
        assertThat(partial.dailyMinutes()).isNull();
    }

    @Test
    void setupSplitsMinutesPerCertificateOnlyWhenClear() {
        PlanSetup split = setup("SQLD 1시간 정처기 2시간씩 계획 세워줘");
        assertThat(split.examMinutes()).isEqualTo(Map.of("SQLD", 60, "정보처리기사 필기 (2027~)", 120));
        assertThat(split.dailyMinutes()).isEqualTo(180);
        // 한쪽 자격증에만 붙은 시간은 하루 총 시간이다.
        PlanSetup total = setup("정처기랑 SQLD 하루 2시간 계획");
        assertThat(total.examMinutes()).isNull();
        assertThat(total.dailyMinutes()).isEqualTo(120);

        PlanSetup all = setup("정처기랑 SQLD랑 ADsP 각각 하루 1시간씩 계획");
        assertThat(all.examMinutes()).hasSize(3).containsValues(60);
        assertThat(all.dailyMinutes()).isEqualTo(180);
        // 셋 중 둘만 시간을 적으면 적은 것은 넣어 두고, 빠진 자격증은 카드에서 묻는다.
        PlanSetup part = setup("정처기 하루 2시간, SQLD 1시간, 그리고 ADsP 계획");
        assertThat(part.examMinutes()).isEqualTo(Map.of("정보처리기사 필기 (2027~)", 120, "SQLD", 60));
        assertThat(part.dailyMinutes()).isNull();

        PlanSetup two = setup("ADsP 1시간, 컴활 필기 2시간 계획 세워줘");
        assertThat(two.exams()).containsExactly("ADsP", "컴퓨터활용능력 1급 필기");
        assertThat(two.dailyMinutes()).isEqualTo(180);
        // 한 자격증의 필기·실기를 함께 고르면 시간을 나누지 않는다.
        PlanSetup both = setup("컴활 필기 실기 하루 2시간 계획");
        assertThat(both.exams()).hasSize(2);
        assertThat(both.examMinutes()).isNull();
        assertThat(both.dailyMinutes()).isEqualTo(120);
    }

    @Test
    void setupReadsDaysPeriodAndBudget() {
        PlanSetup days = setup("SQLD 계획 세워줘. 화요일이랑 일요일은 안 돼");
        assertThat(days.weekdays()).containsExactly(1, 3, 4, 5, 6);
        assertThat(days.weekdayMinutes()).isNull();
        assertThat(setup("SQLD 계획 다시").weekdays()).isNull();

        PlanSetup perDay = setup("SQLD 계획. 월요일은 1시간, 토요일은 4시간 가능해");
        assertThat(perDay.weekdayMinutes()).isEqualTo(Map.of("1", 60, "6", 240));
        assertThat(perDay.weekdays()).containsExactly(1, 6);
        assertThat(perDay.dailyMinutes()).isEqualTo(240);   // 가장 긴 요일의 시간

        PlanSetup plain = setup("하루 3시간 SQLD 계획");
        assertThat(plain.dailyMinutes()).isEqualTo(180);
        assertThat(plain.startDate()).isNull();
        assertThat(plain.endDate()).isNull();
        assertThat(plain.budgetHours()).isNull();

        PlanSetup period = setup("11월 20일부터 1월 10일까지 SQLD 계획, 총 100시간");
        assertThat(period.startDate()).isEqualTo("2026-11-20");
        assertThat(period.endDate()).isEqualTo("2027-01-10");
        assertThat(period.budgetHours()).isEqualTo(100);
        assertThat(period.dailyMinutes()).isNull();
    }

    /** 상담 도우미가 꺼져 있을 때, 열려 있는 카드에 반영할 요일 변경 */
    @Test
    void weekdayChangeForAnOpenCard() {
        PlanChange off = ChatPlanQuestion.weekdayChange("화요일은 안 돼");
        assertThat(off.weekdays()).containsExactly(1, 3, 4, 5, 6, 7);
        assertThat(off.weekdayMinutes()).isNull();
        PlanChange perDay = ChatPlanQuestion.weekdayChange("평일 1시간, 주말 3시간으로 할게");
        assertThat(perDay.weekdays()).isNull();
        assertThat(perDay.weekdayMinutes()).containsEntry("1", 60).containsEntry("7", 180).hasSize(7);
        assertThat(ChatPlanQuestion.weekdayChange("SQLD는 어떤 과목부터 공부할까요?")).isNull();
        assertThat(Set.copyOf(ChatPlanQuestion.weekdayChange("주말만 가능").weekdays())).isEqualTo(Set.of(6, 7));
    }
}
