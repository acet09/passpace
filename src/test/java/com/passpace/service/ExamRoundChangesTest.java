package com.passpace.service;

import com.passpace.constant.ExamType;
import com.passpace.dto.collect.CollectDtos.ExamScheduleItem;
import com.passpace.repository.ExamRoundRepository.StoredRound;
import org.junit.jupiter.api.Test;

import java.time.LocalDate;

import static org.assertj.core.api.Assertions.assertThat;

/** 시험일정 재수집 때 바뀐 날짜 찾기 (수집기들이 함께 쓰는 비교) */
class ExamRoundChangesTest {

    private static final LocalDate REG_START = LocalDate.of(2027, 1, 11);
    private static final LocalDate REG_END = LocalDate.of(2027, 1, 15);
    private static final LocalDate EXAM_START = LocalDate.of(2027, 2, 20);
    private static final LocalDate EXAM_END = LocalDate.of(2027, 2, 20);
    private static final LocalDate RESULT = LocalDate.of(2027, 3, 12);

    private static StoredRound stored(LocalDate examEnd) {
        return new StoredRound(7L, REG_START, REG_END, EXAM_START, examEnd, RESULT);
    }

    private static ExamScheduleItem item(LocalDate regStart, LocalDate regEnd, LocalDate examStart, LocalDate examEnd,
                                         LocalDate result) {
        return new ExamScheduleItem(2027, 64, ExamType.WRITTEN, regStart, regEnd, examStart, examEnd, result, "SQLD 제64회");
    }

    @Test
    void 바뀐_날짜가_없으면_null() {
        assertThat(ExamRoundChanges.changedFields(stored(EXAM_END), item(REG_START, REG_END, EXAM_START, EXAM_END, RESULT)))
                .isNull();
    }

    @Test
    void 시험_종료일만_바뀌어도_변경으로_본다() {
        // 저장된 종료일이 다른 날
        assertThat(ExamRoundChanges.changedFields(stored(EXAM_END.plusDays(1)),
                item(REG_START, REG_END, EXAM_START, EXAM_END, RESULT)))
                .isEqualTo("[\"exam_end_date\"]");
        // 저장된 종료일이 비어 있음
        assertThat(ExamRoundChanges.changedFields(stored(null), item(REG_START, REG_END, EXAM_START, EXAM_END, RESULT)))
                .isEqualTo("[\"exam_end_date\"]");
    }

    @Test
    void 바뀐_항목을_정해진_순서의_JSON_배열로_돌려준다() {
        assertThat(ExamRoundChanges.changedFields(stored(EXAM_END),
                item(REG_START.plusDays(1), REG_END.plusDays(1), EXAM_START.plusDays(7), EXAM_END.plusDays(7), null)))
                .isEqualTo("[\"reg_start_at\",\"reg_end_at\",\"exam_start_date\",\"exam_end_date\",\"result_date\"]");
        assertThat(ExamRoundChanges.changedFields(stored(EXAM_END),
                item(REG_START, REG_END, EXAM_START, EXAM_END, RESULT.plusDays(3))))
                .isEqualTo("[\"result_date\"]");
    }
}
