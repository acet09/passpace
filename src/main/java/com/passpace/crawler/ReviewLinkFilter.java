package com.passpace.crawler;

import com.passpace.crawler.ListingParser.ListingLink;

import java.net.URLDecoder;
import java.nio.charset.StandardCharsets;
import java.util.ArrayList;
import java.util.LinkedHashSet;
import java.util.List;
import java.util.Set;
import java.util.regex.Pattern;

/**
 * [용성] 목록에서 찾은 링크 중 "수집 대상 자격증의 후기 글"만 남긴다 (기획안 7.1.1).
 *  - 허용 사이트의 개별 글 주소일 것
 *  - 제목(또는 주소)에 자격증 키워드 + 후기 키워드가 함께 있을 것
 *  - 같은 글 중복 제거
 */
public final class ReviewLinkFilter {

    static final Pattern CERT_WORD = Pattern.compile("정보처리기사|정처기|SQLD|sqld|에스큐엘디"
            + "|컴퓨터\\s*활용\\s*능력|컴활|(?i:ADsP)|데이터\\s*분석\\s*준\\s*전문가"
            + "|빅\\s*데이터\\s*분석\\s*기사|빅분기"   // [11-26] 빅분기 ([12-07] 산업안전기사·전산회계는 IT 아님 → 뺐다)
            // [12-03] IT 자격증 11종
            + "|정보\\s*처리\\s*산업\\s*기사|정처산기|정보\\s*보안\\s*기사|사무\\s*자동화|웹\\s*디자인\\s*(?:개발\\s*)?기능사"
            + "|컴퓨터\\s*그래픽(?:스\\s*운용)?\\s*기능사|네트워크\\s*관리사|네관사|리눅스\\s*마스터"
            + "|(?i:(?<![A-Za-z])SQLP(?![A-Za-z]))|SQL\\s*전문가|(?i:(?<![A-Za-z])ADP(?![A-Za-z]))|데이터\\s*분석\\s*전문가"
            + "|(?i:(?<![A-Za-z])DAsP(?![A-Za-z]))|데이터\\s*아키텍처\\s*준\\s*전문가|(?i:AWS\\s*SAA|SAA[-\\s]?C0\\d|Solutions\\s*Architect)|솔루션스?\\s*아키텍트");
    /** [11-14] 대상이 아닌 비슷한 자격증 (먼저 지운 뒤 CERT_WORD 를 찾는다): 정보처리산업기사·기능사, SQLP, ADP
     *  [11-26] 컴활 2급은 대상이 되어 뺐고, 산업안전산업기사·건설안전기사를 넣었다 */
    /*  [12-03] 정보처리산업기사·SQLP·ADP 는 대상이 되어 뺐고, 정보보안산업기사·네트워크관리사 1급·리눅스마스터 1급을 넣었다 */
    static final Pattern OTHER_CERT = Pattern.compile("정보처리\\s*기능사|정처기능사"
            + "|산업\\s*안전\\s*산업\\s*기사|건설\\s*안전\\s*기사"
            // [12-07] 리눅스마스터 1급은 수집 대상이 되어 뺐다 (CertificateDetector 가 LINUX1 로 나눈다)
            + "|정보\\s*보안\\s*산업\\s*기사|(?:네트워크\\s*관리사|네관사)\\s*1\\s*급");
    /**
     * [11-16] 컴활 후기는 "3일컷", "독학 일주일", "취득", "따기" 처럼 제목에 합격·후기가 없는 경우가 많아 단어를 넓혔다.
     * 넓혀서 들어온 글도 품질 검사(시간 정보·합격 여부·3년 이내)를 그대로 거치므로 VALID 기준은 바뀌지 않는다.
     */
    static final Pattern REVIEW_WORD = Pattern.compile("합격|후기|불합격|떨어|공부\\s*(?:법|방법|기록|기간)|회고"
            + "|취득|따기|독학|\\d+\\s*(?:일|주)\\s*컷");

    /** 필터를 통과한 글 1개 */
    public record Candidate(String url, ReviewSite site, String label, java.time.LocalDate listedDate) {
    }

    private ReviewLinkFilter() {
    }

    public static List<Candidate> filter(List<ListingLink> links) {
        List<Candidate> result = new ArrayList<>();
        Set<String> seen = new LinkedHashSet<>();
        for (ListingLink link : links) {
            String url = UrlText.canonical(link.url());
            ReviewSite site = ReviewSite.of(url).orElse(null);
            if (site == null || !site.isPostUrl(url) || !seen.add(url)) continue;
            // [12-01] 시나공 시험후기 게시판은 글 전체가 후기이고 자격증은 게시판으로 정해진다 → 제목 단어 검사를 하지 않는다
            //         (품질 검사: 시간 정보·합격 여부·3년 이내는 그대로 거친다)
            if (site != ReviewSite.SINAGONG && !looksLikeReview(link.label(), url)) continue;
            result.add(new Candidate(url, site, link.label(), link.postedAt()));
        }
        return result;
    }

    static boolean looksLikeReview(String label, String asciiUrl) {
        String text = (label == null ? "" : label) + " " + decode(asciiUrl);
        return CERT_WORD.matcher(OTHER_CERT.matcher(text).replaceAll(" ")).find() && REVIEW_WORD.matcher(text).find();
    }

    private static String decode(String s) {
        try {
            return URLDecoder.decode(s.replace("+", "%2B"), StandardCharsets.UTF_8);
        } catch (IllegalArgumentException e) {
            return s;
        }
    }
}
