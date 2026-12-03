package com.passpace.service;

import com.passpace.service.PlanReplanner.PlannedTask;
import org.junit.jupiter.api.Test;

import java.time.LocalDate;
import java.util.ArrayList;
import java.util.List;
import java.util.Map;

import static org.assertj.core.api.Assertions.assertThat;

/** [동건] 상담 도우미에 보여 줄 내 학습 현황 글 - DB·Spring 없이 실행된다 */
class StudyProgressBriefTest {

    /** 2026-12-14 은 월요일 */
    private static final LocalDate TODAY = LocalDate.of(2026, 12, 14);

    /** 12-01(화)부터 30일, 매일 SQL 60분 + 모델링 60분 */
    private static List<PlannedTask> plan() {
        List<PlannedTask> tasks = new ArrayList<>();
        for (int i = 0; i < 30; i++) {
            LocalDate day = LocalDate.of(2026, 12, 1).plusDays(i);
            tasks.add(new PlannedTask(day, "SQLD", "SQL 기본 및 활용", 1L, 60));
            tasks.add(new PlannedTask(day, "SQLD", "데이터 모델링의 이해", 2L, 60));
        }
        return tasks;
    }

    @Test
    void 밀린_시간과_남은_날의_하루_평균을_홈_화면과_같은_기준으로_적는다() {
        // 13일치(1560분) 배정 중 600분 기록 → 960분 밀림 = 전체 3600분의 26%
        String text = StudyProgressBrief.describe("챗봇 학습계획 (SQLD, 하루 120분)", plan(), 600,
                Map.of("SQLD|SQL 기본 및 활용", 480), Map.of(
                        LocalDate.of(2026, 12, 7), 120, LocalDate.of(2026, 12, 9), 90, TODAY, 30), TODAY);
        assertThat(text).contains("계획 기간: 2026-12-01 ~ 2026-12-30");
        assertThat(text).contains("전체 계획 3600분(60시간) / 어제까지 배정 1560분(26시간) / 어제까지 진행 600분(10시간)"
                + " / 밀린 시간 960분(16시간) (전체 계획의 26%)");
        assertThat(text).contains("재편성 추천: 해당");
        // 남은 17일(12-14 ~ 12-30): 원래 2040분(하루 120분), 밀린 양까지 3000분 → 하루 177분
        assertThat(text).contains("남은 공부일 17일 (오늘 포함). 그날들에 원래 배정된 양 2040분(34시간), 하루 평균 120분(2시간)");
        assertThat(text).contains("남은 공부량 3000분(50시간)을 같은 날들에 나누면 하루 평균 177분(2시간 57분)");
        assertThat(text).contains("오늘 배정: SQLD · SQL 기본 및 활용 60분, SQLD · 데이터 모델링의 이해 60분 / 오늘 기록 30분");
        assertThat(text).contains("- SQLD · SQL 기본 및 활용: 계획 1800분(30시간) / 기록 480분(8시간)");
        assertThat(text).contains("- SQLD · 데이터 모델링의 이해: 계획 1800분(30시간) / 기록 0분");
        // 최근 7일 = 12-07(월) ~ 12-13(일)
        assertThat(text).contains("- 12월 7일(월): 계획 120분 / 기록 120분");
        assertThat(text).contains("- 12월 13일(일): 계획 120분 / 기록 0분");
        assertThat(text).contains("최근 7일 합계: 계획 840분(14시간) / 기록 210분(3시간 30분) / 기록한 날 2일 / 계획 대비 25%");
        // 계획은 12-01 부터라 요일마다 1~2일. 월요일(12-07)만 기록이 있었다
        assertThat(text).contains("월요일 1일 중 0일").contains("화요일 2일 중 2일").contains("수요일 2일 중 1일");
        assertThat(text).contains("기록만 안 한 날일 수도");
    }

    @Test
    void 잘_따라가면_밀린_시간이_0분이고_추천에_해당하지_않는다() {
        String text = StudyProgressBrief.describe("계획", plan(), 1600, Map.of(), Map.of(), TODAY);
        assertThat(text).contains("밀린 시간 0분 (전체 계획의 0%)").contains("재편성 추천: 해당 없음");
    }

    @Test
    void 계획이_없으면_없다고_적고_학습기록만_정리한다() {
        String none = StudyProgressBrief.describe(null, List.of(), 0, Map.of(), Map.of(), TODAY);
        assertThat(none).contains("지금 쓰는 학습계획: 없음").contains("최근 7일(어제까지): 계획도 학습기록도 없음");
        assertThat(none).doesNotContain("재편성 추천");

        String onlyRecords = StudyProgressBrief.describe(null, List.of(), 0, Map.of(),
                Map.of(LocalDate.of(2026, 12, 12), 45), TODAY);
        assertThat(onlyRecords).contains("- 12월 12일(토): 계획 0분 / 기록 45분")
                .contains("최근 7일 합계: 계획 0분 / 기록 45분 / 기록한 날 1일\n");
    }

    @Test
    void 기간이_끝난_계획은_다시_나눌_날을_적지_않는다() {
        String text = StudyProgressBrief.describe("계획", plan(), 0, Map.of(), Map.of(), LocalDate.of(2027, 1, 5));
        assertThat(text).contains("계획 기간이 끝남").doesNotContain("남은 공부일").doesNotContain("재편성 추천");
    }

    @Test
    void 분은_시간과_함께_적는다() {
        assertThat(StudyProgressBrief.minutes(45)).isEqualTo("45분");
        assertThat(StudyProgressBrief.minutes(120)).isEqualTo("120분(2시간)");
        assertThat(StudyProgressBrief.minutes(150)).isEqualTo("150분(2시간 30분)");
    }
}
