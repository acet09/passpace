package com.passpace.service;

import com.passpace.client.NaverCafeClient;
import com.passpace.collect.llm.JdbcLlmExtractionRepository;
import com.passpace.collect.llm.LlmReviewRefiner;
import com.passpace.client.ReviewPageFetcher;
import com.passpace.constant.ExamType;
import com.passpace.crawler.AuthorHasher;
import com.passpace.crawler.NaverBlogPageParser;
import com.passpace.crawler.PostPageParser.PostPage;
import com.passpace.crawler.ReviewSite;
import com.passpace.crawler.ReviewUrlLedger;
import com.passpace.domain.ExtractedReview;
import com.passpace.dto.collect.CollectDtos.CollectJobStatus;
import com.passpace.dto.collect.CollectDtos.FetchedPage;
import com.passpace.dto.collect.CollectDtos.QualityResult;
import com.passpace.error.exception.CollectException;
import com.passpace.repository.ExamRoundRepository;
import com.passpace.repository.JdbcReviewSubjectMentionRepository;
import com.passpace.repository.PassReviewRepository;
import com.passpace.repository.PassReviewRepository.RejudgeTarget;
import com.passpace.service.ReviewQualityChecker.PageContext;
import org.jsoup.Jsoup;
import org.slf4j.Logger;
import org.slf4j.LoggerFactory;
import org.springframework.beans.factory.annotation.Autowired;
import org.springframework.beans.factory.annotation.Value;
import org.springframework.stereotype.Service;

import java.time.Duration;
import java.time.Instant;
import java.time.LocalDate;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;
import java.util.Optional;
import java.util.concurrent.ConcurrentHashMap;
import java.util.concurrent.CopyOnWriteArrayList;
import java.util.concurrent.atomic.AtomicInteger;
import java.util.concurrent.atomic.AtomicReference;

/**
 * [용성·11-23] 이미 저장한 후기의 본문을 다시 읽어 같은 행을 다시 판정한다 (테이블 구조 변경 없음, 새 행 추가 없음).
 *
 *  - NAVER_BLOG : 네이버 검색 API 로 모은 블로그 후기는 제목·요약문만 있어 VALID 가 될 수 없었다.
 *                 모바일 글 주소(m.blog.naver.com)에서 본문을 읽어 추출·검사를 다시 한다.
 *                 작성일이 3년보다 오래된 글은 요청하지 않는다 (어차피 통계에서 제외).
 *  - NAVER_CAFE : 네이버 카페 요약문 후기. 가입한 카페(passpace.collect.naver.cafe-clubs)의 글만, 프로젝트 계정 로그인 쿠키로 본문을 읽는다
 *                 (NaverCafeClient). 권한 없는 글(등업 필요 등)은 건너뛰고, 연달아 계속 권한이 없으면 멈춘다 (쿠키 만료 의심)
 *  - NO_TIME    : 티스토리·velog 크롤링 후기 중 "시간 정보 없음"으로 제외된 글을 보강된 시간 규칙(11-23)으로 다시 판정한다.
 *  - LLM_REFINE : [12-06] VALID 후기를 자격증마다 최대 passpace.collect.llm.per-cert-cap 건 골라, 규칙 추출 위에
 *                 LLM(Haiku, 근거가 틀리면 같은 모델에 한 번 더) 값을 Java 검증 후 덮는다. 전공·과목 난이도·과목별 시간이 보강된다.
 *                 키가 없거나 꺼져 있으면 시작하지 않는다. 처리 기록은 REVIEW_LLM_EXTRACTIONS (db/03_llm_extraction.sql).
 *
 * 판정 규칙은 크롤링 영역(ReviewCollectServiceImpl.analyze)과 같다: 추출 → SQLD·ADsP 필기 고정 → 공식 시험일 대조 → 품질 검사.
 * 크롤링·네이버 검색과 동시에 돌지 않는다 (CollectRunGuard 의 네이버 표시를 함께 쓴다).
 * 403·429(접근 제한)를 받으면 즉시 멈춘다. 처리한 행은 사유가 바뀌므로 다음 실행에서 다시 고르지 않는다 → 멈춘 곳부터 이어서 실행된다.
 * 끝나면 참고 학습시간을 다시 집계한다.
 */
@Service
public class ReviewRejudgeService {

    private static final Logger log = LoggerFactory.getLogger(ReviewRejudgeService.class);
    public static final String NAVER_BLOG = "NAVER_BLOG";
    public static final String NO_TIME = "NO_TIME";
    public static final String NAVER_CAFE = "NAVER_CAFE";
    public static final String LLM_REFINE = "LLM_REFINE";
    /** LLM 호출이 연달아 이만큼 실패하면 멈춘다 (키·크레딧·요청 한도 문제) */
    private static final int MAX_CONSECUTIVE_LLM_FAIL = 5;
    /** 한 카페에서 권한 없음이 연달아 이만큼 나면 그 카페는 이번 실행에서 건너뛴다 (등업 전). 모든 카페가 막히면 멈춘다 (쿠키 만료 의심) */
    private static final int MAX_CONSECUTIVE_DENIED = 15;
    /** 네트워크 오류가 연달아 이만큼 나면 멈춘다 (PC 인터넷이 끊긴 경우) */
    private static final int MAX_CONSECUTIVE_FAIL = 20;
    /** 본문이 이보다 짧으면 읽기 실패로 보고 행을 바꾸지 않는다 */
    private static final int MIN_BODY_CHARS = 30;

    private final ReviewPageFetcher fetcher;
    private final NaverCafeClient cafeClient;
    private final ReviewExtractor extractor;
    private final ReviewQualityChecker qualityChecker;
    private final PassReviewRepository reviewRepository;
    private final ExamRoundRepository examRoundRepository;
    private final AuthorHasher authorHasher;
    private final ReviewCollectService crawlService;
    private final CollectRunGuard runGuard;
    private final StudyReferenceAggregator referenceAggregator;
    private final ReviewUrlLedger ledger;
    private final int maxChars;
    private final SubjectStudyExtractor subjectExtractor = new SubjectStudyExtractor();
    private JdbcReviewSubjectMentionRepository subjectMentions;
    private LlmReviewRefiner llmRefiner;
    private JdbcLlmExtractionRepository llmRepository;
    private int llmPerCertCap = 150;
    /** [12-07] LLM 정제를 동시에 몇 건 처리할지 (기본 1 = 하나씩) */
    @Value("${passpace.collect.llm.workers:1}")
    private int llmWorkers = 1;

    private final AtomicReference<Run> current = new AtomicReference<>();

    @Autowired(required = false)
    void setSubjectMentions(JdbcReviewSubjectMentionRepository subjectMentions) {
        this.subjectMentions = subjectMentions;
    }

    /** [12-06] LLM 보정 (용성 수집용 키·모델. 동건 상담용 ClaudeClient 와 별개) */
    @Autowired(required = false)
    void setLlm(LlmReviewRefiner llmRefiner, JdbcLlmExtractionRepository llmRepository,
                @Value("${passpace.collect.llm.per-cert-cap:150}") int perCertCap) {
        this.llmRefiner = llmRefiner;
        this.llmRepository = llmRepository;
        this.llmPerCertCap = perCertCap;
    }

    public ReviewRejudgeService(ReviewPageFetcher fetcher, NaverCafeClient cafeClient, ReviewExtractor extractor, ReviewQualityChecker qualityChecker,
                                PassReviewRepository reviewRepository, ExamRoundRepository examRoundRepository,
                                AuthorHasher authorHasher, ReviewCollectService crawlService, CollectRunGuard runGuard,
                                StudyReferenceAggregator referenceAggregator, ReviewUrlLedger ledger,
                                @Value("${passpace.collect.review-max-chars}") int maxChars) {
        this.fetcher = fetcher;
        this.cafeClient = cafeClient;
        this.extractor = extractor;
        this.qualityChecker = qualityChecker;
        this.reviewRepository = reviewRepository;
        this.examRoundRepository = examRoundRepository;
        this.authorHasher = authorHasher;
        this.crawlService = crawlService;
        this.runGuard = runGuard;
        this.referenceAggregator = referenceAggregator;
        this.ledger = ledger;
        this.maxChars = maxChars;
    }

    // =====================================================================
    // 시작 · 상태 · 중단 · 대상 수
    // =====================================================================

    /** 재판정 대상 수 (네트워크 요청 없음). 시작 전에 규모를 보는 용도 */
    public Map<String, Integer> targetCounts() {
        Map<String, Integer> m = new LinkedHashMap<>();
        m.put(NAVER_BLOG, rejudgeTargets(NAVER_BLOG, Integer.MAX_VALUE).size());
        m.put(NAVER_CAFE, cafeTargets(Integer.MAX_VALUE).size());
        m.put(NO_TIME, rejudgeTargets(NO_TIME, Integer.MAX_VALUE).size());
        if (llmRepository != null) m.put(LLM_REFINE, llmTargets(Integer.MAX_VALUE).size());
        return m;
    }

    /** [12-06 관리자 정제 탭] LLM 정제를 쓸 수 있는 서버인가 (enabled + 키) */
    public boolean llmEnabled() {
        return llmRefiner != null && llmRefiner.isAvailable();
    }

    /** [12-06 관리자 정제 탭] 아직 LLM 정제를 안 한 대상 수 (targetCounts 의 LLM_REFINE 과 같은 값, 네트워크 요청 없음) */
    public int llmRemaining() {
        return llmTargets(Integer.MAX_VALUE).size();
    }

    /**
     * 카페 대상: 가입한 카페(cafe-clubs) 글만, 카페를 번갈아 가며 limit 건.
     * (한 카페 글이 앞에 몰리면 시험 실행이 그 카페만 보게 되고, 등업 전 카페 때문에 다른 카페가 밀린다)
     */
    private List<RejudgeTarget> cafeTargets(int limit) {
        List<String> clubs = cafeClient.clubs();
        Map<String, java.util.ArrayDeque<RejudgeTarget>> byClub = new LinkedHashMap<>();
        for (String c : clubs) byClub.put(c, new java.util.ArrayDeque<>());
        for (RejudgeTarget t : rejudgeTargets(NAVER_CAFE, Integer.MAX_VALUE)) {
            String c = clubOf(t.url());
            if (c != null && byClub.containsKey(c)) byClub.get(c).add(t);     // 합격 언급 글이 먼저인 순서 유지
        }
        List<RejudgeTarget> out = new java.util.ArrayList<>();
        int max = Math.max(1, limit);
        boolean added = true;
        while (out.size() < max && added) {
            added = false;
            for (java.util.ArrayDeque<RejudgeTarget> q : byClub.values()) {
                if (out.size() >= max) break;
                RejudgeTarget t = q.poll();
                if (t != null) {
                    out.add(t);
                    added = true;
                }
            }
        }
        return out;
    }

    /** [12-07] 수집 대상 제한(CollectFocus)이 켜져 있으면 그 자격증 후기만 남긴다 */
    private static List<RejudgeTarget> focus(List<RejudgeTarget> all) {
        if (!com.passpace.crawler.CollectFocus.active()) return all;
        return all.stream().filter(t -> com.passpace.crawler.CollectFocus.allowsCode(t.certCode())).toList();
    }

    /** 재판정 대상. 제한이 켜져 있으면 전체에서 거른 뒤 limit 건 (거르기 전에 자르면 다른 자격증만 뽑힐 수 있다) */
    private List<RejudgeTarget> rejudgeTargets(String mode, int limit) {
        if (!com.passpace.crawler.CollectFocus.active()) return reviewRepository.listForRejudge(mode, threeYearsAgo(), limit);
        return focus(reviewRepository.listForRejudge(mode, threeYearsAgo(), Integer.MAX_VALUE)).stream().limit(limit).toList();
    }

    /** [12-06] LLM 보정 대상. 카페 글은 로그인 쿠키가 있을 때만 */
    private List<RejudgeTarget> llmTargets(int limit) {
        if (llmRepository == null) return List.of();
        return llmOrder(focus(llmRepository.targets(llmPerCertCap, Integer.MAX_VALUE)), cafeClient.hasCookie(), limit);
    }

    /** [12-06 비용 절감] 우선순위 순서 그대로 카페 거르기 → 건수 자르기 → 자격증끼리 묶기 (묶기를 먼저 하면 앞 번호 자격증만 뽑힌다) */
    static List<RejudgeTarget> llmOrder(List<RejudgeTarget> picked, boolean cafe, int limit) {
        return JdbcLlmExtractionRepository.groupByCert(picked.stream()
                .filter(t -> cafe || !isCafe(t.url()))
                .limit(Math.max(1, limit))
                .toList());
    }

    private static boolean isCafe(String url) {
        return url != null && url.contains("cafe.naver.com");
    }

    /**
     * @param mode  NAVER_BLOG / NO_TIME
     * @param limit 이번 실행에서 처리할 최대 건수 (시험 실행은 20 정도)
     */
    public synchronized CollectJobStatus start(String mode, int limit) {
        Run cur = current.get();
        if (cur != null && "RUNNING".equals(cur.state)) return cur.status();
        if (!NAVER_BLOG.equals(mode) && !NAVER_CAFE.equals(mode) && !NO_TIME.equals(mode) && !LLM_REFINE.equals(mode)) {
            return Run.message("IDLE", mode, "mode 는 NAVER_BLOG, NAVER_CAFE, NO_TIME, LLM_REFINE 중 하나입니다.");
        }
        if (LLM_REFINE.equals(mode)) {
            if (llmRefiner == null || !llmRefiner.isAvailable()) {
                return Run.message("IDLE", mode, "후기 LLM 추출이 꺼져 있거나 키가 없습니다. application-local.yml 의"
                        + " passpace.collect.llm.enabled: true 와 api-key 를 넣고 서버를 다시 켜세요.");
            }
            if (llmRepository == null || !llmRepository.tableExists()) {
                return Run.message("IDLE", mode, "REVIEW_LLM_EXTRACTIONS 테이블이 없습니다. db/03_llm_extraction.sql 을 먼저 실행하세요.");
            }
        }
        if (NAVER_CAFE.equals(mode) && !cafeClient.hasCookie()) {
            return Run.message("IDLE", mode, "카페 로그인 쿠키가 없습니다. application-local.yml 의 passpace.collect.naver.cafe-cookie 에"
                    + " \"NID_AUT=…; NID_SES=…\" 를 넣고 서버를 다시 켜세요.");
        }
        if ("RUNNING".equals(crawlService.jobStatus().state())) {
            return Run.message("IDLE", mode, "크롤링 영역이 실행 중이라 시작하지 않았습니다. 끝난 뒤 다시 누르세요.");
        }
        if (!runGuard.beginNaver()) {
            return Run.message("IDLE", mode, "네이버 검색 수집(또는 다른 재판정)이 실행 중이라 시작하지 않았습니다.");
        }
        List<RejudgeTarget> targets;
        try {
            targets = NAVER_CAFE.equals(mode) ? cafeTargets(limit)
                    : LLM_REFINE.equals(mode) ? llmTargets(limit)
                    : rejudgeTargets(mode, Math.max(1, limit));
        } catch (RuntimeException e) {
            runGuard.endNaver();
            throw e;
        }
        Run run = new Run(mode, targets);
        current.set(run);
        Thread t = new Thread(() -> {
            String state = "DONE";
            try {
                state = execute(run);
            } catch (Exception e) {
                state = "STOPPED";
                run.stopReason = "예상하지 못한 오류: " + e.getMessage();
                log.warn("재판정 실행 오류", e);
            } finally {
                try {
                    if (run.updated.get() > 0) {
                        referenceAggregator.refreshAll();
                        run.notes.add("참고 학습시간 자동 집계 완료");
                    }
                } catch (Exception e) {
                    run.notes.add("참고 학습시간 자동 집계 실패: " + e.getMessage());
                }
                run.finish(state);
                runGuard.endNaver();
            }
        }, "review-rejudge-job");
        t.setDaemon(true);
        t.start();
        return run.status();
    }

    public CollectJobStatus status() {
        Run run = current.get();
        return run == null ? Run.message("IDLE", null, "이번 서버 실행 중 재판정을 한 적이 없습니다.") : run.status();
    }

    public CollectJobStatus cancel() {
        Run run = current.get();
        if (run != null && "RUNNING".equals(run.state)) run.cancelled = true;
        return status();
    }

    // =====================================================================
    // 실행
    // =====================================================================

    /** [12-07] 한 번 실행 동안 여러 작업 스레드가 같이 쓰는 값 (LLM 정제 동시 처리용) */
    private static final class Ctx {
        final boolean llmMode;
        final int maxLlmFail;
        final AtomicInteger consecutiveFail = new AtomicInteger();
        final AtomicInteger consecutiveLlmFail = new AtomicInteger();
        final Map<String, Integer> deniedInRow = new ConcurrentHashMap<>();       // 카페별 연속 권한 없음
        final java.util.Set<String> blockedClubs = ConcurrentHashMap.newKeySet();
        final java.util.Set<String> cooledSites = ConcurrentHashMap.newKeySet();   // [12-07] LLM 정제 중 쉬는 사이트
        volatile boolean stop;

        Ctx(boolean llmMode, int workers) {
            this.llmMode = llmMode;
            // 동시에 여러 건을 물으면 한도 초과가 한꺼번에 나올 수 있어, 멈추는 기준을 작업 수만큼 늘린다
            this.maxLlmFail = Math.max(MAX_CONSECUTIVE_LLM_FAIL, workers * 3);
        }
    }

    private String execute(Run run) {
        boolean llmMode = LLM_REFINE.equals(run.mode);
        // [12-07] LLM 정제만 여러 건을 동시에 처리한다 (passpace.collect.llm.workers, 기본 1 = 예전처럼 하나씩).
        //  같은 사이트 본문 요청은 ReviewPageFetcher·NaverCafeClient 가 잠금으로 하나씩, 간격을 지켜 보낸다 → 사이트 부담은 그대로
        int workers = llmMode ? Math.max(1, Math.min(llmWorkers, 16)) : 1;
        Ctx ctx = new Ctx(llmMode, workers);
        if (workers == 1) {
            for (RejudgeTarget target : run.targets) {
                if (run.cancelled || ctx.stop) break;
                processOne(run, target, ctx);
            }
        } else {
            java.util.Queue<RejudgeTarget> queue = new java.util.concurrent.ConcurrentLinkedQueue<>(run.targets);
            java.util.concurrent.ExecutorService pool = java.util.concurrent.Executors.newFixedThreadPool(workers, r -> {
                Thread th = new Thread(r, "review-llm-worker");
                th.setDaemon(true);
                return th;
            });
            for (int i = 0; i < workers; i++) {
                pool.submit(() -> {
                    RejudgeTarget target;
                    while (!run.cancelled && !ctx.stop && (target = queue.poll()) != null) {
                        processOne(run, target, ctx);
                    }
                });
            }
            pool.shutdown();
            try {
                while (!pool.awaitTermination(1, java.util.concurrent.TimeUnit.SECONDS)) {
                    // 작업이 끝날 때까지 기다린다 (중단·멈춤은 작업 스레드가 다음 글로 넘어갈 때 본다)
                }
            } catch (InterruptedException e) {
                Thread.currentThread().interrupt();
                ctx.stop = true;
                pool.shutdownNow();
            }
            run.notes.add("LLM 정제 동시 처리 " + workers + "건");
        }
        return finishState(run);
    }

    /** 후기 1건 처리. 실행을 멈춰야 하면 ctx.stop 을 켠다 */
    private void processOne(Run run, RejudgeTarget target, Ctx ctx) {
        String club = NAVER_CAFE.equals(run.mode) ? clubOf(target.url()) : null;
        if (club != null && ctx.blockedClubs.contains(club)) {
            run.clubSkipped.incrementAndGet();          // 등업 전 카페 → 요청하지 않고 다음 실행으로 미룸
            run.processed.incrementAndGet();
            return;
        }
        run.phase = run.processed.get() + 1 + "/" + run.targets.size();
        try {
            Judged j = switch (run.mode) {
                case NAVER_BLOG -> judgeNaver(target);
                case NAVER_CAFE -> judgeCafe(target);
                case LLM_REFINE -> judgeForLlm(target);
                default -> judgeCrawled(target);
            };
            ctx.consecutiveFail.set(0);
            if (club != null) ctx.deniedInRow.put(club, 0);
            if (j == null) {
                run.bodyMissing.incrementAndGet();
                ledger.record(target.url(), siteName(run.mode, target.url()), "REJUDGE:NO_BODY");
                if (ctx.llmMode) llmRepository.record(target.reviewId(), "NO_BODY", null, false, null, 0, 0, 0, null);
                return;
            }
            LlmReviewRefiner.Outcome llm = j.llm();
            boolean llmUsed = llm != null && llm.used();
            if (ctx.llmMode && !llmUsed && llm != null && llm.failReason() != null
                    && !llm.failReason().startsWith("LLM 응답 형식")) {
                // 키·크레딧·한도 문제 → 이 후기는 바꾸지 않고 다음 실행에서 다시 본다
                run.failed.incrementAndGet();
                if (ctx.consecutiveLlmFail.incrementAndGet() >= ctx.maxLlmFail) {
                    run.stopReason = "LLM 호출이 연속 " + ctx.maxLlmFail + "번 실패: " + llm.failReason();
                    ctx.stop = true;
                    return;
                }
                return;
            }
            ctx.consecutiveLlmFail.set(0);
            reviewRepository.updateFromBody(target.reviewId(), j.postedAt(), j.review(), j.quality());
            if (llmUsed && subjectMentions != null) {
                llmRepository.clearMentions(target.reviewId());     // LLM 값으로 다시 채운다
            }
            if (subjectMentions != null && !j.subjects().isEmpty()) {
                subjectMentions.saveForReview(target.reviewId(), target.certificationId(), j.subjects());
            }
            if (ctx.llmMode && llm != null) {
                String result = !llmUsed ? "FALLBACK"
                        : Boolean.FALSE.equals(llm.personalReview()) ? "NOT_REVIEW" : "APPLIED";
                llmRepository.record(target.reviewId(), result, llm.model(), llm.rechecked(), llm.personalReview(),
                        llm.inputTokens(), llm.outputTokens(), llm.issues().size(),
                        llmUsed ? String.join(" / ", llm.issues()) : llm.failReason(),
                        llmUsed && llm.extras() != null ? llm.extras().toJson() : null);
                run.llmInputTokens.addAndGet(llm.inputTokens());
                run.llmOutputTokens.addAndGet(llm.outputTokens());
                if (llm.rechecked()) run.llmRechecked.incrementAndGet();
                run.byLlmResult.computeIfAbsent(result, k -> new AtomicInteger()).incrementAndGet();
            }
            run.updated.incrementAndGet();
            run.byStatus.computeIfAbsent(j.quality().reviewStatus(), k -> new AtomicInteger()).incrementAndGet();
            ledger.record(target.url(), siteName(run.mode, target.url()), "REJUDGE:" + j.quality().reviewStatus());
        } catch (CollectException e) {
            if ("CAFE_DENIED".equals(e.getFailType())) {
                // 등업이 필요하거나 삭제된 글 → 건너뜀 (행은 그대로)
                run.denied.incrementAndGet();
                ledger.record(target.url(), siteName(run.mode, target.url()), "REJUDGE:DENIED");
                if (run.firstDenied == null) run.firstDenied = e.getMessage();
                if (club != null && ctx.deniedInRow.merge(club, 1, Integer::sum) >= MAX_CONSECUTIVE_DENIED) {
                    ctx.blockedClubs.add(club);
                    run.notes.add(club + ": 연속 " + MAX_CONSECUTIVE_DENIED + "건 권한 없음 → 이번 실행에서 건너뜀 (등업 후 다시 실행)");
                    if (ctx.blockedClubs.containsAll(cafeClient.clubs())) {
                        run.stopReason = "모든 카페에서 연속 권한 없음 → 쿠키 만료·차단을 확인하세요. 예: " + e.getMessage();
                        ctx.stop = true;
                        return;
                    }
                }
                return;
            }
            String type = e.getFailType();
            if (ctx.llmMode && "HTTP_403".equals(type)) {
                // [12-07 용성] LLM 정제에서 글 1개가 403(접근 금지)이면 그 글만 본문 없음으로 기록하고 넘어간다.
                //  예전에는 실행 전체가 멈춰 같은 글에서 매번 중단됐다. 429·COOLDOWN(사이트 전체 제한)은 그대로 멈춘다
                run.bodyMissing.incrementAndGet();
                ledger.record(target.url(), siteName(run.mode, target.url()), "REJUDGE_FAIL:" + type);
                llmRepository.record(target.reviewId(), "NO_BODY", null, false, null, 0, 0, 0, "본문 접근 금지(403)");
                log.info("LLM 정제 건너뜀(403) {}", target.url());
                return;
            }
            if (ctx.llmMode && ("HTTP_429".equals(type) || "COOLDOWN".equals(type))) {
                // [12-07 용성] LLM 정제에서 한 사이트가 쉬는 중(429·대기)이면 그 사이트 글은 기록 없이 건너뛰고
                //  (다음 실행에서 다시 본다) 다른 사이트 글은 계속 처리한다. 예전에는 실행 전체가 멈췄다
                run.clubSkipped.incrementAndGet();
                if (ctx.cooledSites.add(siteName(run.mode, target.url()))) {
                    log.warn("LLM 정제: {} 쉬는 중 → 이번 실행에서 이 사이트 글은 건너뜀: {}", siteName(run.mode, target.url()), e.getMessage());
                }
                return;
            }
            run.failed.incrementAndGet();
            ledger.record(target.url(), siteName(run.mode, target.url()), "REJUDGE_FAIL:" + type);
            if ("HTTP_403".equals(type) || "HTTP_429".equals(type) || "COOLDOWN".equals(type)) {
                log.warn("재판정 중단 {}: {}", target.url(), e.getMessage());
                run.stopReason = e.getMessage();
                ctx.stop = true;
                return;
            }
            if (ctx.consecutiveFail.incrementAndGet() >= MAX_CONSECUTIVE_FAIL) {
                run.stopReason = "연속 " + MAX_CONSECUTIVE_FAIL + "건 실패 (인터넷 연결 확인): " + e.getMessage();
                ctx.stop = true;
                return;
            }
            log.info("재판정 건너뜀 {}: {}", target.url(), e.getMessage());
        } catch (Exception e) {
            run.failed.incrementAndGet();
            log.warn("재판정 실패 {}: {}", target.url(), e.getMessage());
        } finally {
            run.processed.incrementAndGet();
        }
    }

    private String finishState(Run run) {
        run.phase = null;
        if (NAVER_CAFE.equals(run.mode)) {
            run.notes.add("카페 본문 경로: " + (cafeClient.lastRoute() == null ? "없음" : cafeClient.lastRoute()));
            if (run.firstDenied != null) run.notes.add("권한 없음 첫 사례: " + run.firstDenied);
        }
        if (run.stopReason != null) return "STOPPED";
        if (run.cancelled) return "CANCELLED";
        return "DONE";
    }

    /** 판정 결과 (본문 원문 없음). llm 은 LLM_REFINE 모드에서만 채운다 */
    record Judged(LocalDate postedAt, ExtractedReview review, QualityResult quality,
                  List<SubjectStudyExtractor.Mention> subjects, LlmReviewRefiner.Outcome llm) {
        Judged(LocalDate postedAt, ExtractedReview review, QualityResult quality,
               List<SubjectStudyExtractor.Mention> subjects) {
            this(postedAt, review, quality, subjects, null);
        }
    }

    /** [12-06] LLM 보정: 주소로 사이트를 골라 본문을 읽고, 규칙 추출 + LLM 보정으로 판정한다 */
    Judged judgeForLlm(RejudgeTarget t) {
        if (isCafe(t.url())) return judgeCafe(t, true);
        if (t.url() != null && t.url().contains("blog.naver.com")) return judgeNaver(t, true);
        return judgeCrawled(t, true);
    }

    /** 네이버 블로그: 모바일 주소에서 본문을 읽는다. 본문 영역을 못 찾으면 null (행을 바꾸지 않음) */
    Judged judgeNaver(RejudgeTarget t) {
        return judgeNaver(t, false);
    }

    Judged judgeNaver(RejudgeTarget t, boolean useLlm) {
        String mobile = NaverBlogPageParser.mobileUrl(t.url());
        if (mobile == null) return null;
        String html = fetcher.fetchListing(mobile);
        PostPage page = NaverBlogPageParser.parse(Jsoup.parse(html, mobile), LocalDate.now(), maxChars);
        if (page.text().length() < MIN_BODY_CHARS) return null;
        LocalDate postedAt = t.postedAt() != null ? t.postedAt() : page.postedAt();
        return judge(t, page.title(), page.text(), postedAt, page.noReprint(), useLlm);
    }

    /** 네이버 카페: 로그인 쿠키로 글 API 의 본문을 읽는다. 권한이 없으면 CollectException("CAFE_DENIED") */
    Judged judgeCafe(RejudgeTarget t) {
        return judgeCafe(t, false);
    }

    Judged judgeCafe(RejudgeTarget t, boolean useLlm) {
        NaverCafeClient.CafeArticle a = cafeClient.fetch(t.url());
        String text = a.text().length() > maxChars ? a.text().substring(0, maxChars) : a.text();
        if (text.length() < MIN_BODY_CHARS) return null;
        LocalDate postedAt = a.postedAt() != null ? a.postedAt() : t.postedAt();
        return judge(t, a.title(), text, postedAt, NaverBlogPageParser.noReprint(a.text()), useLlm);
    }

    /** 티스토리·velog: 크롤링 영역과 같은 방식으로 글을 읽는다 */
    Judged judgeCrawled(RejudgeTarget t) {
        return judgeCrawled(t, false);
    }

    Judged judgeCrawled(RejudgeTarget t, boolean useLlm) {
        Optional<ReviewSite> site = ReviewSite.of(t.url());
        if (site.isEmpty()) return null;
        FetchedPage page = fetcher.fetchPost(t.url(), site.get(), authorHasher);
        if (page.text() == null || page.text().length() < MIN_BODY_CHARS) return null;
        LocalDate postedAt = page.postedAt() != null ? page.postedAt() : t.postedAt();
        return judge(t, page.title(), page.text(), postedAt, page.noReprint(), useLlm);
    }

    /** 크롤링 영역(ReviewCollectServiceImpl.analyze)과 같은 판정. 자격증은 저장된 행의 값을 그대로 쓴다 */
    Judged judge(RejudgeTarget t, String title, String text, LocalDate postedAt, boolean noReprint) {
        return judge(t, title, text, postedAt, noReprint, false);
    }

    Judged judge(RejudgeTarget t, String title, String text, LocalDate postedAt, boolean noReprint, boolean useLlm) {
        text = CertificateDetector.textFor(t.certCode(), title, text);   // [11-26] 수집과 같은 구간 판정
        ExtractedReview review = extractor.extract(title, text);
        List<SubjectStudyExtractor.Mention> subjects = noReprint ? List.of()
                : subjectExtractor.extract((title == null ? "" : title) + "\n" + text, review.dailyMinutes(), review.totalHours());
        LlmReviewRefiner.Outcome llm = null;
        if (useLlm && !noReprint && llmRefiner != null && llmRepository != null) {
            // [12-06] 규칙 추출 위에 검증을 통과한 LLM 값만 덮는다
            llm = llmRefiner.refine(llmRepository.certName(t.certificationId()),
                    llmRepository.subjectNames(t.certificationId()), title, text, review, subjects);
            review = llm.review();
            subjects = llm.mentions();
        }
        review = CertificateDetector.adjustExamType(t.certCode(), review, title, text);
        LocalDate officialDate = null;
        if (review.examYear() != null && review.roundNo() != null && review.examType() != null) {
            officialDate = examRoundRepository
                    .find(t.certificationId(), review.examYear(), review.roundNo(), review.examType().name())
                    .map(ExamRoundRepository.StoredRound::examStart).orElse(null);
        }
        QualityResult quality = qualityChecker.check(review, text,
                new PageContext(postedAt, LocalDate.now(), noReprint, officialDate));
        if (llm != null && llm.used() && Boolean.FALSE.equals(llm.personalReview())) {
            quality = new QualityResult("EXCLUDED", "LLM 판정: 본인 응시 후기가 아님 (공부법 안내·광고·정리 글)");
        }
        if (noReprint) {
            review = new ExtractedReview(null, null, null, null, null, null, null, null, null, null, false, null);
        }
        return new Judged(postedAt, review, quality, subjects, llm);
    }

    private static String siteName(String mode, String url) {
        if (NAVER_BLOG.equals(mode)) return "NAVER_BLOG";
        if (NAVER_CAFE.equals(mode)) return "NAVER_CAFE";
        if (LLM_REFINE.equals(mode)) {
            if (isCafe(url)) return "NAVER_CAFE";
            if (url != null && url.contains("blog.naver.com")) return "NAVER_BLOG";
        }
        return ReviewSite.of(url).map(Enum::name).orElse("OTHER");
    }

    private static String clubOf(String url) {
        String[] p = NaverCafeClient.parseUrl(url);
        return p == null ? null : p[0];
    }

    private static LocalDate threeYearsAgo() {
        return LocalDate.now().minusYears(ReviewQualityChecker.MAX_AGE_YEARS);
    }

    // =====================================================================
    // 실행 1회 상태
    // =====================================================================

    private static final class Run {
        final String mode;
        final List<RejudgeTarget> targets;
        final Instant startedAt = Instant.now();
        final AtomicInteger processed = new AtomicInteger(), updated = new AtomicInteger(),
                bodyMissing = new AtomicInteger(), failed = new AtomicInteger(), denied = new AtomicInteger(),
                clubSkipped = new AtomicInteger();
        volatile String firstDenied;
        final Map<String, AtomicInteger> byStatus = new ConcurrentHashMap<>();
        final Map<String, AtomicInteger> byLlmResult = new ConcurrentHashMap<>();
        final java.util.concurrent.atomic.AtomicLong llmInputTokens = new java.util.concurrent.atomic.AtomicLong(),
                llmOutputTokens = new java.util.concurrent.atomic.AtomicLong();
        final AtomicInteger llmRechecked = new AtomicInteger();
        final List<String> notes = new CopyOnWriteArrayList<>();
        volatile String state = "RUNNING";
        volatile String phase;
        volatile boolean cancelled;
        volatile String stopReason;
        volatile Instant finishedAt;

        Run(String mode, List<RejudgeTarget> targets) {
            this.mode = mode;
            this.targets = targets;
        }

        void finish(String s) {
            finishedAt = Instant.now();
            state = s;
        }

        CollectJobStatus status() {
            Map<String, String> m = new LinkedHashMap<>();
            for (String s : List.of("VALID", "PENDING", "EXCLUDED")) {
                m.put(s, String.valueOf(byStatus.getOrDefault(s, new AtomicInteger()).get()));
            }
            m.put("본문 없음", String.valueOf(bodyMissing.get()));
            if (NAVER_CAFE.equals(mode)) {
                m.put("권한 없음", String.valueOf(denied.get()));
                m.put("등업 전 카페라 미룸", String.valueOf(clubSkipped.get()));
            }
            if (LLM_REFINE.equals(mode)) {
                for (String r : List.of("APPLIED", "NOT_REVIEW", "FALLBACK")) {
                    m.put("LLM " + r, String.valueOf(byLlmResult.getOrDefault(r, new AtomicInteger()).get()));
                }
                m.put("다시 물음", String.valueOf(llmRechecked.get()));
                m.put("입력 토큰", String.valueOf(llmInputTokens.get()));
                m.put("출력 토큰", String.valueOf(llmOutputTokens.get()));
            }
            Instant end = finishedAt == null ? Instant.now() : finishedAt;
            StringBuilder msg = new StringBuilder();
            if (stopReason != null) msg.append("중단: ").append(stopReason).append(" ");
            if (cancelled) msg.append("관리자가 중단했습니다. ");
            if (!notes.isEmpty()) msg.append("| ").append(String.join(" / ", notes));
            return new CollectJobStatus(state, mode, targets.size(), targets.size(), processed.get(), updated.get(),
                    byStatus.getOrDefault("VALID", new AtomicInteger()).get(), bodyMissing.get(), failed.get(), 0, m,
                    startedAt.toString(), Duration.between(startedAt, end).toSeconds(), msg.toString().strip(),
                    "REJUDGE", failed.get(), finishedAt == null ? phase : null);
        }

        static CollectJobStatus message(String state, String mode, String message) {
            return new CollectJobStatus(state, mode, 0, 0, 0, 0, 0, 0, 0, 0, Map.of(), null, 0, message, "REJUDGE", 0, null);
        }
    }
}
