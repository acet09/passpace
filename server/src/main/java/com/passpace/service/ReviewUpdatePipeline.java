package com.passpace.service;

import com.passpace.dto.collect.CollectDtos.CollectJobStatus;
import com.passpace.dto.collect.NaverCollectStatus;
import lombok.extern.slf4j.Slf4j;
import org.springframework.beans.factory.annotation.Autowired;
import org.springframework.beans.factory.annotation.Value;
import org.springframework.stereotype.Service;

import java.time.Duration;
import java.time.Instant;
import java.time.LocalDateTime;
import java.util.ArrayList;
import java.util.List;
import java.util.function.BooleanSupplier;
import java.util.function.Supplier;

/**
 * [용성 · 12-06] 관리자 "후기 업데이트" 버튼 하나로 기존 작업을 순서대로 실행한다 (앱 관리자 화면 단순화).
 *
 *   ① 새 후기 찾기(velog·티스토리 크롤링) → ② 네이버 검색 수집 → ③ 본문 판정(네이버 블로그, 규칙)
 *   → ④ LLM 정제(LLM 이 켜진 서버만, 꺼져 있으면 건너뜀) → ⑤ 과목 언급 정리 → ⑥ 참고 학습시간 집계
 *
 * 각 단계는 기존 서비스를 그대로 부른다 (새 판정 규칙 없음). 서버 안에서 돌기 때문에 앱을 닫아도 계속된다.
 * 단계가 실패해도 다음 단계로 넘어가고, 중단을 누르면 지금 단계를 멈추고 끝낸다.
 *
 * [12-06 관리자 3탭] 범위(scope)를 나눠 실행할 수 있다 — 수집 버튼이 유료 LLM 정제를 같이 돌리지 않게.
 *   collect = ①② (수집 탭 "새 후기 찾기") · refine = ③~⑥ (정제 탭 "후기 정리 실행") · all = 전부 (예전 버튼, 기본값)
 *   llm=false 면 ④ LLM 정제를 부르지 않고 건너뜀으로 둔다. 한 번에 하나만 실행한다.
 */
@Slf4j
@Service
public class ReviewUpdatePipeline {

    /** 단계를 시작한 결과: RUNNING(뒤에서 진행 중) · DONE(바로 끝남) · SKIPPED(조건이 안 돼 건너뜀) */
    public record StepStart(String state, String message) {
    }

    public static final String SCOPE_ALL = "all";
    public static final String SCOPE_COLLECT = "collect";
    public static final String SCOPE_REFINE = "refine";
    /** 이 key 의 단계는 llm=false 로 실행하면 부르지 않는다 */
    static final String LLM_STEP = "llm";

    /** 단계 정의: 범위(collect·refine), 시작, 아직 진행 중인가, 멈추기 */
    public record Step(String key, String label, String group, Supplier<StepStart> start, BooleanSupplier running,
                       Runnable cancel) {
        /** 범위를 따로 정하지 않은 단계 (정제 쪽) */
        public Step(String key, String label, Supplier<StepStart> start, BooleanSupplier running, Runnable cancel) {
            this(key, label, SCOPE_REFINE, start, running, cancel);
        }
    }

    /** 화면용 단계 상태: WAIT · RUNNING · DONE · SKIPPED · FAILED · CANCELLED */
    public record StepView(String key, String label, String state, String message) {
    }

    /**
     * 화면용 전체 상태: state = IDLE · RUNNING · DONE · CANCELLED, scope = 마지막 실행 범위(실행 전 null),
     * current = 지금 단계 번호(1부터, 없으면 0), steps = 그 범위의 단계만
     */
    public record UpdateStatus(String state, String scope, int current, int total, List<StepView> steps,
                               String startedAt, long elapsedSeconds, String message) {
    }

    private final List<Step> steps;
    private final long pollMillis;
    private final int llmRunLimit;

    private volatile String state = "IDLE";
    private volatile int current = 0;
    private volatile boolean cancelRequested = false;
    private volatile Instant startedAt;
    private volatile Instant finishedAt;
    private volatile String message = "";
    private volatile String scope;                       // 마지막(또는 지금) 실행 범위, 실행 전 null
    private volatile boolean llmOn = true;
    private final List<Step> active = new ArrayList<>();  // 이번 실행에서 도는 단계 (views 와 같은 순서)
    private final List<StepView> views = new ArrayList<>();
    private Thread worker;

    @Autowired
    public ReviewUpdatePipeline(ReviewCollectService crawl,
                                NaverSearchReviewCollectService naver,
                                ReviewRejudgeService rejudge,
                                SubjectMentionBackfillService backfill,
                                StudyReferenceAggregator aggregator,
                                @Value("${passpace.admin.update.crawl-limit:100}") int crawlLimit,
                                @Value("${passpace.admin.update.rejudge-limit:500}") int rejudgeLimit,
                                @Value("${passpace.admin.update.llm-limit:300}") int llmLimit,
                                @Value("${passpace.admin.update.backfill-limit:200}") int backfillLimit) {
        this(List.of(
                // [12-06] 개별 크롤링 화면과 같게 velog·티스토리만 (12-04 에 뺀 시나공·맞추다는 "ALL" 이면 다시 들어온다),
                //         티스토리 RSS·검색 켬
                new Step("crawl", "새 후기 찾기 (velog·티스토리)", SCOPE_COLLECT,
                        () -> fromJob(crawl.startCollect(crawlLimit, CRAWL_SITES, "NEW", true, true)),
                        () -> isRunning(crawl.jobStatus()), crawl::cancelCollect),
                new Step("naver", "네이버 검색 수집", SCOPE_COLLECT,
                        () -> fromNaver(naver.start()),
                        () -> isRunning(naver.status().job()), naver::cancel),
                new Step("judge", "본문 판정 (네이버 블로그)", SCOPE_REFINE,
                        () -> fromJob(rejudge.start(ReviewRejudgeService.NAVER_BLOG, rejudgeLimit)),
                        () -> isRunning(rejudge.status()), rejudge::cancel),
                new Step(LLM_STEP, "LLM 정제", SCOPE_REFINE,
                        () -> fromJob(rejudge.start(ReviewRejudgeService.LLM_REFINE, llmLimit)),
                        () -> isRunning(rejudge.status()), rejudge::cancel),
                new Step("subjects", "과목 언급 정리", SCOPE_REFINE,
                        () -> new StepStart("DONE", backfill.run(backfillLimit).message()),
                        () -> false, () -> { }),
                new Step("stats", "참고 학습시간 집계", SCOPE_REFINE,
                        () -> new StepStart("DONE", aggregator.refreshAll().size() + "줄 집계"),
                        () -> false, () -> { })
        ), 3000, llmLimit);
    }

    /** ① 새 후기 찾기가 크롤링하는 사이트 */
    static final String CRAWL_SITES = "VELOG,TISTORY";

    /** 테스트용: 단계와 확인 간격을 바꿔 끼운다 */
    public ReviewUpdatePipeline(List<Step> steps, long pollMillis) {
        this(steps, pollMillis, 300);
    }

    private ReviewUpdatePipeline(List<Step> steps, long pollMillis, int llmRunLimit) {
        this.steps = List.copyOf(steps);
        this.pollMillis = pollMillis;
        this.llmRunLimit = llmRunLimit;
        resetViews(SCOPE_ALL);
    }

    /** 한 번 실행에서 LLM 이 보는 최대 건수 (passpace.admin.update.llm-limit) — 정제 확인 창 문구용 */
    public int llmRunLimit() {
        return llmRunLimit;
    }

    static boolean isRunning(CollectJobStatus s) {
        return s != null && "RUNNING".equals(s.state());
    }

    static StepStart fromJob(CollectJobStatus s) {
        if (isRunning(s)) return new StepStart("RUNNING", s.message());
        return new StepStart("SKIPPED", s == null ? "" : s.message());
    }

    static StepStart fromNaver(NaverCollectStatus s) {
        if (s == null) return new StepStart("SKIPPED", "");
        if (!s.keyReady()) return new StepStart("SKIPPED", "네이버 검색 API 키가 없습니다.");
        return fromJob(s.job());
    }

    private static boolean inScope(Step s, String scope) {
        return SCOPE_ALL.equals(scope) || scope.equals(s.group());
    }

    private synchronized void resetViews(String scope) {
        active.clear();
        views.clear();
        for (Step s : steps) {
            if (!inScope(s, scope)) continue;
            active.add(s);
            views.add(new StepView(s.key(), s.label(), "WAIT", ""));
        }
    }

    private synchronized void setView(int i, String st, String msg) {
        Step s = active.get(i);
        views.set(i, new StepView(s.key(), s.label(), st, msg == null ? "" : msg));
    }

    /** 예전 버튼: 6단계 전부, LLM 포함 */
    public UpdateStatus start() {
        return start(SCOPE_ALL, true);
    }

    /**
     * @param scope collect · refine · all
     * @param llm   false 면 LLM 정제 단계를 부르지 않고 건너뜀 (정제 확인 창의 "LLM 빼고 실행")
     */
    public synchronized UpdateStatus start(String scope, boolean llm) {
        if (!SCOPE_ALL.equals(scope) && !SCOPE_COLLECT.equals(scope) && !SCOPE_REFINE.equals(scope)) {
            throw new IllegalArgumentException("scope 는 collect, refine, all 중 하나입니다: " + scope);
        }
        if ("RUNNING".equals(state)) {
            UpdateStatus s = status();
            String what = SCOPE_COLLECT.equals(this.scope) ? "수집이" : SCOPE_REFINE.equals(this.scope) ? "정리가" : "업데이트가";
            return new UpdateStatus(s.state(), s.scope(), s.current(), s.total(), s.steps(), s.startedAt(),
                    s.elapsedSeconds(), "후기 " + what + " 실행 중이라 시작하지 않았습니다.");
        }
        this.scope = scope;
        this.llmOn = llm;
        resetViews(scope);
        cancelRequested = false;
        state = "RUNNING";
        current = 0;
        message = "";
        startedAt = Instant.now();
        finishedAt = null;
        worker = new Thread(this::runAll, "review-update");
        worker.setDaemon(true);
        worker.start();
        return status();
    }

    public synchronized UpdateStatus cancel() {
        if ("RUNNING".equals(state)) {
            cancelRequested = true;
            message = "중단 요청을 받았습니다. 지금 단계를 멈추는 중입니다.";
            int i = current - 1;
            if (i >= 0 && i < active.size()) {
                try {
                    active.get(i).cancel().run();
                } catch (RuntimeException e) {
                    log.warn("후기 업데이트 중단 실패: {}", e.getMessage());
                }
            }
        }
        return status();
    }

    public synchronized UpdateStatus status() {
        Instant end = finishedAt != null ? finishedAt : Instant.now();
        long elapsed = startedAt == null ? 0 : Duration.between(startedAt, end).toSeconds();
        return new UpdateStatus(state, scope, current, views.size(), List.copyOf(views),
                startedAt == null ? null : LocalDateTime.ofInstant(startedAt, java.time.ZoneId.of("Asia/Seoul")).toString(),
                elapsed, message);
    }

    /** 단계를 순서대로 실행한다 (작업 스레드) */
    void runAll() {
        List<Step> run;
        synchronized (this) {
            run = List.copyOf(active);
        }
        for (int i = 0; i < run.size(); i++) {
            if (cancelRequested) {
                for (int j = i; j < run.size(); j++) setView(j, "CANCELLED", "");
                break;
            }
            current = i + 1;
            Step step = run.get(i);
            if (!llmOn && LLM_STEP.equals(step.key())) {
                setView(i, "SKIPPED", "LLM 빼고 실행");
                continue;
            }
            setView(i, "RUNNING", "");
            try {
                StepStart r = step.start().get();
                if ("RUNNING".equals(r.state())) {
                    while (!cancelRequested && step.running().getAsBoolean()) {
                        Thread.sleep(pollMillis);
                    }
                    setView(i, cancelRequested ? "CANCELLED" : "DONE", r.message());
                } else {
                    setView(i, r.state(), r.message());
                }
            } catch (InterruptedException e) {
                Thread.currentThread().interrupt();
                setView(i, "CANCELLED", "");
                cancelRequested = true;
            } catch (RuntimeException e) {
                log.warn("후기 업데이트 {} 단계 실패: {}", step.key(), e.getMessage());
                setView(i, "FAILED", e.getMessage());
            }
        }
        synchronized (this) {
            state = cancelRequested ? "CANCELLED" : "DONE";
            if (!cancelRequested) message = "후기 업데이트를 마쳤습니다.";
            else message = "후기 업데이트를 중단했습니다.";
            finishedAt = Instant.now();
        }
    }
}
