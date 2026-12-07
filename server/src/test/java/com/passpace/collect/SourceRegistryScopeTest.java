package com.passpace.collect;

import com.passpace.crawler.SourceRegistry;
import org.junit.jupiter.api.Test;
import org.junit.jupiter.api.io.TempDir;

import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.nio.file.Path;
import java.util.ArrayList;
import java.util.List;

import static org.assertj.core.api.Assertions.assertThat;

/** [12-07] 산업안전기사·전산회계는 IT 자격증이 아니라 수집 대상에서 뺐다: 기본 검색어에도, 기존 PC 의 검색어 파일에도 남지 않는다 */
class SourceRegistryScopeTest {

    static List<String> all(SourceRegistry r) {
        List<String> out = new ArrayList<>(r.listings());
        out.addAll(r.tistoryKeywords());
        out.addAll(r.naverKeywords());
        return out;
    }

    @Test
    void 처음_설치한_PC_의_기본_검색어에_없다(@TempDir Path dir) {
        List<String> words = all(new SourceRegistry(dir.toString()));
        assertThat(words).isNotEmpty();
        assertThat(words).noneMatch(w -> w.contains("산업안전") || w.contains("산안기") || w.contains("전산회계"));
        assertThat(words).anyMatch(w -> w.contains("컴활 2급"));   // 같은 묶음으로 넣었던 컴활 2급은 남는다
    }

    @Test
    void 기존_PC_의_검색어_파일에_남아_있으면_서버_시작_때_지운다(@TempDir Path dir) throws Exception {
        new SourceRegistry(dir.toString());   // 파일과 표시 파일을 만든다
        Files.writeString(dir.resolve("naver_keywords.txt"), "# 네이버\n산업안전기사 합격 후기\n전산회계 1급 독학 합격\nSQLD 합격 후기\n",
                StandardCharsets.UTF_8);
        Files.writeString(dir.resolve("tistory_search_keywords.txt"), "# 티스토리\n산안기 독학 합격\nADsP 합격 후기\n",
                StandardCharsets.UTF_8);
        Files.writeString(dir.resolve("review_discovery_sources.txt"),
                "# 목록\nhttps://velog.io/search?q=산업안전기사 합격\nhttps://velog.io/search?q=SQLD 합격\n", StandardCharsets.UTF_8);

        SourceRegistry again = new SourceRegistry(dir.toString());
        assertThat(again.naverKeywords()).contains("SQLD 합격 후기").noneMatch(w -> w.contains("산업안전") || w.contains("전산회계"));
        assertThat(again.tistoryKeywords()).contains("ADsP 합격 후기").noneMatch(w -> w.contains("산안기"));
        assertThat(again.listings()).contains("https://velog.io/search?q=SQLD 합격").noneMatch(w -> w.contains("산업안전"));
        // 파일에서도 지워져 다음 실행·다른 화면에서도 보이지 않는다
        assertThat(Files.readString(dir.resolve("naver_keywords.txt"), StandardCharsets.UTF_8)).doesNotContain("산업안전", "전산회계");
    }
}
