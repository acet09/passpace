package com.passpace.controller;

import com.passpace.crawler.RecoveryReporter;
import com.passpace.crawler.ReviewUrlLedger;
import com.passpace.crawler.SourceRegistry;
import com.passpace.dto.collect.CollectDtos.CollectResult;
import com.passpace.dto.collect.CollectDtos.RecoveryReport;
import com.passpace.dto.collect.CollectDtos.ResetReport;
import com.passpace.dto.collect.ManualScheduleResult;
import com.passpace.repository.DbStatusChecker;
import com.passpace.repository.JdbcAdminResultQuery;
import com.passpace.repository.JdbcCollectDataQuery;
import com.passpace.service.CertInfoCollectService;
import com.passpace.service.ManualCertDataService;
import com.passpace.service.DataqScheduleCollectService;
import com.passpace.service.ExamCollectService;
import com.passpace.service.NaverSearchReviewCollectService;
import com.passpace.service.ReviewCollectService;
import com.passpace.service.ReviewRejudgeService;
import com.passpace.service.ReviewUpdatePipeline;
import com.passpace.service.SqldScheduleCollectService;
import com.passpace.service.StudyReferenceAggregator;
import com.passpace.service.SubjectMentionBackfillService;
import com.passpace.util.ResponseUtil;
import io.swagger.v3.oas.annotations.Operation;
import io.swagger.v3.oas.annotations.tags.Tag;
import org.springframework.http.ResponseEntity;
import org.springframework.web.bind.annotation.GetMapping;
import org.springframework.web.bind.annotation.PathVariable;
import org.springframework.web.bind.annotation.PostMapping;
import org.springframework.web.bind.annotation.RequestMapping;
import org.springframework.web.bind.annotation.RequestParam;
import org.springframework.web.bind.annotation.RestController;

import java.util.ArrayList;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;
import java.util.function.Supplier;

/**
 * [용성] 관리자 수집 API  /admin/collect/**
 *
 * [12-03] 주소 정리: 예전에는 동작 하나에 주소 하나(40개)였다. 같은 종류끼리 묶어 6개로 줄였다.
 *
 *   ① GET  /admin/collect/overview/{part}       현황: home · all · db · summary · by-cert · recovery · rejudge-targets
 *   ② GET  /admin/collect/data/reviews          수집 후기 목록 (필터 · 정렬 · 쪽 나누기)
 *   ③ GET  /admin/collect/sources               수집 범위 보기
 *   ④ POST /admin/collect/sources/{action}      수집 범위 바꾸기: keyword · urls · inspect · remove
 *   ⑤ GET  /admin/collect/jobs/{job}            작업 상태: reviews · naver · rejudge · subject-backfill · reset
 *   ⑥ POST /admin/collect/jobs/{job}/{action}   작업 실행: 아래 표
 *
 *   job              action                     하는 일
 *   reviews          start / cancel             후기 크롤링 시작 · 중단
 *   reviews          discover / preview         후보 탐색 · 글 1개 미리보기 (저장 안 함)
 *   naver            start / cancel             네이버 검색 API 수집 시작 · 중단
 *   rejudge          start / cancel             저장된 후기 본문 재판정 시작 · 중단
 *   subject-backfill start / auto / stop        과목 언급 채우기 1회 · 끝까지 자동 · 자동 멈춤
 *   reset            start                      크롤링 후기 초기화 (confirm=초기화)
 *   reference        start                      참고 학습시간 재집계
 *   sync             start                      시험일정 + 자격증 정보 수집 (target)
 *
 * ※ 화면은 앱(passpace-app-full)의 관리자 화면이 아래 API 를 부른다. (웹 관리자 화면은 12-06 삭제)
 * ※ [JWT] SecurityConfig 의 .requestMatchers("/admin/**").hasRole("ADMIN") 한 줄이 막는다.
 *         → 토큰 없음 401, USER 토큰 403, ADMIN 토큰만 통과 (Controller 안에는 검사 코드가 없다)
 * ※ 응답은 모두 ResponseUtil.SUCCESS(...) → {"status":"SUCCESS","code":200,"data":...}
 *   data 의 모양은 주소를 합치기 전과 같다 (서비스가 돌려주는 값을 그대로 담는다).
 * ※ 모르는 job · action · part 는 IllegalArgumentException → 400 INVALID_REQUEST (GlobalExceptionHandler)
 */
@Tag(name = "관리자 수집", description = "수집 현황 조회, 수집 범위 관리, 수집 작업 실행 (ADMIN 전용)")
@RestController
@RequestMapping("/admin/collect")
public class CollectAdminController {

    private final ExamCollectService examCollectService;
    private final ReviewCollectService reviewCollectService;
    private final StudyReferenceAggregator referenceAggregator;
    private final SqldScheduleCollectService sqldScheduleCollectService;
    private final RecoveryReporter recoveryReporter;
    private final ReviewUrlLedger ledger;
    private final DbStatusChecker dbStatusChecker;
    private final SourceRegistry sourceRegistry;
    private final NaverSearchReviewCollectService naverCollectService;
    private final DataqScheduleCollectService dataqScheduleCollectService;
    private final JdbcCollectDataQuery collectDataQuery;
    private final SubjectMentionBackfillService subjectBackfill;
    private final ReviewRejudgeService rejudgeService;
    private final CertInfoCollectService certInfoCollectService;
    private final ManualCertDataService manualCertData;
    private ReviewUpdatePipeline updatePipeline;   // [용성 · 12-06] 후기 업데이트 묶음
    private JdbcAdminResultQuery resultQuery;      // [용성 · 12-06] 관리자 결과 탭 (LLM 정제 결과 · 참고 학습시간)

    @org.springframework.beans.factory.annotation.Autowired
    void setUpdatePipeline(ReviewUpdatePipeline updatePipeline) {
        this.updatePipeline = updatePipeline;
    }

    @org.springframework.beans.factory.annotation.Autowired
    void setResultQuery(JdbcAdminResultQuery resultQuery) {
        this.resultQuery = resultQuery;
    }

    public CollectAdminController(ExamCollectService examCollectService, ReviewCollectService reviewCollectService,
                                  StudyReferenceAggregator referenceAggregator,
                                  SqldScheduleCollectService sqldScheduleCollectService,
                                  RecoveryReporter recoveryReporter, ReviewUrlLedger ledger,
                                  DbStatusChecker dbStatusChecker, SourceRegistry sourceRegistry,
                                  NaverSearchReviewCollectService naverCollectService,
                                  DataqScheduleCollectService dataqScheduleCollectService,
                                  JdbcCollectDataQuery collectDataQuery,
                                  SubjectMentionBackfillService subjectBackfill,
                                  ReviewRejudgeService rejudgeService,
                                  CertInfoCollectService certInfoCollectService,
                                  ManualCertDataService manualCertData) {
        this.examCollectService = examCollectService;
        this.reviewCollectService = reviewCollectService;
        this.referenceAggregator = referenceAggregator;
        this.sqldScheduleCollectService = sqldScheduleCollectService;
        this.recoveryReporter = recoveryReporter;
        this.ledger = ledger;
        this.dbStatusChecker = dbStatusChecker;
        this.sourceRegistry = sourceRegistry;
        this.naverCollectService = naverCollectService;
        this.dataqScheduleCollectService = dataqScheduleCollectService;
        this.collectDataQuery = collectDataQuery;
        this.subjectBackfill = subjectBackfill;
        this.rejudgeService = rejudgeService;
        this.certInfoCollectService = certInfoCollectService;
        this.manualCertData = manualCertData;
    }

    // =====================================================================
    // ① 현황
    // =====================================================================

    /**
     * 수집 현황 (읽기 전용). part 하나를 고르면 그 부분만(예전 주소와 같은 모양) 돌려준다.
     *   db              DB 연결 성공/실패 + 테이블별 행 수 + 빈 테이블            (예전 /db-status)
     *   summary         출처별 · 자격증별 × 상태(VALID·PENDING·EXCLUDED) 건수     (예전 /data/summary)
     *   by-cert         이번(또는 마지막) 실행 기준 자격증별 건수: 크롤링 / 네이버  (예전 /status/by-cert)
     *   recovery        복구율 리포트: 초기화 직전 기록 ↔ 지금 DB                  (예전 /reviews/recovery-report)
     *   rejudge-targets 재판정 대상 수 {"NAVER_BLOG": n, "NO_TIME": n}             (예전 /rejudge/targets)
     *   all             위 다섯 가지를 한 번에 (키: db, summary, byCert, recovery, rejudgeTargets)
     *   home            [12-04] 관리자 홈 화면이 한 번에 받는 묶음: db, summary, jobs(작업 4종 상태),
     *                   rejudgeTargets, validByCert(자격증별 유효 합격 후기), recentRuns(최근 실행 기록),
     *                   [12-05] certificates(자격증 코드·이름 [{code, name}], 앱의 자격증 필터가 쓴다)
     *   llm             [12-06] LLM 정제 결과: available, enabled, remaining(남은 대상), runLimit(한 번 실행 최대),
     *                   results(결과별 건수), inputTokens, outputTokens, lastProcessedAt, byCert(자격증별 팁·난이도 수)
     *                   certId 를 주면 그 자격증의 과목별 공부 팁 (과목당 최대 20개)
     *   reference       [12-06] 저장된 참고 학습시간 (다시 계산하지 않음. 다시 계산은 POST /jobs/reference/start)
     */
    @Operation(summary = "수집 현황",
            description = "part = home | all | db | summary | by-cert | recovery | rejudge-targets | llm(certId) | reference")
    @GetMapping("/overview/{part}")
    public ResponseEntity<?> overview(@PathVariable String part, @RequestParam(required = false) Long certId) {
        return ResponseUtil.SUCCESS(switch (part) {
            case "db" -> dbStatusChecker.check();
            case "summary" -> collectDataQuery.summary();
            case "by-cert" -> byCert();
            case "recovery" -> recovery();
            case "rejudge-targets" -> rejudgeService.targetCounts();   // 네트워크 요청 없음, DB 만 센다
            case "home" -> home();
            case "llm" -> certId != null ? resultQuery.llmTips(certId, 20) : llmOverview();
            case "reference" -> resultQuery.reference();
            case "all" -> {
                Map<String, Object> all = new LinkedHashMap<>();
                all.put("db", dbStatusChecker.check());
                all.put("summary", collectDataQuery.summary());
                all.put("byCert", byCert());
                all.put("recovery", recovery());
                all.put("rejudgeTargets", rejudgeService.targetCounts());
                yield all;
            }
            default -> throw unknown("part", part, "home, all, db, summary, by-cert, recovery, rejudge-targets, llm, reference");
        });
    }

    /** [12-04] 관리자 홈 한 화면에 필요한 값을 한 번에 (요청 4번 → 1번). 모두 DB·메모리 조회이며 바깥 사이트를 부르지 않는다 */
    private Map<String, Object> home() {
        Map<String, Object> jobs = new LinkedHashMap<>();
        jobs.put("reviews", reviewCollectService.jobStatus());
        jobs.put("naver", naverCollectService.status());
        jobs.put("rejudge", rejudgeService.status());
        jobs.put("subjectBackfill", subjectBackfill.status());
        Map<String, Object> m = new LinkedHashMap<>();
        m.put("db", dbStatusChecker.check());
        m.put("summary", collectDataQuery.summary());
        m.put("jobs", jobs);
        m.put("rejudgeTargets", rejudgeService.targetCounts());
        m.put("validByCert", collectDataQuery.validByCert());
        m.put("recentRuns", collectDataQuery.recentRuns());
        m.put("certificates", collectDataQuery.certificates());
        return m;
    }

    /** [12-06] 정제 탭·결과 탭: 저장된 LLM 결과 + 지금 서버에서 LLM 을 쓸 수 있는지 · 남은 대상 · 한 번 실행 최대 건수 */
    private Map<String, Object> llmOverview() {
        Map<String, Object> m = new LinkedHashMap<>(resultQuery.llmSummary());
        m.put("enabled", rejudgeService.llmEnabled());
        m.put("remaining", Boolean.TRUE.equals(m.get("available")) ? rejudgeService.llmRemaining() : 0);
        m.put("runLimit", updatePipeline.llmRunLimit());
        return m;
    }

    private Map<String, Object> byCert() {
        Map<String, Object> m = new LinkedHashMap<>();
        m.put("crawl", reviewCollectService.certCountStatus());
        m.put("naver", naverCollectService.certCountStatus());
        return m;
    }

    private Map<String, Object> recovery() {
        RecoveryReport r = recoveryReporter.report();
        Map<String, Object> m = new LinkedHashMap<>();
        m.put("report", r);
        m.put("ledgerFile", ledger.ledgerPath().toString());
        m.put("ledgerUrls", ledger.size());
        m.put("ledgerEverSaved", ledger.everSaved().size());
        return m;
    }

    // =====================================================================
    // ② 수집 후기 목록
    // =====================================================================

    /** [11-14] 수집 후기 목록 (출처·자격증·상태·검색어 필터, 열 정렬, 한 쪽 10~200건) */
    @Operation(summary = "수집 후기 목록", description = "출처·자격증·상태·검색어로 거르고 열 기준으로 정렬한다. 한 쪽 10~200건.")
    @GetMapping("/data/reviews")
    public ResponseEntity<?> dataReviews(@RequestParam(value = "source", defaultValue = "ALL") String source,
                                         @RequestParam(value = "cert", defaultValue = "ALL") String cert,
                                         @RequestParam(value = "status", defaultValue = "ALL") String status,
                                         @RequestParam(value = "q", defaultValue = "") String keyword,
                                         @RequestParam(value = "sort", defaultValue = "id") String sort,
                                         @RequestParam(value = "dir", defaultValue = "desc") String dir,
                                         @RequestParam(value = "page", defaultValue = "0") int page,
                                         @RequestParam(value = "size", defaultValue = "50") int size) {
        return ResponseUtil.SUCCESS(collectDataQuery.reviews(source, cert, status, keyword, sort, dir, page, size));
    }

    // =====================================================================
    // ③ ④ 수집 범위(기준점)
    // =====================================================================

    /** 지금 수집 범위: 목록 주소 전체 + 글 주소 수(목록은 앞 300개만) + 파일 위치 */
    @Operation(summary = "수집 범위 보기", description = "목록 주소, 티스토리·네이버 검색어, 직접 지정한 글 주소와 저장 파일 위치.")
    @GetMapping("/sources")
    public ResponseEntity<?> sources() {
        Map<String, Object> m = new LinkedHashMap<>();
        var seeds = sourceRegistry.seeds();
        m.put("listings", sourceRegistry.listings());
        m.put("tistoryKeywords", sourceRegistry.tistoryKeywords().stream().map(k -> SourceRegistry.TISTORY_SEARCH + k).toList());
        m.put("naverKeywords", sourceRegistry.naverKeywords().stream().map(k -> SourceRegistry.NAVER_SEARCH + k).toList());
        m.put("seedCount", seeds.size());
        m.put("seeds", seeds);
        m.put("listingFile", sourceRegistry.listingPath().toString());
        m.put("seedFile", sourceRegistry.seedPath().toString());
        return ResponseUtil.SUCCESS(m);
    }

    /**
     * 수집 범위 바꾸기.
     *   keyword  검색어 추가. site = velog | tistory | naver, keyword = 검색어   (예전 /sources/{site}-keyword)
     *   urls     주소 여러 줄 추가. text = 글 주소 / velog 태그·검색 화면 / 티스토리 RSS
     *   inspect  목록 주소 1개를 열어 찾은 후기 글 보기. url (저장 안 함)
     *   remove   주소 1개 삭제. url (네이버 검색어는 https://search.naver.com/search.naver?query=검색어)
     */
    @Operation(summary = "수집 범위 바꾸기",
            description = "action = keyword(site, keyword) | urls(text) | inspect(url) | remove(url)")
    @PostMapping("/sources/{action}")
    public ResponseEntity<?> changeSources(@PathVariable String action, @RequestParam Map<String, String> p) {
        return ResponseUtil.SUCCESS(switch (action) {
            case "keyword" -> {
                String keyword = required(p, "keyword");
                yield switch (required(p, "site").toLowerCase()) {
                    case "velog" -> sourceRegistry.addVelogKeyword(keyword);
                    case "tistory" -> sourceRegistry.addTistoryKeyword(keyword);
                    case "naver" -> sourceRegistry.addNaverKeyword(keyword);
                    default -> throw unknown("site", p.get("site"), "velog, tistory, naver");
                };
            }
            case "urls" -> sourceRegistry.addUrls(required(p, "text"));
            case "inspect" -> reviewCollectService.inspectListing(required(p, "url"));
            case "remove" -> {
                String url = required(p, "url");
                yield Map.of("removed", sourceRegistry.remove(url), "url", url);
            }
            default -> throw unknown("action", action, "keyword, urls, inspect, remove");
        });
    }

    // =====================================================================
    // ⑤ ⑥ 수집 작업
    // =====================================================================

    /**
     * 작업 상태 (화면이 3초마다 조회).
     *   reviews          후기 크롤링 진행 상황                                   (예전 /reviews/status)
     *   naver            네이버 수집 진행 상황 + 오늘 사용량 + 최근 뉴스           (예전 /naver/status)
     *   rejudge          재판정 진행 상황                                        (예전 /rejudge/status)
     *   subject-backfill 과목 언급 채우기 남은 양·진행 상황                       (예전 /reviews/subject-backfill/status)
     *   reset            크롤링 후기 초기화 미리보기 (삭제 예정 건수만, 지우지 않음) (예전 GET /reviews/reset)
     */
    @Operation(summary = "수집 작업 상태",
            description = "job = reviews | naver | rejudge | subject-backfill | reset | update")
    @GetMapping("/jobs/{job}")
    public ResponseEntity<?> jobStatus(@PathVariable String job) {
        return ResponseUtil.SUCCESS(switch (job) {
            case "reviews" -> reviewCollectService.jobStatus();
            case "naver" -> naverCollectService.status();
            case "rejudge" -> rejudgeService.status();
            case "subject-backfill" -> subjectBackfill.status();
            case "reset" -> reviewCollectService.resetCrawledReviews(false);
            case "update" -> updatePipeline.status();   // [용성 · 12-06] 후기 업데이트 단계별 진행
            default -> throw unknown("job", job, "reviews, naver, rejudge, subject-backfill, reset, update");
        });
    }

    /**
     * 작업 실행. job 과 action 의 조합은 클래스 설명의 표와 같다. 값은 폼(또는 쿼리)으로 보낸다.
     *   reviews/start           limit(기본 100, 10~1000) · site(ALL/VELOG/TISTORY) · mode(NEW) · rss · tsearch
     *   reviews/preview         url
     *   rejudge/start           mode(NAVER_BLOG / NO_TIME) · limit(기본 20)
     *   subject-backfill/start  limit(기본 30)
     *   reset/start             confirm = "초기화" 를 정확히 넣어야 삭제한다
     *   update/start            scope = collect | refine | all(기본) · llm = false 면 LLM 정제 건너뜀
     *   sync/start              target = ALL(기본) | MANUAL | EXAM | SQLD | DATAQ | CERT_INFO
     */
    @Operation(summary = "수집 작업 실행",
            description = "reviews: start·cancel·discover·preview / naver: start·cancel / rejudge: start·cancel / "
                    + "subject-backfill: start·auto·stop / reset: start / reference: start / sync: start / update: start(scope=collect|refine|all, llm=false)·cancel")
    @PostMapping("/jobs/{job}/{action}")
    public ResponseEntity<?> runJob(@PathVariable String job, @PathVariable String action,
                                    @RequestParam Map<String, String> p) {
        return ResponseUtil.SUCCESS(switch (job + "/" + action) {
            // 후기 크롤링 (목록·피드 자동 탐색 + 직접 지정 URL). 끝나면 참고 학습시간 자동 집계
            case "reviews/start" -> reviewCollectService.startCollect(intOf(p, "limit", 100),
                    p.getOrDefault("site", "ALL"), p.getOrDefault("mode", "NEW"),
                    boolOf(p, "rss"), boolOf(p, "tsearch"));
            case "reviews/cancel" -> reviewCollectService.cancelCollect();          // 처리 중인 글까지만
            case "reviews/discover" -> reviewCollectService.discover();             // 탐색만, 저장 안 함
            case "reviews/preview" -> reviewCollectService.preview(required(p, "url")); // 글 1개 추출·검사, 저장 안 함
            // [11-14] 네이버 검색 API (크롤링 실행 중이면 거절, 키가 없으면 "키 없음")
            case "naver/start" -> naverCollectService.start();
            case "naver/cancel" -> naverCollectService.cancel();
            // [11-23] 저장한 후기 본문 재판정
            case "rejudge/start" -> rejudgeService.start(p.getOrDefault("mode", "NAVER_BLOG"), intOf(p, "limit", 20));
            case "rejudge/cancel" -> rejudgeService.cancel();
            // [11-16] 과목 언급(REVIEW_SUBJECT_MENTIONS) 채우기. PASS_REVIEWS 는 바꾸지 않음
            case "subject-backfill/start" -> subjectBackfill.run(intOf(p, "limit", 30));
            case "subject-backfill/auto" -> Map.of("message", subjectBackfill.startAuto());   // 뒤에서 200건씩 반복
            case "subject-backfill/stop" -> Map.of("message", subjectBackfill.stopAuto());
            // 크롤링 후기 초기화
            case "reset/start" -> reset(p.getOrDefault("confirm", ""));
            // 참고 학습시간(STUDY_REFERENCE_STATS) 재집계: 실측 표본 10건 이상이면 잠정값 대신 쓰인다
            case "reference/start" -> referenceAggregator.refreshAll();
            // [12-03] 시험일정 + 자격증 정보
            case "sync/start" -> sync(p.getOrDefault("target", "ALL"));
            // [용성 · 12-06] 후기 업데이트: 찾기 → 네이버 → 본문 판정 → LLM 정제(켜진 서버만) → 과목 정리 → 집계
            //   scope = collect(①② 수집) | refine(③~⑥ 정리) | all(기본, 6단계). llm=false 면 ④ LLM 정제를 건너뜀
            case "update/start" -> updatePipeline.start(p.getOrDefault("scope", ReviewUpdatePipeline.SCOPE_ALL),
                    !"false".equalsIgnoreCase(p.get("llm")));
            case "update/cancel" -> updatePipeline.cancel();
            default -> throw unknown("job/action", job + "/" + action,
                    "reviews/start·cancel·discover·preview, naver/start·cancel, rejudge/start·cancel, "
                            + "subject-backfill/start·auto·stop, reset/start, reference/start, sync/start, update/start·cancel");
        });
    }

    /** 크롤링 후기 초기화 실행: confirm 에 "초기화" 를 정확히 넣어야 실행 */
    private ResetReport reset(String confirm) {
        if (!"초기화".equals(confirm.strip())) {
            ResetReport preview = reviewCollectService.resetCrawledReviews(false);
            return new ResetReport(false, preview.velog(), preview.tistory(), "확인 문구가 맞지 않아 삭제하지 않았습니다.");
        }
        return reviewCollectService.resetCrawledReviews(true);
    }

    /**
     * [12-03] 시험일정 + 자격증 정보 수집을 한 번에 실행한다.
     * target = ALL(기본) | MANUAL | EXAM | SQLD | DATAQ | CERT_INFO
     *  - ALL: 수기 자료 파일 → 정보처리기사 일정 → SQLD·ADsP 일정 → 자격증 정보 순서로 실행.
     *  - [12-05] MANUAL: collect-data/manual/certs.json 을 다시 읽는다 (수집한 값이 있는 칸·회차는 그대로 둔다).
     *         dataq(2순위 출처)는 SQLD·ADsP 일정이 SUCCESS 가 아닐 때만 이어서 실행한다.
     *  - 하나만 다시 돌릴 때는 target 에 그 이름을 준다.
     * 한 단계가 실패해도 나머지는 계속하고, 단계별 결과를 steps 에 담아 돌려준다.
     * 단계의 ok 는 예외가 없고 결과의 status 가 FAILED 가 아닐 때 true (자격증 정보는 "실패" 줄이 없을 때).
     */
    private Map<String, Object> sync(String target) {
        String t = target.trim().toUpperCase();
        if (!List.of("ALL", "MANUAL", "EXAM", "SQLD", "DATAQ", "CERT_INFO").contains(t)) {
            throw unknown("target", target, "ALL, MANUAL, EXAM, SQLD, DATAQ, CERT_INFO");
        }
        boolean all = t.equals("ALL");
        List<Map<String, Object>> steps = new ArrayList<>();
        if (all || t.equals("MANUAL")) {
            steps.add(syncStep("MANUAL", "수기 자료 파일", manualCertData::apply));
        }
        if (all || t.equals("EXAM")) {
            steps.add(syncStep("EXAM", "정보처리기사 일정", examCollectService::collectExamSchedule));
        }
        boolean sqldOk = true;
        if (all || t.equals("SQLD")) {
            Map<String, Object> step = syncStep("SQLD", "SQLD·ADsP 일정", sqldScheduleCollectService::collect);
            steps.add(step);
            sqldOk = Boolean.TRUE.equals(step.get("ok"))
                    && step.get("result") instanceof CollectResult r && "SUCCESS".equals(r.status());
        }
        if (t.equals("DATAQ") || (all && !sqldOk)) {
            steps.add(syncStep("DATAQ", "dataq 일정 (2순위 출처)", dataqScheduleCollectService::collect));
        }
        if (all || t.equals("CERT_INFO")) {
            steps.add(syncStep("CERT_INFO", "자격증 정보·합격률",
                    () -> Map.of("lines", certInfoCollectService.collect())));
        }
        Map<String, Object> out = new LinkedHashMap<>();
        out.put("failedSteps", steps.stream().filter(m -> !Boolean.TRUE.equals(m.get("ok"))).count());
        out.put("steps", steps);
        return out;
    }

    /** 통합 수집의 한 단계: 예외가 나도 다음 단계로 넘어가도록 여기서 잡는다 */
    private Map<String, Object> syncStep(String key, String name, Supplier<Object> job) {
        Map<String, Object> m = new LinkedHashMap<>();
        m.put("step", key);
        m.put("name", name);
        try {
            Object result = job.get();
            m.put("result", result);
            // 수집 서비스는 실패해도 예외 대신 status = FAILED 를 돌려주므로 그 값을 본다
            boolean failed = (result instanceof CollectResult c && "FAILED".equals(c.status()))
                    || (result instanceof ManualScheduleResult r && "FAILED".equals(r.status()));
            if (result instanceof Map<?, ?> map && map.get("lines") instanceof List<?> lines) {
                long failedLines = lines.stream().filter(x -> String.valueOf(x).startsWith("실패")).count();
                m.put("failedLines", failedLines);
                failed = failedLines > 0;
            }
            m.put("ok", !failed);
        } catch (Exception e) {
            m.put("ok", false);
            m.put("error", e.getMessage() == null ? e.getClass().getSimpleName() : e.getMessage());
        }
        return m;
    }

    // ---------------- 값 읽기 도우미 ----------------

    private static String required(Map<String, String> p, String name) {
        String v = p.get(name);
        if (v == null || v.isBlank()) {
            throw new IllegalArgumentException(name + " 값이 필요합니다.");
        }
        return v;
    }

    private static int intOf(Map<String, String> p, String name, int defaultValue) {
        String v = p.get(name);
        if (v == null || v.isBlank()) {
            return defaultValue;
        }
        try {
            return Integer.parseInt(v.trim());
        } catch (NumberFormatException e) {
            throw new IllegalArgumentException(name + " 은 정수여야 합니다: " + v);
        }
    }

    private static boolean boolOf(Map<String, String> p, String name) {
        return List.of("true", "on", "yes", "1").contains(p.getOrDefault(name, "false").trim().toLowerCase());
    }

    private static IllegalArgumentException unknown(String what, String value, String allowed) {
        return new IllegalArgumentException(what + " 값이 올바르지 않습니다: " + value + " (가능한 값: " + allowed + ")");
    }
}
