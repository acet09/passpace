package com.passpace.crawler;

import org.slf4j.Logger;
import org.slf4j.LoggerFactory;
import org.springframework.beans.factory.annotation.Value;
import org.springframework.stereotype.Component;

import java.net.URLDecoder;
import java.nio.charset.StandardCharsets;
import java.util.Arrays;
import java.util.List;
import java.util.Locale;

/**
 * [12-07] 수집·정제를 몇몇 자격증으로 좁히는 스위치 (예: 리눅스마스터 1급·2급만).
 *
 * application-local.yml:
 *   passpace.collect.only-cert-codes: LINUX1,LINUX2     ← CertificateDetector 의 자격증 코드
 *   passpace.collect.only-keywords: 리눅스마스터          ← 검색어·목록 주소에 이 말이 들어간 것만 돌린다
 *
 * 둘 다 비어 있으면(기본) 아무것도 거르지 않는다 = 예전과 같은 동작.
 * 켜져 있으면
 *   - 네이버·티스토리 검색어: only-keywords 가 들어간 것만
 *   - 목록 주소: 주소(검색어)에 only-keywords 가 들어간 것만, 직접 지정한 글 주소는 건너뜀
 *   - 저장·재판정·LLM 정제: 판별한 자격증 코드가 only-cert-codes 에 있을 때만
 * 파일(collect-data)은 바꾸지 않는다. 설정을 지우고 서버를 다시 켜면 원래대로.
 */
@Component
public class CollectFocus {

    private static final Logger log = LoggerFactory.getLogger(CollectFocus.class);

    private static volatile List<String> codes = List.of();
    private static volatile List<String> words = List.of();

    public CollectFocus(@Value("${passpace.collect.only-cert-codes:}") String codeCsv,
                        @Value("${passpace.collect.only-keywords:}") String wordCsv) {
        set(codeCsv, wordCsv);
        if (active()) log.info("수집 대상 제한 켜짐: 자격증 코드 {} · 검색어 {}", codes, words);
    }

    /** 테스트·설정용. 빈 값이면 제한 없음 */
    public static void set(String codeCsv, String wordCsv) {
        codes = split(codeCsv).stream().map(s -> s.toUpperCase(Locale.ROOT)).toList();
        words = split(wordCsv).stream().map(CollectFocus::compact).toList();
    }

    public static boolean active() {
        return !codes.isEmpty() || !words.isEmpty();
    }

    /** 이 자격증 코드를 저장·정제해도 되는가 */
    public static boolean allowsCode(String code) {
        return codes.isEmpty() || (code != null && codes.contains(code.toUpperCase(Locale.ROOT)));
    }

    /** 이 검색어를 돌려도 되는가 (띄어쓰기·대소문자 무시) */
    public static boolean allowsKeyword(String keyword) {
        if (words.isEmpty()) return true;
        String k = compact(keyword);
        return words.stream().anyMatch(k::contains);
    }

    /** 이 목록 주소를 돌려도 되는가: 주소 안 검색어(%EB… 로 적힌 것 포함)에 대상 말이 있을 때만 */
    public static boolean allowsListing(String url) {
        if (!active()) return true;
        if (words.isEmpty() || url == null) return false;
        String decoded;
        try {
            decoded = URLDecoder.decode(url, StandardCharsets.UTF_8);
        } catch (IllegalArgumentException e) {
            decoded = url;
        }
        return allowsKeyword(decoded);
    }

    public static List<String> keywords(List<String> all) {
        return active() ? all.stream().filter(CollectFocus::allowsKeyword).toList() : all;
    }

    public static List<String> listings(List<String> all) {
        return active() ? all.stream().filter(CollectFocus::allowsListing).toList() : all;
    }

    public static String describe() {
        return "자격증 코드 " + codes + " · 검색어 " + words;
    }

    private static List<String> split(String csv) {
        if (csv == null || csv.isBlank()) return List.of();
        return Arrays.stream(csv.split(",")).map(String::strip).filter(s -> !s.isEmpty()).toList();
    }

    private static String compact(String s) {
        return s == null ? "" : s.replaceAll("\\s+", "").toLowerCase(Locale.ROOT);
    }
}
