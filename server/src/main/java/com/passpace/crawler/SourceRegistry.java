package com.passpace.crawler;

import org.slf4j.Logger;
import org.slf4j.LoggerFactory;
import org.springframework.beans.factory.annotation.Value;
import org.springframework.core.io.ClassPathResource;
import org.springframework.stereotype.Component;

import java.io.IOException;
import java.net.URI;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.nio.file.Path;
import java.nio.file.Paths;
import java.nio.file.StandardCopyOption;
import java.util.ArrayList;
import java.util.LinkedHashSet;
import java.util.List;
import java.util.Optional;
import java.util.Set;

/**
 * [용성] 수집 범위(기준점) 관리 — 관리자 화면에서 고칠 수 있도록 프로젝트 폴더 파일로 관리한다.
 *
 *  - review_discovery_sources.txt : 목록 주소 (velog 태그·검색 화면, 티스토리 블로그 RSS) → 수집기가 열어서 글을 찾음
 *  - review_seed_urls.txt         : 글 주소 (주로 티스토리) → 그 글 하나를 수집
 *
 * 처음 실행할 때 프로그램 안의 기본 파일(src/main/resources/collect/)을 data-dir 로 복사하고,
 * 기본 velog 검색어를 더한다. 이후에는 data-dir 의 파일만 읽고 쓰며, 서버 재시작 없이 다음 수집부터 반영된다.
 */
@Component
public class SourceRegistry {

    private static final Logger log = LoggerFactory.getLogger(SourceRegistry.class);
    static final String LISTING_FILE = "review_discovery_sources.txt";
    static final String SEED_FILE = "review_seed_urls.txt";
    static final String VELOG_SEARCH = "https://velog.io/search?q=";
    static final String TISTORY_KEYWORD_FILE = "tistory_search_keywords.txt";
    /** 화면·API 에서 티스토리 검색어를 주소 모양으로 다루기 위한 앞부분 (파일에는 검색어만 저장) */
    public static final String TISTORY_SEARCH = "https://www.tistory.com/search?keyword=";

    /** 기본 티스토리 검색어. 하루 공부시간이 자세한 글(직장인·계획·공부시간)을 노리는 검색어 포함 */
    static final List<String> DEFAULT_TISTORY_KEYWORDS = List.of(
            "정처기 실기 합격 후기", "정처기 필기 합격 후기", "정보처리기사 실기 합격", "정보처리기사 필기 합격",
            "정처기 비전공 합격", "정처기 독학 합격", "정처기 직장인 합격", "정처기 하루 공부시간", "정처기 공부 계획",
            "정처기 벼락치기 합격", "정처기 실기 독학", "정처기 필기 일주일", "2026 정처기 실기", "2025 정처기 실기",
            "SQLD 합격 후기", "SQLD 독학 합격", "SQLD 벼락치기",
            // [11-14] 컴활 1급·ADsP
            "컴활 1급 합격 후기", "컴활 1급 필기 합격", "컴활 1급 실기 합격", "컴퓨터활용능력 1급 독학",
            "ADsP 합격 후기", "ADsP 독학 합격", "ADsP 비전공 합격",
            // [11-26] 컴활 2급 ([12-07] 산업안전기사는 IT 아님 → 뺐다)
            "컴활 2급 합격 후기", "컴활 2급 필기 합격", "컴활 2급 실기 합격", "컴퓨터활용능력 2급 독학");

    /** 기본 velog 검색어 (검색어 1개 = 최근 글 약 20개). 연도·회차·필기/실기·전공·공부 방식 조합 */
    static final List<String> DEFAULT_VELOG_KEYWORDS = List.of(
            "정보처리기사 합격", "정보처리기사 필기 후기", "정보처리기사 실기 후기", "정보처리기사 공부 기록", "정보처리기사 취득",
            "정처기 필기 후기", "정처기 실기 후기", "정처기 비전공", "정처기 비전공자 합격", "정처기 독학",
            "정처기 벼락치기", "정처기 2주", "정처기 한달", "정처기 공부법", "정처기 회고", "정처기 합격 회고",
            "정처기 불합격", "정처기 재수", "정처기 취득", "정처기 1회", "정처기 2회", "정처기 3회",
            "정처기 2024", "정처기 2025", "정처기 2026", "2025 정보처리기사", "2026 정보처리기사",
            "SQLD 합격", "SQLD 독학", "SQLD 공부법", "SQLD 비전공", "SQLD 회고", "SQLD 취득",
            "SQLD 벼락치기", "SQLD 2025", "SQLD 2026", "SQL 개발자 후기",
            // [11-14] 컴활 1급·ADsP
            "컴활 1급 합격", "컴활 1급 실기 후기", "컴활 1급 필기 후기", "컴퓨터활용능력 1급",
            "ADsP 합격", "ADsP 후기", "ADsP 독학", "ADsP 2026", "데이터분석 준전문가",
            // [11-26] 컴활 2급 ([12-07] 산업안전기사는 IT 아님 → 뺐다)
            "컴활 2급 합격", "컴활 2급 필기 후기", "컴활 2급 실기 후기", "컴퓨터활용능력 2급");

    /** [11-14] 이번에 새로 넣은 기본 검색어 (이미 파일이 있는 PC 에도 서버 시작 시 한 번만 추가) */
    static final List<String> NEW_VELOG_KEYWORDS_2026_11 = List.of(
            "컴활 1급 합격", "컴활 1급 실기 후기", "컴활 1급 필기 후기", "컴퓨터활용능력 1급",
            "ADsP 합격", "ADsP 후기", "ADsP 독학", "ADsP 2026", "데이터분석 준전문가");
    static final List<String> NEW_TISTORY_KEYWORDS_2026_11 = List.of(
            "컴활 1급 합격 후기", "컴활 1급 필기 합격", "컴활 1급 실기 합격", "컴퓨터활용능력 1급 독학",
            "ADsP 합격 후기", "ADsP 독학 합격", "ADsP 비전공 합격");
    /** 한 번 적용 표시 파일: 있으면 위 새 기본값을 다시 넣지 않는다 (관리자가 지운 검색어가 되살아나지 않게) */
    static final String DEFAULTS_DONE_FILE = ".defaults-2026-11.done";

    /** [11-26] 컴활 2급 기본 검색어 ([12-07] 산업안전기사 뺌) (이미 파일이 있는 PC 에도 서버 시작 시 한 번만 추가) */
    static final List<String> NEW_VELOG_KEYWORDS_2026_11B = List.of(
            "컴활 2급 합격", "컴활 2급 필기 후기", "컴활 2급 실기 후기", "컴퓨터활용능력 2급");
    static final List<String> NEW_TISTORY_KEYWORDS_2026_11B = List.of(
            "컴활 2급 합격 후기", "컴활 2급 필기 합격", "컴활 2급 실기 합격", "컴퓨터활용능력 2급 독학");
    static final List<String> NEW_NAVER_KEYWORDS_2026_11B = List.of(
            "컴활 2급 합격 후기", "컴활 2급 공부시간", "컴활 2급 독학 합격");
    static final String DEFAULTS_DONE_FILE_B = ".defaults-2026-11b.done";

    /** [11-26] 빅분기 기본 검색어 ([12-07] 전산회계 뺌) (기존 PC 에 한 번만 추가, 표시 파일 .defaults-2026-11c.done) */
    static final List<String> NEW_VELOG_KEYWORDS_2026_11C = List.of(
            "빅데이터분석기사 합격", "빅데이터분석기사 필기 후기", "빅데이터분석기사 실기 후기", "빅분기 합격");
    static final List<String> NEW_TISTORY_KEYWORDS_2026_11C = List.of(
            "빅데이터분석기사 합격 후기", "빅분기 필기 합격", "빅분기 실기 합격");
    static final List<String> NEW_NAVER_KEYWORDS_2026_11C = List.of(
            "빅데이터분석기사 합격 후기", "빅분기 공부시간", "빅분기 실기 합격");
    static final String DEFAULTS_DONE_FILE_C = ".defaults-2026-11c.done";

    /**
     * [11-30] 새 5종 네이버 검색어 보강 — 11-25 측정(검색어 9개)과 같은 꼬리말로 맞춤.
     * 네이버 검색은 검색어 1개에 약 1,100건까지만 주므로 검색어 수가 곧 모을 수 있는 글 수다.
     * 기존 PC 에도 서버 시작 시 없는 것만 한 번 추가 (표시 파일 .defaults-2026-11d.done)
     */
    static final List<String> NEW_NAVER_KEYWORDS_2026_11D = List.of(
            "컴활 2급 필기 합격 후기", "컴활 2급 실기 합격 후기", "컴활 2급 필기 후기",
            "컴활 2급 실기 후기", "컴활 2급 합격 수기", "컴퓨터활용능력 2급 합격 후기",
            "빅데이터분석기사 필기 합격 후기", "빅데이터분석기사 실기 합격 후기", "빅데이터분석기사 필기 후기",
            "빅데이터분석기사 실기 후기", "빅데이터분석기사 독학 합격", "빅데이터분석기사 합격 수기");
    static final String DEFAULTS_DONE_FILE_D = ".defaults-2026-11d.done";

    /**
     * [12-01] 시나공 시험후기 게시판 목록 (게시판 = 자격증 × 필기/실기). 11-30 확인 글 수 약 970건
     *   컴활 1급 필기 197 · 실기 188 · 필기+실기 28 / 컴활 2급 필기 244 · 실기 164 · 필기+실기 91 / 정보처리기사 필기 55
     * 기존 PC 에도 서버 시작 시 없는 것만 한 번 추가 (표시 파일 .defaults-2026-12a.done)
     */
    static final List<String> NEW_SINAGONG_BOARDS_2026_12A = List.of(
            "https://www.sinagong.co.kr/community/003001001/exam-reviews",
            "https://www.sinagong.co.kr/community/003001002/exam-reviews",
            "https://www.sinagong.co.kr/community/003001003/exam-reviews",
            "https://www.sinagong.co.kr/community/003002001/exam-reviews",
            "https://www.sinagong.co.kr/community/003002002/exam-reviews",
            "https://www.sinagong.co.kr/community/003002003/exam-reviews",
            "https://www.sinagong.co.kr/community/001001001/exam-reviews");
    static final String DEFAULTS_DONE_FILE_12A = ".defaults-2026-12a.done";

    /**
     * [12-03] IT 자격증 11종 기본 검색어 (정보보안기사·정보처리산업기사·사무자동화산업기사·웹디자인개발기능사·컴퓨터그래픽기능사·
     * 네트워크관리사 2급·리눅스마스터 2급·SQLP·ADP·DAsP·AWS SAA). 네이버는 11-25 측정과 같은 꼬리말.
     * 기존 PC 에도 서버 시작 시 없는 것만 한 번 추가 (표시 파일 .defaults-2026-12b.done)
     */
    static final List<String> NEW_VELOG_KEYWORDS_2026_12B = List.of(
            "정보보안기사 합격", "정보보안기사 후기", "정보처리산업기사 합격", "정보처리산업기사 후기", "사무자동화산업기사 합격", "사무자동화산업기사 후기", "웹디자인개발기능사 합격",
            "웹디자인개발기능사 후기", "컴퓨터그래픽기능사 합격", "컴퓨터그래픽기능사 후기", "네트워크관리사 2급 합격", "네트워크관리사 2급 후기", "리눅스마스터 2급 합격", "리눅스마스터 2급 후기",
            "SQLP 합격", "SQLP 후기", "ADP 합격", "ADP 후기", "DAsP 합격", "DAsP 후기", "AWS SAA 합격", "AWS SAA 후기");
    static final List<String> NEW_TISTORY_KEYWORDS_2026_12B = List.of(
            "정보보안기사 합격 후기", "정보보안기사 독학 합격", "정보처리산업기사 합격 후기", "정보처리산업기사 독학 합격", "사무자동화산업기사 합격 후기", "사무자동화산업기사 독학 합격",
            "웹디자인개발기능사 합격 후기", "웹디자인개발기능사 독학 합격", "컴퓨터그래픽기능사 합격 후기", "컴퓨터그래픽기능사 독학 합격", "네트워크관리사 2급 합격 후기", "네트워크관리사 2급 독학 합격",
            "리눅스마스터 2급 합격 후기", "리눅스마스터 2급 독학 합격", "SQLP 합격 후기", "SQLP 독학 합격", "ADP 합격 후기", "ADP 독학 합격", "DAsP 합격 후기",
            "DAsP 독학 합격", "AWS SAA 합격 후기", "AWS SAA 독학 합격");
    static final List<String> NEW_NAVER_KEYWORDS_2026_12B = List.of(
            "정보보안기사 합격 후기", "정보보안기사 공부시간", "정보보안기사 비전공 합격", "정보보안기사 독학 합격", "정보보안기사 합격 수기", "정보보안기사 필기 합격 후기", "정보보안기사 실기 합격 후기",
            "정보보안기사 필기 후기", "정보보안기사 실기 후기", "정보처리산업기사 합격 후기", "정보처리산업기사 공부시간", "정보처리산업기사 비전공 합격", "정보처리산업기사 독학 합격",
            "정보처리산업기사 합격 수기", "정보처리산업기사 필기 합격 후기", "정보처리산업기사 실기 합격 후기", "정보처리산업기사 필기 후기", "정보처리산업기사 실기 후기", "사무자동화산업기사 합격 후기",
            "사무자동화산업기사 공부시간", "사무자동화산업기사 비전공 합격", "사무자동화산업기사 독학 합격", "사무자동화산업기사 합격 수기", "사무자동화산업기사 필기 합격 후기",
            "사무자동화산업기사 실기 합격 후기", "사무자동화산업기사 필기 후기", "사무자동화산업기사 실기 후기", "웹디자인개발기능사 합격 후기", "웹디자인개발기능사 공부시간", "웹디자인개발기능사 비전공 합격",
            "웹디자인개발기능사 독학 합격", "웹디자인개발기능사 합격 수기", "웹디자인개발기능사 필기 합격 후기", "웹디자인개발기능사 실기 합격 후기", "웹디자인개발기능사 필기 후기",
            "웹디자인개발기능사 실기 후기", "컴퓨터그래픽기능사 합격 후기", "컴퓨터그래픽기능사 공부시간", "컴퓨터그래픽기능사 비전공 합격", "컴퓨터그래픽기능사 독학 합격", "컴퓨터그래픽기능사 합격 수기",
            "컴퓨터그래픽기능사 필기 합격 후기", "컴퓨터그래픽기능사 실기 합격 후기", "컴퓨터그래픽기능사 필기 후기", "컴퓨터그래픽기능사 실기 후기", "네트워크관리사 2급 합격 후기",
            "네트워크관리사 2급 공부시간", "네트워크관리사 2급 비전공 합격", "네트워크관리사 2급 독학 합격", "네트워크관리사 2급 합격 수기", "네트워크관리사 2급 필기 합격 후기",
            "네트워크관리사 2급 실기 합격 후기", "네트워크관리사 2급 필기 후기", "네트워크관리사 2급 실기 후기", "리눅스마스터 2급 합격 후기", "리눅스마스터 2급 공부시간",
            "리눅스마스터 2급 비전공 합격", "리눅스마스터 2급 독학 합격", "리눅스마스터 2급 합격 수기", "리눅스마스터 2급 1차 합격 후기", "리눅스마스터 2급 2차 합격 후기", "SQLP 합격 후기",
            "SQLP 공부시간", "SQLP 비전공 합격", "SQLP 독학 합격", "SQLP 합격 수기", "ADP 합격 후기", "ADP 공부시간", "ADP 비전공 합격", "ADP 독학 합격",
            "ADP 합격 수기", "ADP 필기 합격 후기", "ADP 실기 합격 후기", "ADP 필기 후기", "ADP 실기 후기", "DAsP 합격 후기", "DAsP 공부시간", "DAsP 비전공 합격",
            "DAsP 독학 합격", "DAsP 합격 수기", "AWS SAA 합격 후기", "AWS SAA 공부시간", "AWS SAA 비전공 합격", "AWS SAA 독학 합격", "AWS SAA 합격 수기");
    static final String DEFAULTS_DONE_FILE_12B = ".defaults-2026-12b.done";

    /**
     * [12-07] 리눅스마스터 1급 검색어 (1차 필기·2차 실기 공부시간 자료를 모아 1급 학습계획을 켜기 위해).
     * 기존 PC 에도 서버 시작 시 없는 것만 한 번 추가 (표시 파일 .defaults-2026-12c.done)
     */
    static final List<String> NEW_VELOG_KEYWORDS_2026_12C = List.of(
            "리눅스마스터 1급 합격", "리눅스마스터 1급 후기");
    static final List<String> NEW_TISTORY_KEYWORDS_2026_12C = List.of(
            "리눅스마스터 1급 합격 후기", "리눅스마스터 1급 독학 합격", "리눅스마스터 1급 1차 합격", "리눅스마스터 1급 2차 합격");
    static final List<String> NEW_NAVER_KEYWORDS_2026_12C = List.of(
            "리눅스마스터 1급 합격 후기", "리눅스마스터 1급 공부시간", "리눅스마스터 1급 비전공 합격", "리눅스마스터 1급 독학 합격",
            "리눅스마스터 1급 합격 수기", "리눅스마스터 1급 1차 합격 후기", "리눅스마스터 1급 2차 합격 후기",
            "리눅스마스터 1급 필기 후기", "리눅스마스터 1급 실기 후기");
    static final String DEFAULTS_DONE_FILE_12C = ".defaults-2026-12c.done";

    // ---------------- [11-14] 네이버 검색 API 검색어 ----------------
    static final String NAVER_KEYWORD_FILE = "naver_keywords.txt";
    /** 화면·API 에서 네이버 검색어를 주소 모양으로 다루기 위한 앞부분 (파일에는 검색어만 저장, 삭제 API 공용) */
    public static final String NAVER_SEARCH = "https://search.naver.com/search.naver?query=";

    /** 주소 추가 결과 */
    public record AddResult(int addedListings, int addedSeeds, int duplicates, List<String> invalid, String message) {
    }

    private final Path listingFile;
    private final Path seedFile;
    private final Path tistoryKeywordFile;
    private Path naverKeywordFile;
    private final Set<String> naverKeywords = new LinkedHashSet<>();
    private final List<String> naverKeywordHeader = new ArrayList<>();
    private final Set<String> tistoryKeywords = new LinkedHashSet<>();
    private final List<String> tistoryKeywordHeader = new ArrayList<>();
    private final Set<String> listings = new LinkedHashSet<>();
    private final Set<String> seeds = new LinkedHashSet<>();
    private final List<String> listingHeader = new ArrayList<>();
    private final List<String> seedHeader = new ArrayList<>();

    public SourceRegistry(@Value("${passpace.collect.data-dir:collect-data}") String dataDir) {
        Path dir = Paths.get(dataDir).toAbsolutePath().normalize();
        this.listingFile = dir.resolve(LISTING_FILE);
        this.seedFile = dir.resolve(SEED_FILE);
        this.tistoryKeywordFile = dir.resolve(TISTORY_KEYWORD_FILE);
        init(dir);
    }

    private synchronized void init(Path dir) {
        try {
            Files.createDirectories(dir);
            boolean firstListing = !Files.exists(listingFile);
            if (firstListing) copyDefault("collect/" + LISTING_FILE, listingFile);
            if (!Files.exists(seedFile)) copyDefault("collect/" + SEED_FILE, seedFile);
            if (!Files.exists(tistoryKeywordFile)) {
                Files.writeString(tistoryKeywordFile, "# 티스토리 검색어 (한 줄에 하나, 관리자 화면에서 추가·삭제)\n"
                        + String.join("\n", DEFAULT_TISTORY_KEYWORDS) + "\n", StandardCharsets.UTF_8);
            }
            read(tistoryKeywordFile, tistoryKeywordHeader, tistoryKeywords);
            read(listingFile, listingHeader, listings);
            read(seedFile, seedHeader, seeds);
            if (firstListing) {
                for (String k : DEFAULT_VELOG_KEYWORDS) listings.add(VELOG_SEARCH + k);
                save(listingFile, listingHeader, listings);
            }
            applyNewDefaultsOnce(dir, firstListing);
            applyNewDefaultsOnce12A(dir);
            initNaverKeywords(dir);
            dropOutOfScope();
            log.info("수집 범위: 목록 {}개, 글 주소 {}개 ({})", listings.size(), seeds.size(), dir);
        } catch (IOException e) {
            log.warn("수집 범위 파일을 준비하지 못했습니다: {}", e.getMessage());
        }
    }

    /**
     * [11-14] 이미 collect-data 파일이 있는 PC 에도 이번에 새로 넣은 기본값(컴활·ADsP 검색어)을
     * 파일에 없는 것만 한 번 추가한다. 추가 후 표시 파일을 만들어 다음 실행부터는 다시 넣지 않는다.
     */
    private void applyNewDefaultsOnce(Path dir, boolean firstListing) throws IOException {
        Path done = dir.resolve(DEFAULTS_DONE_FILE);
        if (Files.exists(done)) return;
        if (!firstListing) {
            boolean changed = false;
            for (String k : NEW_VELOG_KEYWORDS_2026_11) changed |= listings.add(VELOG_SEARCH + k);
            if (changed) save(listingFile, listingHeader, listings);
            boolean changedT = false;
            for (String k : NEW_TISTORY_KEYWORDS_2026_11) changedT |= tistoryKeywords.add(k);
            if (changedT) save(tistoryKeywordFile, tistoryKeywordHeader, tistoryKeywords);
        }
        Files.writeString(done, "# 2026-11 기본 검색어(컴활·ADsP)를 한 번 추가함. 지우면 서버 시작 시 다시 추가\n",
                StandardCharsets.UTF_8);
    }

    /** [12-01] 시나공 시험후기 게시판 목록을 목록 파일에 없는 것만 한 번 추가 */
    private void applyNewDefaultsOnce12A(Path dir) throws IOException {
        Path done = dir.resolve(DEFAULTS_DONE_FILE_12A);
        if (Files.exists(done)) return;
        boolean changed = false;
        for (String u : NEW_SINAGONG_BOARDS_2026_12A) changed |= listings.add(u);
        if (changed) save(listingFile, listingHeader, listings);
        Files.writeString(done, "# 2026-12-01 시나공 시험후기 게시판 목록을 한 번 추가함. 지우면 서버 시작 시 다시 추가\n",
                StandardCharsets.UTF_8);
    }

    /** [12-07] IT 자격증이 아니라 대상에서 뺀 자격증(산업안전기사·전산회계 1·2급)의 검색어 */
    static final java.util.regex.Pattern OUT_OF_SCOPE = java.util.regex.Pattern.compile("산업\\s*안전|산안기|전산\\s*회계");

    /** [12-07] 기존 PC 의 검색어·목록 파일에 남은 대상 밖 검색어를 서버 시작 때마다 지운다 (관리자가 다시 넣어도 다음 시작 때 빠진다) */
    private void dropOutOfScope() throws IOException {
        if (listings.removeIf(SourceRegistry::outOfScope)) save(listingFile, listingHeader, listings);
        if (tistoryKeywords.removeIf(SourceRegistry::outOfScope)) save(tistoryKeywordFile, tistoryKeywordHeader, tistoryKeywords);
        if (naverKeywords.removeIf(SourceRegistry::outOfScope)) save(naverKeywordFile, naverKeywordHeader, naverKeywords);
    }

    /** 목록 주소는 검색어가 %인코딩되어 있을 수 있어 풀어서 본다 (풀 수 없는 주소는 그대로) */
    static boolean outOfScope(String entry) {
        String text = entry;
        try {
            text = java.net.URLDecoder.decode(entry.replace("+", "%2B"), StandardCharsets.UTF_8);
        } catch (IllegalArgumentException ignored) {
            // 잘못된 % 표기 → 원문으로 본다
        }
        return OUT_OF_SCOPE.matcher(text).find();
    }

    /** [11-14] 네이버 검색어: 처음 실행 시 resources/collect/naver_keywords.txt 를 data-dir 로 복사 */
    private void initNaverKeywords(Path dir) throws IOException {
        naverKeywordFile = dir.resolve(NAVER_KEYWORD_FILE);
        if (!Files.exists(naverKeywordFile)) copyDefault("collect/" + NAVER_KEYWORD_FILE, naverKeywordFile);
        read(naverKeywordFile, naverKeywordHeader, naverKeywords);
        applyNewDefaultsOnceB(dir);
        applyNewDefaultsOnceC(dir);
        applyNewDefaultsOnceD(dir);
        applyNewDefaultsOnce12B(dir);
        applyNewDefaultsOnce12C(dir);
    }

    /** [12-07] 리눅스마스터 1급 검색어를 velog·티스토리·네이버 파일에 없는 것만 한 번 추가 (처음 설치 PC 에도 적용) */
    private void applyNewDefaultsOnce12C(Path dir) throws IOException {
        Path done = dir.resolve(DEFAULTS_DONE_FILE_12C);
        if (Files.exists(done)) return;
        boolean v = false, t = false, n = false;
        for (String k : NEW_VELOG_KEYWORDS_2026_12C) v |= listings.add(VELOG_SEARCH + k);
        for (String k : NEW_TISTORY_KEYWORDS_2026_12C) t |= tistoryKeywords.add(k);
        for (String k : NEW_NAVER_KEYWORDS_2026_12C) n |= naverKeywords.add(k);
        if (v) save(listingFile, listingHeader, listings);
        if (t) save(tistoryKeywordFile, tistoryKeywordHeader, tistoryKeywords);
        if (n) save(naverKeywordFile, naverKeywordHeader, naverKeywords);
        Files.writeString(done, "# 2026-12-07 리눅스마스터 1급 검색어를 한 번 추가함. 지우면 서버 시작 시 다시 추가\n",
                StandardCharsets.UTF_8);
    }

    /** [12-03] IT 자격증 11종 검색어를 velog·티스토리·네이버 파일에 없는 것만 한 번 추가 (처음 설치 PC 에도 적용) */
    private void applyNewDefaultsOnce12B(Path dir) throws IOException {
        Path done = dir.resolve(DEFAULTS_DONE_FILE_12B);
        if (Files.exists(done)) return;
        boolean v = false, t = false, n = false;
        for (String k : NEW_VELOG_KEYWORDS_2026_12B) v |= listings.add(VELOG_SEARCH + k);
        for (String k : NEW_TISTORY_KEYWORDS_2026_12B) t |= tistoryKeywords.add(k);
        for (String k : NEW_NAVER_KEYWORDS_2026_12B) n |= naverKeywords.add(k);
        if (v) save(listingFile, listingHeader, listings);
        if (t) save(tistoryKeywordFile, tistoryKeywordHeader, tistoryKeywords);
        if (n) save(naverKeywordFile, naverKeywordHeader, naverKeywords);
        Files.writeString(done, "# 2026-12-03 기본 검색어(IT 자격증 11종)를 한 번 추가함. 지우면 서버 시작 시 다시 추가\n",
                StandardCharsets.UTF_8);
    }

    /** [11-30] 새 5종 네이버 검색어 보강을 네이버 파일에 없는 것만 한 번 추가 (처음 설치 PC 에도 적용) */
    private void applyNewDefaultsOnceD(Path dir) throws IOException {
        Path done = dir.resolve(DEFAULTS_DONE_FILE_D);
        if (Files.exists(done)) return;
        boolean n = false;
        for (String k : NEW_NAVER_KEYWORDS_2026_11D) n |= naverKeywords.add(k);
        if (n) save(naverKeywordFile, naverKeywordHeader, naverKeywords);
        Files.writeString(done, "# 2026-11-30 새 5종 네이버 검색어 보강을 한 번 추가함. 지우면 서버 시작 시 다시 추가\n",
                StandardCharsets.UTF_8);
    }

    /** [11-26] 빅분기 검색어를 velog·티스토리·네이버 파일에 없는 것만 한 번 추가 (처음 설치 PC 에도 적용) */
    private void applyNewDefaultsOnceC(Path dir) throws IOException {
        Path done = dir.resolve(DEFAULTS_DONE_FILE_C);
        if (Files.exists(done)) return;
        boolean v = false, t = false, n = false;
        for (String k : NEW_VELOG_KEYWORDS_2026_11C) v |= listings.add(VELOG_SEARCH + k);
        for (String k : NEW_TISTORY_KEYWORDS_2026_11C) t |= tistoryKeywords.add(k);
        for (String k : NEW_NAVER_KEYWORDS_2026_11C) n |= naverKeywords.add(k);
        if (v) save(listingFile, listingHeader, listings);
        if (t) save(tistoryKeywordFile, tistoryKeywordHeader, tistoryKeywords);
        if (n) save(naverKeywordFile, naverKeywordHeader, naverKeywords);
        Files.writeString(done, "# 2026-11-26 기본 검색어(빅분기)를 한 번 추가함. 지우면 서버 시작 시 다시 추가\n",
                StandardCharsets.UTF_8);
    }

    /** [11-26] 컴활 2급 검색어를 velog·티스토리·네이버 파일에 없는 것만 한 번 추가 (표시 파일 .defaults-2026-11b.done) */
    private void applyNewDefaultsOnceB(Path dir) throws IOException {
        Path done = dir.resolve(DEFAULTS_DONE_FILE_B);
        if (Files.exists(done)) return;
        boolean v = false, t = false, n = false;
        for (String k : NEW_VELOG_KEYWORDS_2026_11B) v |= listings.add(VELOG_SEARCH + k);
        for (String k : NEW_TISTORY_KEYWORDS_2026_11B) t |= tistoryKeywords.add(k);
        for (String k : NEW_NAVER_KEYWORDS_2026_11B) n |= naverKeywords.add(k);
        if (v) save(listingFile, listingHeader, listings);
        if (t) save(tistoryKeywordFile, tistoryKeywordHeader, tistoryKeywords);
        if (n) save(naverKeywordFile, naverKeywordHeader, naverKeywords);
        Files.writeString(done, "# 2026-11-26 기본 검색어(컴활 2급)를 한 번 추가함. 지우면 서버 시작 시 다시 추가\n",
                StandardCharsets.UTF_8);
    }

    public synchronized List<String> naverKeywords() {
        return CollectFocus.keywords(List.copyOf(naverKeywords));
    }

    /** [11-14] 네이버 검색어 1개 추가 (티스토리 검색어 추가와 같은 모양) */
    public synchronized AddResult addNaverKeyword(String keyword) {
        String k = keyword == null ? "" : keyword.strip().replaceAll("\\s+", " ");
        if (k.isEmpty() || k.length() > 50 || k.startsWith("http")) {
            return new AddResult(0, 0, 0, List.of(keyword == null ? "" : keyword), "검색어는 1~50자 글자로 입력하세요 (주소가 아니라 검색어).");
        }
        if (naverKeywordFile == null) return new AddResult(0, 0, 0, List.of(k), "네이버 검색어 파일을 준비하지 못했습니다.");
        if (!naverKeywords.add(k)) return new AddResult(0, 0, 1, List.of(), "이미 있는 검색어입니다.");
        try {
            save(naverKeywordFile, naverKeywordHeader, naverKeywords);
        } catch (IOException e) {
            return new AddResult(0, 0, 0, List.of(k), "파일 저장 실패: " + e.getMessage());
        }
        return new AddResult(1, 0, 0, List.of(), "네이버 검색어 1개 추가");
    }

    private static void copyDefault(String classpath, Path target) throws IOException {
        ClassPathResource r = new ClassPathResource(classpath);
        String content = r.exists() ? r.getContentAsString(StandardCharsets.UTF_8) : "";
        Files.writeString(target, content, StandardCharsets.UTF_8);
    }

    private static void read(Path file, List<String> header, Set<String> into) throws IOException {
        header.clear();
        into.clear();
        boolean top = true;
        for (String raw : Files.readAllLines(file, StandardCharsets.UTF_8)) {
            String line = raw.strip();
            if (line.isEmpty() || line.startsWith("#")) {
                if (top) header.add(raw);
                continue;
            }
            top = false;
            into.add(line);
        }
    }

    private static void save(Path file, List<String> header, Set<String> lines) throws IOException {
        StringBuilder sb = new StringBuilder();
        header.forEach(h -> sb.append(h).append('\n'));
        lines.forEach(l -> sb.append(l).append('\n'));
        Path tmp = file.resolveSibling(file.getFileName() + ".tmp");
        Files.writeString(tmp, sb.toString(), StandardCharsets.UTF_8);
        Files.move(tmp, file, StandardCopyOption.REPLACE_EXISTING, StandardCopyOption.ATOMIC_MOVE);
    }

    // [12-07] 아래 4개는 CollectFocus(수집 대상 제한)가 켜져 있으면 대상 자격증 것만 돌려준다. 파일 내용은 그대로
    public synchronized List<String> listings() {
        return CollectFocus.listings(List.copyOf(listings));
    }

    public synchronized List<String> seeds() {
        return CollectFocus.active() ? List.of() : List.copyOf(seeds);
    }

    public synchronized List<String> tistoryKeywords() {
        return CollectFocus.keywords(List.copyOf(tistoryKeywords));
    }

    /** 티스토리 검색어 1개 추가 */
    public synchronized AddResult addTistoryKeyword(String keyword) {
        String k = keyword == null ? "" : keyword.strip().replaceAll("\\s+", " ");
        if (k.isEmpty() || k.length() > 50 || k.startsWith("http")) {
            return new AddResult(0, 0, 0, List.of(keyword == null ? "" : keyword), "검색어는 1~50자 글자로 입력하세요 (주소가 아니라 검색어).");
        }
        if (!tistoryKeywords.add(k)) return new AddResult(0, 0, 1, List.of(), "이미 있는 검색어입니다.");
        try {
            save(tistoryKeywordFile, tistoryKeywordHeader, tistoryKeywords);
        } catch (IOException e) {
            return new AddResult(0, 0, 0, List.of(k), "파일 저장 실패: " + e.getMessage());
        }
        return new AddResult(1, 0, 0, List.of(), "티스토리 검색어 1개 추가");
    }

    public Path listingPath() {
        return listingFile;
    }

    public Path seedPath() {
        return seedFile;
    }

    /** velog 검색어 1개 추가 → 검색 화면 주소로 만들어 목록에 넣는다 */
    public synchronized AddResult addVelogKeyword(String keyword) {
        String k = keyword == null ? "" : keyword.strip().replaceAll("\\s+", " ");
        if (k.isEmpty() || k.length() > 50) {
            return new AddResult(0, 0, 0, List.of(keyword == null ? "" : keyword), "검색어는 1~50자로 입력하세요.");
        }
        return addUrls(VELOG_SEARCH + k);
    }

    /**
     * 여러 줄 주소 추가. 글 주소는 글 주소 목록으로, velog 태그·검색 화면과 티스토리 RSS 는 목록 주소로 분류한다.
     * velog·티스토리가 아니거나 형식이 다르면 넣지 않는다.
     */
    public synchronized AddResult addUrls(String text) {
        int addedL = 0, addedS = 0, dup = 0;
        List<String> invalid = new ArrayList<>();
        for (String raw : (text == null ? "" : text).split("\\R")) {
            String line = raw.strip();
            if (line.isEmpty() || line.startsWith("#")) continue;
            String kind = classify(line);
            if (kind == null) {
                invalid.add(line);
                continue;
            }
            if ("SEED".equals(kind)) {
                String url = UrlText.canonical(line);
                if (seeds.add(url)) addedS++; else dup++;
            } else {
                if (listings.add(line)) addedL++; else dup++;
            }
        }
        try {
            if (addedL > 0) save(listingFile, listingHeader, listings);
            if (addedS > 0) save(seedFile, seedHeader, seeds);
        } catch (IOException e) {
            return new AddResult(0, 0, dup, invalid, "파일 저장 실패: " + e.getMessage());
        }
        String msg = "목록 주소 " + addedL + "개, 글 주소 " + addedS + "개 추가 · 이미 있음 " + dup + "개"
                + (invalid.isEmpty() ? "" : " · 넣지 않음 " + invalid.size() + "개 (velog·티스토리·시나공 시험후기·맞추다 합격 수기 글 주소, velog 태그·검색 화면, 티스토리 RSS, 시나공 시험후기 목록만 가능)");
        return new AddResult(addedL, addedS, dup, invalid, msg);
    }

    /** SEED(글 주소) / LISTING(목록 주소) / null(넣을 수 없음) */
    static String classify(String line) {
        Optional<ReviewSite> site = ReviewSite.of(line);
        if (site.isEmpty()) return null;
        if (site.get().isPostUrl(UrlText.canonical(line))) return "SEED";
        URI uri;
        try {
            uri = URI.create(UrlText.toAscii(line));
        } catch (IllegalArgumentException e) {
            return null;
        }
        String path = uri.getPath() == null ? "" : uri.getPath();
        if (site.get() == ReviewSite.VELOG && (path.startsWith("/tags/") || (path.equals("/search") && uri.getRawQuery() != null)))
            return "LISTING";
        if (site.get() == ReviewSite.TISTORY && path.equals("/rss")) return "LISTING";
        if (site.get() == ReviewSite.SINAGONG && ReviewSite.SINAGONG_BOARD.matcher(path).matches()) return "LISTING";
        return null;
    }

    /** 목록·글 주소에서 1개 삭제 */
    public synchronized boolean remove(String url) {
        String u = url == null ? "" : url.strip();
        try {
            if (u.startsWith(TISTORY_SEARCH)) {
                String k = java.net.URLDecoder.decode(u.substring(TISTORY_SEARCH.length()), StandardCharsets.UTF_8);
                if (tistoryKeywords.remove(k) || tistoryKeywords.remove(u.substring(TISTORY_SEARCH.length()))) {
                    save(tistoryKeywordFile, tistoryKeywordHeader, tistoryKeywords);
                    return true;
                }
                return false;
            }
            if (u.startsWith(NAVER_SEARCH) && naverKeywordFile != null) {
                String k = java.net.URLDecoder.decode(u.substring(NAVER_SEARCH.length()), StandardCharsets.UTF_8);
                if (naverKeywords.remove(k) || naverKeywords.remove(u.substring(NAVER_SEARCH.length()))) {
                    save(naverKeywordFile, naverKeywordHeader, naverKeywords);
                    return true;
                }
                return false;
            }
            if (listings.remove(u)) {
                save(listingFile, listingHeader, listings);
                return true;
            }
            if (seeds.remove(u) || seeds.remove(UrlText.canonical(u))) {
                save(seedFile, seedHeader, seeds);
                return true;
            }
        } catch (IOException e) {
            log.warn("수집 범위 저장 실패: {}", e.getMessage());
        }
        return false;
    }
}
