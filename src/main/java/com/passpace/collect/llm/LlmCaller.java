package com.passpace.collect.llm;

import java.util.Map;

/**
 * [용성 · 12-06] 후기 추출용 LLM 호출 계약. 실제 구현은 {@link AnthropicLlmCaller}, 테스트는 가짜 구현을 쓴다.
 *
 * 동건의 상담용 ClaudeClient 와는 키·모델·한도를 따로 쓴다 (passpace.collect.llm.*).
 */
public interface LlmCaller {

    /** 키가 있고 설정에서 켜져 있어 부를 수 있는가 */
    boolean isAvailable();

    /**
     * @param model        모델 이름 (예: claude-haiku-5-5)
     * @param systemPrompt 규칙
     * @param userContent  자격증·과목 목록·후기 본문
     * @param jsonSchema   구조화 출력 스키마 (additionalProperties: false 포함)
     * @return 응답 JSON 문자열과 토큰 수
     * @throws com.passpace.error.exception.LlmUnavailableException 호출 실패
     */
    LlmReply call(String model, String systemPrompt, String userContent, Map<String, Object> jsonSchema);

    /** 응답 1건 */
    record LlmReply(String text, long inputTokens, long outputTokens) {
    }
}
