package com.passpace.collect.llm;

import com.passpace.collect.llm.JdbcLlmExtractionRepository.Candidate;
import com.passpace.repository.PassReviewRepository.RejudgeTarget;
import org.junit.jupiter.api.Test;

import java.util.List;
import java.util.Map;

import static com.passpace.collect.llm.JdbcLlmExtractionRepository.STATS;
import static com.passpace.collect.llm.JdbcLlmExtractionRepository.NEEDS_CHECK;
import static com.passpace.collect.llm.JdbcLlmExtractionRepository.OTHER;
import static org.assertj.core.api.Assertions.assertThat;

/** [용성 · 12-06 비용 절감] LLM 대상 고르기: 통계에 쓰이는 후기 → 확인 필요 후기 → 나머지 순, 자격증 상한 (DB 없이) */
class JdbcLlmExtractionRepositoryTest {

    static Candidate c(long id, long cert, int tier) {
        return new Candidate(new RejudgeTarget(id, "https://example.com/" + id, cert, "X", null), tier);
    }

    static List<Long> ids(List<RejudgeTarget> out) {
        return out.stream().map(RejudgeTarget::reviewId).toList();
    }

    @Test
    void 통계에_쓰이는_후기는_자격증_상한과_상관없이_고른다() {
        // 자격증 1 은 이미 상한(2건)을 다 썼다
        List<RejudgeTarget> out = JdbcLlmExtractionRepository.pick(List.of(
                c(1, 1, STATS), c(2, 1, STATS), c(3, 1, NEEDS_CHECK), c(4, 1, OTHER)), Map.of(1L, 2), 2, 100);
        assertThat(ids(out)).containsExactly(1L, 2L);
    }

    @Test
    void 상한_안에서는_확인_필요_후기를_나머지보다_먼저_고른다() {
        List<RejudgeTarget> out = JdbcLlmExtractionRepository.pick(List.of(
                c(1, 1, OTHER), c(2, 1, NEEDS_CHECK), c(3, 1, OTHER), c(4, 1, NEEDS_CHECK)), Map.of(1L, 1), 3, 100);
        assertThat(ids(out)).containsExactly(2L, 4L);
    }

    @Test
    void 건수_제한이_있으면_자격증을_번갈아_고른다() {
        List<RejudgeTarget> out = JdbcLlmExtractionRepository.pick(List.of(
                c(1, 1, NEEDS_CHECK), c(2, 1, NEEDS_CHECK), c(3, 1, NEEDS_CHECK),
                c(4, 2, NEEDS_CHECK), c(5, 2, NEEDS_CHECK)), Map.of(), 10, 4);
        assertThat(ids(out)).containsExactly(1L, 4L, 2L, 5L);
    }

    @Test
    void 처리_순서는_자격증끼리_묶되_자격증_안_순서는_유지한다() {
        List<RejudgeTarget> grouped = JdbcLlmExtractionRepository.groupByCert(List.of(
                c(1, 2, STATS).target(), c(2, 1, STATS).target(), c(3, 2, OTHER).target(), c(4, 1, OTHER).target()));
        // 같은 자격증(같은 스키마·과목 목록)이 이어지면 프롬프트 캐시가 잘 맞는다
        assertThat(ids(grouped)).containsExactly(2L, 4L, 1L, 3L);
    }

    @Test
    void 통계용_후기도_건수_제한은_지킨다() {
        List<RejudgeTarget> out = JdbcLlmExtractionRepository.pick(List.of(
                c(1, 1, STATS), c(2, 2, STATS), c(3, 1, STATS)), Map.of(), 10, 2);
        assertThat(ids(out)).containsExactly(1L, 2L);
    }
}
