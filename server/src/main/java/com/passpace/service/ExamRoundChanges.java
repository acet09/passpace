package com.passpace.service;

import com.passpace.dto.collect.CollectDtos.ExamScheduleItem;
import com.passpace.repository.ExamRoundRepository.StoredRound;

import java.util.ArrayList;
import java.util.List;
import java.util.Objects;

/**
 * 저장된 회차와 새로 수집한 회차의 날짜 비교.
 * 시험일정 수집기(큐넷 API · SQLD API · dataq 크롤링)가 모두 이 한 곳을 쓴다.
 */
final class ExamRoundChanges {

    private ExamRoundChanges() {
    }

    /** 바뀐 항목 이름을 JSON 배열 문자열로. 바뀐 게 없으면 null (시험 종료일도 비교한다) */
    static String changedFields(StoredRound before, ExamScheduleItem after) {
        List<String> changed = new ArrayList<>();
        if (!Objects.equals(before.regStart(), after.regStart())) changed.add("\"reg_start_at\"");
        if (!Objects.equals(before.regEnd(), after.regEnd())) changed.add("\"reg_end_at\"");
        if (!Objects.equals(before.examStart(), after.examStart())) changed.add("\"exam_start_date\"");
        if (!Objects.equals(before.examEnd(), after.examEnd())) changed.add("\"exam_end_date\"");
        if (!Objects.equals(before.resultDate(), after.resultDate())) changed.add("\"result_date\"");
        return changed.isEmpty() ? null : "[" + String.join(",", changed) + "]";
    }
}
