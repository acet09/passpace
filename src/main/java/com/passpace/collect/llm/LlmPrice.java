package com.passpace.collect.llm;

import java.util.Map;

/**
 * [용성 · 12-06 비용 절감] 관리자 화면에 보여 줄 추정 비용용 단가 (USD / 100만 토큰, 2026-11 기준 표준 요금).
 * 단가가 바뀌면 여기만 고친다. 목록에 없는 모델은 0 으로 센다 (추정값이므로 화면에 "약"으로 표시).
 * input_tokens 는 AnthropicLlmCaller.billedInput 으로 캐시 할인을 이미 반영한 값이다.
 */
public final class LlmPrice {

    private static final String HAIKU = "claude-haiku-5-5";
    private static final Map<String, double[]> PER_MILLION = Map.of(
            "claude-haiku-5-5", new double[]{0.10, 0.50},
            "claude-sonnet-5-5", new double[]{2.00, 10.00});

    private LlmPrice() {
    }

    /**
     * 처리 기록 1줄(또는 같은 모델·재확인 여부 묶음)의 비용.
     * 예전 UPPER 방식으로 상위 모델이 다시 본 줄은 1차(Haiku)+2차 토큰이 합쳐 있으므로 절반을 Haiku 단가로 센다.
     * RETRY 방식은 두 번 다 같은 모델이라 그대로 센다.
     */
    public static double usd(String model, boolean rechecked, long inputTokens, long outputTokens) {
        if (rechecked && model != null && !HAIKU.equals(model) && PER_MILLION.containsKey(model)) {
            long hi = inputTokens / 2, ho = outputTokens / 2;
            return usd(HAIKU, hi, ho) + usd(model, inputTokens - hi, outputTokens - ho);
        }
        return usd(model, inputTokens, outputTokens);
    }

    public static double usd(String model, long inputTokens, long outputTokens) {
        double[] p = model == null ? null : PER_MILLION.get(model);
        if (p == null) return 0;
        return (inputTokens * p[0] + outputTokens * p[1]) / 1_000_000d;
    }
}
