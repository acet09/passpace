package com.passpace.crawler;

import java.net.URI;
import java.util.Optional;
import java.util.regex.Pattern;

/**
 * [용성] 수집을 허용한 블로그 플랫폼 (기획안 7.1.1 · 사용자 결정: velog + 티스토리).
 * 여기에 없는 호스트는 탐색·수집하지 않는다.
 *
 * providerName 은 DATA_SOURCES.provider_name 과 같아야 한다 → 그 행의 permission_checked_at 이
 * 비어 있으면(약관·robots·AI 활용 확인 전) 수집하지 않는다.
 */
public enum ReviewSite {

    /** 글 주소: https://velog.io/@아이디/글주소 */
    VELOG("velog", Pattern.compile("^https://velog\\.io/@[^/?#]+/[^/?#]+$")),
    /** 글 주소: https://블로그.tistory.com/123 또는 /entry/제목 (관리·검색·카테고리 페이지 제외) */
    TISTORY("tistory", Pattern.compile("^https://[a-z0-9-]+\\.tistory\\.com/(?:\\d+|entry/[^?#]+)$")),
    /**
     * [12-01] 시나공 시험후기 게시판 글: https://www.sinagong.co.kr/community/게시판코드/exam-reviews/글번호
     * 게시판이 자격증·필기/실기별로 나뉘어 있다 (컴활 1·2급, 정보처리기사 필기). robots.txt 는 글을 허용하고 댓글 경로만 금지
     */
    SINAGONG("sinagong", Pattern.compile("^https://www\\.sinagong\\.co\\.kr/community/\\d+/exam-reviews/\\d+$")),
    /** [12-01] 맞추다 합격 수기 글: https://www.machuda.kr/story/글번호 (목록은 스크립트로 그려져 글 주소 직접 등록만 지원) */
    MACHUDA("machuda", Pattern.compile("^https://www\\.machuda\\.kr/story/\\d+$"));

    /** 시나공 시험후기 목록 주소 (쪽 번호는 ?page=N) */
    public static final Pattern SINAGONG_BOARD = Pattern.compile("^/community/\\d+/exam-reviews/?$");

    private final String providerName;
    private final Pattern postUrl;

    ReviewSite(String providerName, Pattern postUrl) {
        this.providerName = providerName;
        this.postUrl = postUrl;
    }

    public String providerName() {
        return providerName;
    }

    /** 목록·피드 주소도 포함해 어느 사이트인지 (v2.velog.io 는 velog RSS 주소) */
    public static Optional<ReviewSite> of(String url) {
        String host;
        try {
            host = URI.create(UrlText.toAscii(url)).getHost();
        } catch (IllegalArgumentException e) {
            return Optional.empty();
        }
        if (host == null) return Optional.empty();
        host = host.toLowerCase();
        if (host.equals("velog.io") || host.equals("v2.velog.io")) return Optional.of(VELOG);
        if (host.endsWith(".tistory.com") && !host.equals("www.tistory.com")) return Optional.of(TISTORY);
        if (host.equals("www.sinagong.co.kr")) return Optional.of(SINAGONG);
        if (host.equals("www.machuda.kr")) return Optional.of(MACHUDA);
        return Optional.empty();
    }

    /** 개별 글 주소인지 (목록·태그·검색·관리 페이지가 아님) */
    public boolean isPostUrl(String asciiUrl) {
        return postUrl.matcher(asciiUrl).matches();
    }

    /**
     * 작성자 구분값 (해시 전 원본, 저장하지 않음)
     *  velog   → 주소의 @아이디
     *  tistory → 블로그 하위도메인
     *  시나공·맞추다 → 주소에 작성자가 없어 글마다 다른 값(주소 경로)을 쓴다 = 글 1편을 1표본으로 센다
     */
    public String authorKey(String asciiUrl) {
        URI uri = URI.create(asciiUrl);
        if (this == VELOG) {
            String[] parts = uri.getRawPath().split("/");
            return parts.length > 1 ? parts[1].toLowerCase() : null;
        }
        if (this == SINAGONG || this == MACHUDA) return providerName + uri.getRawPath();
        String host = uri.getHost().toLowerCase();
        return host.substring(0, host.indexOf('.'));
    }
}
