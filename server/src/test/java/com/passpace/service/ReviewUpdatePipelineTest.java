package com.passpace.service;

import com.passpace.service.ReviewUpdatePipeline.Step;
import com.passpace.service.ReviewUpdatePipeline.StepStart;
import org.junit.jupiter.api.Test;

import java.util.ArrayList;
import java.util.List;
import java.util.concurrent.atomic.AtomicBoolean;
import java.util.concurrent.atomic.AtomicInteger;

import static org.assertj.core.api.Assertions.assertThat;

/** [용성 · 12-06] 후기 업데이트 단계 순서·건너뜀·실패·중단 (가짜 단계, DB·네트워크 없음) */
class ReviewUpdatePipelineTest {

    static void waitEnd(ReviewUpdatePipeline p) throws InterruptedException {
        for (int i = 0; i < 300 && "RUNNING".equals(p.status().state()); i++) Thread.sleep(10);
    }

    @Test
    void 단계를_순서대로_실행하고_건너뜀과_실패도_다음으로_넘어간다() throws Exception {
        List<String> order = new ArrayList<>();
        AtomicInteger polls = new AtomicInteger();
        var p = new ReviewUpdatePipeline(List.of(
                new Step("a", "뒤에서 도는 단계", () -> { order.add("a"); return new StepStart("RUNNING", "시작"); },
                        () -> polls.incrementAndGet() < 3, () -> { }),
                new Step("b", "건너뛰는 단계", () -> { order.add("b"); return new StepStart("SKIPPED", "LLM 꺼짐"); },
                        () -> false, () -> { }),
                new Step("c", "실패하는 단계", () -> { order.add("c"); throw new IllegalStateException("오류"); },
                        () -> false, () -> { }),
                new Step("d", "바로 끝나는 단계", () -> { order.add("d"); return new StepStart("DONE", "3줄 집계"); },
                        () -> false, () -> { })), 1);
        p.start();
        waitEnd(p);
        var s = p.status();
        assertThat(order).containsExactly("a", "b", "c", "d");
        assertThat(s.state()).isEqualTo("DONE");
        assertThat(s.steps()).extracting(ReviewUpdatePipeline.StepView::state)
                .containsExactly("DONE", "SKIPPED", "FAILED", "DONE");
        assertThat(s.steps().get(1).message()).isEqualTo("LLM 꺼짐");
    }

    @Test
    void 중단하면_지금_단계를_멈추고_나머지는_실행하지_않는다() throws Exception {
        AtomicBoolean cancelled = new AtomicBoolean();
        AtomicBoolean secondRan = new AtomicBoolean();
        var p = new ReviewUpdatePipeline(List.of(
                new Step("a", "오래 걸리는 단계", () -> new StepStart("RUNNING", ""),
                        () -> !cancelled.get(), () -> cancelled.set(true)),
                new Step("b", "다음 단계", () -> { secondRan.set(true); return new StepStart("DONE", ""); },
                        () -> false, () -> { })), 1);
        p.start();
        for (int i = 0; i < 100 && p.status().current() == 0; i++) Thread.sleep(5);
        p.cancel();
        waitEnd(p);
        var s = p.status();
        assertThat(cancelled).isTrue();
        assertThat(secondRan).isFalse();
        assertThat(s.state()).isEqualTo("CANCELLED");
        assertThat(s.steps()).extracting(ReviewUpdatePipeline.StepView::state).containsExactly("CANCELLED", "CANCELLED");
    }

    @Test
    void 실행_중에_다시_누르면_새로_시작하지_않는다() throws Exception {
        AtomicInteger starts = new AtomicInteger();
        AtomicBoolean stop = new AtomicBoolean();
        var p = new ReviewUpdatePipeline(List.of(
                new Step("a", "단계", () -> { starts.incrementAndGet(); return new StepStart("RUNNING", ""); },
                        () -> !stop.get(), () -> stop.set(true))), 1);
        p.start();
        for (int i = 0; i < 100 && p.status().current() == 0; i++) Thread.sleep(5);
        p.start();
        stop.set(true);
        waitEnd(p);
        assertThat(starts.get()).isEqualTo(1);
    }

    // ── [용성 · 12-06] 수집 / 정제 범위 나누기 (관리자 화면 3탭) ──

    /** 수집 2단계 + 정제 2단계(그중 하나는 key "llm"). 불린 순서를 order 에 남긴다 */
    static List<Step> fourSteps(List<String> order, AtomicBoolean collectRunning) {
        return List.of(
                new Step("c1", "찾기", ReviewUpdatePipeline.SCOPE_COLLECT,
                        () -> { order.add("c1"); return new StepStart("RUNNING", ""); }, collectRunning::get, () -> collectRunning.set(false)),
                new Step("c2", "네이버", ReviewUpdatePipeline.SCOPE_COLLECT,
                        () -> { order.add("c2"); return new StepStart("DONE", ""); }, () -> false, () -> { }),
                new Step("llm", "LLM 정제", ReviewUpdatePipeline.SCOPE_REFINE,
                        () -> { order.add("llm"); return new StepStart("DONE", ""); }, () -> false, () -> { }),
                new Step("r2", "집계", ReviewUpdatePipeline.SCOPE_REFINE,
                        () -> { order.add("r2"); return new StepStart("DONE", "3줄"); }, () -> false, () -> { }));
    }

    @Test
    void collect_범위는_수집_단계만_돌고_상태에_scope_가_있다() throws Exception {
        List<String> order = new java.util.concurrent.CopyOnWriteArrayList<>();
        var p = new ReviewUpdatePipeline(fourSteps(order, new AtomicBoolean(false)), 1);
        assertThat(p.status().scope()).isNull();
        p.start("collect", true);
        waitEnd(p);
        var s = p.status();
        assertThat(order).containsExactly("c1", "c2");
        assertThat(s.scope()).isEqualTo("collect");
        assertThat(s.total()).isEqualTo(2);
        assertThat(s.steps()).extracting(ReviewUpdatePipeline.StepView::key).containsExactly("c1", "c2");
        assertThat(s.state()).isEqualTo("DONE");
    }

    @Test
    void refine_범위에서_llm_false_면_LLM_단계를_부르지_않고_건너뜀() throws Exception {
        List<String> order = new java.util.concurrent.CopyOnWriteArrayList<>();
        var p = new ReviewUpdatePipeline(fourSteps(order, new AtomicBoolean(false)), 1);
        p.start("refine", false);
        waitEnd(p);
        var s = p.status();
        assertThat(order).containsExactly("r2");
        assertThat(s.scope()).isEqualTo("refine");
        assertThat(s.steps()).extracting(ReviewUpdatePipeline.StepView::state).containsExactly("SKIPPED", "DONE");
        assertThat(s.steps().get(0).message()).isEqualTo("LLM 빼고 실행");
    }

    @Test
    void 실행_중에_다른_scope_를_누르면_시작하지_않는다() throws Exception {
        List<String> order = new java.util.concurrent.CopyOnWriteArrayList<>();
        AtomicBoolean collecting = new AtomicBoolean(true);
        var p = new ReviewUpdatePipeline(fourSteps(order, collecting), 1);
        p.start("collect", true);
        for (int i = 0; i < 100 && p.status().current() == 0; i++) Thread.sleep(5);
        var refused = p.start("refine", true);
        assertThat(refused.state()).isEqualTo("RUNNING");
        assertThat(refused.scope()).isEqualTo("collect");
        assertThat(refused.message()).contains("실행 중");
        collecting.set(false);
        waitEnd(p);
        assertThat(order).doesNotContain("llm", "r2");
        assertThat(p.status().message()).doesNotContain("시작하지 않았습니다");
    }

    @Test
    void 모르는_scope_는_거절한다() {
        var p = new ReviewUpdatePipeline(fourSteps(new ArrayList<>(), new AtomicBoolean(false)), 1);
        org.assertj.core.api.Assertions.assertThatThrownBy(() -> p.start("abc", true))
                .isInstanceOf(IllegalArgumentException.class);
        assertThat(p.status().state()).isEqualTo("IDLE");
    }
}
