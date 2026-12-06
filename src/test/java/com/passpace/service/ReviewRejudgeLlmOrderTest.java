package com.passpace.service;

import com.passpace.repository.PassReviewRepository.RejudgeTarget;
import org.junit.jupiter.api.Test;

import java.util.List;

import static org.assertj.core.api.Assertions.assertThat;

/** [용성 · 12-06 비용 절감] LLM 대상: 카페 거르기 → 건수 자르기(우선순위 유지) → 자격증끼리 묶기 순서 */
class ReviewRejudgeLlmOrderTest {

    static RejudgeTarget t(long id, long cert, String url) {
        return new RejudgeTarget(id, url, cert, "X", null);
    }

    static final String BLOG = "https://blog.naver.com/a/1";
    static final String CAFE = "https://cafe.naver.com/b/2";

    @Test
    void 자르기는_우선순위대로_하고_묶기는_그다음에_한다() {
        // 우선순위 순서(통계용 → 확인 필요 → 나머지): 자격증 2 의 통계용 후기가 자격증 1 의 나머지보다 앞선다
        List<RejudgeTarget> picked = List.of(t(1, 1, BLOG), t(2, 2, BLOG), t(3, 1, BLOG), t(4, 1, BLOG));
        assertThat(ReviewRejudgeService.llmOrder(picked, true, 2)).extracting(RejudgeTarget::reviewId)
                .containsExactly(1L, 2L);
        assertThat(ReviewRejudgeService.llmOrder(picked, true, 3)).extracting(RejudgeTarget::reviewId)
                .containsExactly(1L, 3L, 2L);
    }

    @Test
    void 카페_쿠키가_없으면_카페_글을_빼고_센다() {
        List<RejudgeTarget> picked = List.of(t(1, 1, CAFE), t(2, 2, BLOG), t(3, 1, BLOG));
        assertThat(ReviewRejudgeService.llmOrder(picked, false, 2)).extracting(RejudgeTarget::reviewId)
                .containsExactly(3L, 2L);
    }
}
