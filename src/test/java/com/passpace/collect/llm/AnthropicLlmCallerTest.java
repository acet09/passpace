package com.passpace.collect.llm;

import com.anthropic.models.messages.MessageCreateParams;
import com.anthropic.models.messages.TextBlockParam;
import org.junit.jupiter.api.Test;

import java.util.List;
import java.util.Map;

import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.junit.jupiter.api.Assertions.assertTrue;

/** [용성 · 12-06 비용 절감] 시스템 프롬프트 캐시 표시와 요금 환산 입력 토큰 (네트워크 없음) */
class AnthropicLlmCallerTest {

    @Test
    void 시스템_프롬프트에_캐시_표시를_단다() {
        MessageCreateParams p = AnthropicLlmCaller.params("claude-haiku-5-5", "규칙", "후기", Map.of("type", "object"), 2000);
        List<TextBlockParam> system = p.system().orElseThrow().asTextBlockParams();
        assertEquals(1, system.size());
        assertEquals("규칙", system.get(0).text());
        assertTrue(system.get(0).cacheControl().isPresent());
    }

    @Test
    void 입력_토큰은_요금_기준으로_환산한다_캐시_쓰기_125배_읽기_01배() {
        assertEquals(100 + 1250 + 200, AnthropicLlmCaller.billedInput("claude-haiku-5-5", 100, 1000, 2000));
    }

    @Test
    void 소넷_55_의_캐시_읽기는_005배() {
        assertEquals(100 + 100, AnthropicLlmCaller.billedInput("claude-sonnet-5-5", 100, 0, 2000));
    }
}
