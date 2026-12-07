package com.passpace.crawler;

import org.junit.jupiter.api.AfterEach;
import org.junit.jupiter.api.Test;

import java.util.List;

import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.junit.jupiter.api.Assertions.assertFalse;
import static org.junit.jupiter.api.Assertions.assertTrue;

class CollectFocusTest {

    @AfterEach
    void reset() {
        CollectFocus.set("", "");
    }

    @Test
    void 설정이_없으면_아무것도_거르지_않는다() {
        CollectFocus.set("", "");
        assertFalse(CollectFocus.active());
        assertTrue(CollectFocus.allowsCode("SQLD"));
        assertTrue(CollectFocus.allowsKeyword("정처기 합격 후기"));
        assertTrue(CollectFocus.allowsListing("https://velog.io/tags/sqld"));
    }

    @Test
    void 리눅스마스터만_남긴다() {
        CollectFocus.set("LINUX1, linux2", "리눅스마스터");
        assertTrue(CollectFocus.active());
        assertTrue(CollectFocus.allowsCode("LINUX1"));
        assertTrue(CollectFocus.allowsCode("LINUX2"));
        assertFalse(CollectFocus.allowsCode("SQLD"));
        assertFalse(CollectFocus.allowsCode(null));
        assertEquals(List.of("리눅스마스터 1급 합격 후기", "리눅스 마스터 2급 공부시간"),
                CollectFocus.keywords(List.of("리눅스마스터 1급 합격 후기", "SQLP 합격 후기", "리눅스 마스터 2급 공부시간")));
    }

    @Test
    void 목록_주소는_검색어가_들어간_것만() {
        CollectFocus.set("LINUX1,LINUX2", "리눅스마스터");
        assertTrue(CollectFocus.allowsListing(
                "https://velog.io/search?q=%EB%A6%AC%EB%88%85%EC%8A%A4%EB%A7%88%EC%8A%A4%ED%84%B0+2%EA%B8%89+%ED%95%A9%EA%B2%A9"));
        assertFalse(CollectFocus.allowsListing("https://www.sinagong.co.kr/community/003001001/exam-reviews"));
        assertFalse(CollectFocus.allowsListing("https://velog.io/search?q=SQLD"));
    }
}
