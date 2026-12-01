package com.passpace.collect;

import com.passpace.crawler.ListingParser;
import com.passpace.crawler.PostPageParser;
import com.passpace.crawler.PostPageParser.PostPage;
import com.passpace.crawler.ReviewLinkFilter;
import com.passpace.crawler.ReviewSite;
import org.jsoup.Jsoup;
import org.junit.jupiter.api.Test;

import java.time.LocalDate;
import java.util.List;

import static org.assertj.core.api.Assertions.assertThat;

/**
 * [12-01] 시나공 시험후기 · 맞추다 합격 수기 수집 규칙 (네트워크 없이, 2026-11-30 화면 구조 기준 예시 HTML)
 */
class SinagongMachudaSiteTest {

    private static final LocalDate TODAY = LocalDate.of(2026, 12, 1);

    private static final String SINAGONG_POST = """
            <html><head><title>컴퓨터활용능력 1급 실기 - 시험후기 | 시나공</title>
            <meta property="og:title" content="컴퓨터활용능력 1급 실기 - 시험후기 | 시나공"></head>
            <body><div id="sinagong"><article id="contents"><div class="board_view_wrap">
              <div class="tit">컴활 1급 실기 합격 후기</div>
              <div class="row"><div class="th">도서</div><div class="td lg">2026 시나공 컴퓨터활용능력 1급 실기 기출문제집</div></div>
              <div class="row"><div class="th">조회수</div><div class="td">595</div>
                               <div class="th">시험 응시일</div><div class="td">2026-09-01</div></div>
              <div class="row"><div class="th">작성자</div><div class="td lg">배*지</div></div>
              <div class="inCont"><p>8월 한달동안 하루 4시간씩 공부해서 합격했습니다.</p></div>
              <div class="reply_list_wrap"><ul class="replyList"><li>
                <div class="replyHead"><div class="name">시나공*리자</div><div class="date">2026-09-16 08:27:12</div></div>
                <div class="txt" id="comment_1">합격을 축하드립니다! 쿠폰을 보내드렸어요.</div>
                <form class="reply-frm"><textarea></textarea></form></li></ul></div>
            </div></article></div></body></html>
            """;

    private static final String SINAGONG_LIST = """
            <html><body><ul>
              <li><a href="/community/003001002/exam-reviews/1808">
                <div class="book">2026 시나공 컴퓨터활용능력1급 실기 기본서</div>
                <div class="title"><div class="tit">14트만에 컴활1급 실기합격 <div class="reply">2</div></div></div>
                <div class="writer">김*오</div><div class="date">2026-03-26</div><div class="view">675</div></a></li>
              <li><a href="/community/003001002/exam-reviews/1700">
                <div class="book">시나공 기본서</div>
                <div class="title"><div class="tit">감사합니다</div></div>
                <div class="writer">이*수</div><div class="date">2021-01-05</div><div class="view">10</div></a></li>
              <li><a href="https://www.sinagong.co.kr/community/003001002/exam-reviews?page=2">2</a></li>
            </ul></body></html>
            """;

    private static final String MACHUDA_POST = """
            <html><head><title>감사합니다 덕분에 합격했어요 | 산업안전기사 합격 수기 | 맞추다</title>
            <meta property="og:title" content="감사합니다 덕분에 합격했어요 | 산업안전기사 합격 수기 | 맞추다"></head>
            <body><div id="__next"><nav>메뉴</nav><main>
              <span>산업안전기사</span><span>초수생</span><span>1개월 미만</span>
              <h1>감사합니다 덕분에 합격했어요</h1><p>2026/03/05</p><p>김*수</p>
              <section><p>3월3일 마지막날 시험 봤습니다. 10일 동안 하루 2시간씩 공부했고 68.8로 합격했습니다.</p></section>
            </main></div></body></html>
            """;

    @Test
    void 사이트와_글_주소를_알아본다() {
        String s = "https://www.sinagong.co.kr/community/003001002/exam-reviews/2113";
        assertThat(ReviewSite.of(s)).contains(ReviewSite.SINAGONG);
        assertThat(ReviewSite.SINAGONG.isPostUrl(s)).isTrue();
        assertThat(ReviewSite.SINAGONG.isPostUrl("https://www.sinagong.co.kr/community/003001002/exam-reviews")).isFalse();
        assertThat(ReviewSite.SINAGONG.isPostUrl(s + "/comments/1168")).isFalse();   // 댓글 경로는 robots.txt 금지
        String m = "https://www.machuda.kr/story/649";
        assertThat(ReviewSite.of(m)).contains(ReviewSite.MACHUDA);
        assertThat(ReviewSite.MACHUDA.isPostUrl(m)).isTrue();
        assertThat(ReviewSite.MACHUDA.isPostUrl("https://www.machuda.kr/story")).isFalse();
        // 주소에 작성자가 없으므로 글마다 다른 작성자 구분값
        assertThat(ReviewSite.SINAGONG.authorKey(s)).isNotEqualTo(
                ReviewSite.SINAGONG.authorKey("https://www.sinagong.co.kr/community/003001002/exam-reviews/2114"));
    }

    @Test
    void 시나공_글은_본문만_읽고_게시판_이름과_글_제목과_응시일을_쓴다() {
        PostPage p = PostPageParser.parse(Jsoup.parse(SINAGONG_POST), ReviewSite.SINAGONG, TODAY, 5000);
        assertThat(p.text()).contains("하루 4시간씩").doesNotContain("쿠폰").doesNotContain("기출문제집");
        assertThat(p.title()).contains("컴퓨터활용능력 1급 실기").contains("합격 후기");
        assertThat(p.postedAt()).isEqualTo(LocalDate.of(2026, 9, 1));
    }

    @Test
    void 시나공_목록은_글_주소와_작성일을_읽고_제목_단어_검사_없이_통과한다() {
        List<ListingParser.ListingLink> links = ListingParser.parse(SINAGONG_LIST,
                "https://www.sinagong.co.kr/community/003001002/exam-reviews");
        List<ReviewLinkFilter.Candidate> found = ReviewLinkFilter.filter(links);
        assertThat(found).extracting(ReviewLinkFilter.Candidate::url).containsExactly(
                "https://www.sinagong.co.kr/community/003001002/exam-reviews/1808",
                "https://www.sinagong.co.kr/community/003001002/exam-reviews/1700");   // "감사합니다" 제목도 통과, 쪽 번호 링크는 제외
        assertThat(found.get(0).listedDate()).isEqualTo(LocalDate.of(2026, 3, 26));
        assertThat(found.get(1).listedDate()).isEqualTo(LocalDate.of(2021, 1, 5));
    }

    @Test
    void 맞추다_글은_main_본문과_머리의_작성일을_읽는다() {
        PostPage p = PostPageParser.parse(Jsoup.parse(MACHUDA_POST), ReviewSite.MACHUDA, TODAY, 5000);
        assertThat(p.text()).contains("하루 2시간씩").doesNotContain("메뉴");
        assertThat(p.title()).contains("산업안전기사 합격 수기");
        assertThat(p.postedAt()).isEqualTo(LocalDate.of(2026, 3, 5));
    }
}
