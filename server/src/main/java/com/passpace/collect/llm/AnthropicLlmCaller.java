package com.passpace.collect.llm;

import com.anthropic.client.AnthropicClient;
import com.anthropic.client.okhttp.AnthropicOkHttpClient;
import com.anthropic.core.JsonValue;
import com.anthropic.errors.AnthropicIoException;
import com.anthropic.errors.AnthropicServiceException;
import com.anthropic.errors.NotFoundException;
import com.anthropic.errors.PermissionDeniedException;
import com.anthropic.errors.RateLimitException;
import com.anthropic.errors.UnauthorizedException;
import com.anthropic.models.messages.CacheControlEphemeral;
import com.anthropic.models.messages.JsonOutputFormat;
import com.anthropic.models.messages.Message;
import com.anthropic.models.messages.MessageCreateParams;
import com.anthropic.models.messages.OutputConfig;
import com.anthropic.models.messages.StopReason;
import com.anthropic.models.messages.TextBlockParam;
import com.passpace.error.exception.LlmUnavailableException;
import org.slf4j.Logger;
import org.slf4j.LoggerFactory;
import org.springframework.beans.factory.annotation.Value;
import org.springframework.stereotype.Component;

import java.time.Duration;
import java.util.List;
import java.util.Map;
import java.util.stream.Collectors;

/**
 * [용성 · 12-06] 후기 추출 전용 Claude API 호출 (공식 Java SDK).
 *
 *  - 동건의 상담용 ClaudeClient 를 건드리지 않고 따로 둔다: 키·모델·사용 한도를 역할별로 나누기 위해서다.
 *  - 키: passpace.collect.llm.api-key (환경변수 PASSPACE_COLLECT_LLM_API_KEY 또는 application-local.yml, 저장소에 올리지 않음)
 *  - passpace.collect.llm.enabled=false 이거나 키가 없으면 isAvailable()=false → 재판정은 기존 규칙 추출만 쓴다
 */
@Component
public class AnthropicLlmCaller implements LlmCaller {

    private static final Logger log = LoggerFactory.getLogger(AnthropicLlmCaller.class);

    private final AnthropicClient client;   // 꺼져 있거나 키가 없으면 null
    private final long maxTokens;

    public AnthropicLlmCaller(@Value("${passpace.collect.llm.enabled:false}") boolean enabled,
                              @Value("${passpace.collect.llm.api-key:}") String apiKey,
                              @Value("${passpace.collect.llm.max-tokens:2000}") long maxTokens,
                              @Value("${passpace.collect.llm.timeout-seconds:60}") int timeoutSeconds) {
        this.maxTokens = maxTokens;
        if (!enabled || apiKey == null || apiKey.isBlank()) {
            this.client = null;
            log.info("후기 LLM 추출 꺼짐 (passpace.collect.llm.enabled={}, 키 {}). 재판정은 규칙 추출만 씁니다.",
                    enabled, apiKey == null || apiKey.isBlank() ? "없음" : "있음");
        } else {
            this.client = AnthropicOkHttpClient.builder()
                    .apiKey(apiKey.trim())
                    .timeout(Duration.ofSeconds(timeoutSeconds))
                    .build();
        }
    }

    @Override
    public boolean isAvailable() {
        return client != null;
    }

    @Override
    public LlmReply call(String model, String systemPrompt, String userContent, Map<String, Object> jsonSchema) {
        if (client == null) throw new LlmUnavailableException("후기 LLM 추출이 꺼져 있거나 키가 없음", null);
        long started = System.currentTimeMillis();
        MessageCreateParams params = params(model, systemPrompt, userContent, jsonSchema, maxTokens);
        try {
            Message response = client.messages().create(params);
            if (response.stopReason().filter(StopReason.REFUSAL::equals).isPresent())
                throw new LlmUnavailableException("LLM 이 이 후기에 답하지 않음(refusal)", null);
            String text = response.content().stream()
                    .flatMap(block -> block.text().stream())
                    .map(t -> t.text())
                    .collect(Collectors.joining());
            if (text.isBlank()) throw new LlmUnavailableException("LLM 응답이 비어 있음", null);
            long raw = response.usage().inputTokens();
            long write = response.usage().cacheCreationInputTokens().orElse(0L);
            long read = response.usage().cacheReadInputTokens().orElse(0L);
            long out = response.usage().outputTokens();
            long in = billedInput(model, raw, write, read);
            log.info("후기 LLM 추출 응답: model={}, elapsedMs={}, in={}, cacheWrite={}, cacheRead={}, out={}", model,
                    System.currentTimeMillis() - started, raw, write, read, out);
            return new LlmReply(text.strip(), in, out);
        } catch (LlmUnavailableException e) {
            throw e;
        } catch (UnauthorizedException | PermissionDeniedException e) {
            throw new LlmUnavailableException("추출용 API 키가 올바르지 않거나 권한 없음", e);
        } catch (NotFoundException e) {
            throw new LlmUnavailableException("모델 '" + model + "' 없음 - passpace.collect.llm 모델 이름 확인", e);
        } catch (RateLimitException e) {
            throw new LlmUnavailableException("Claude API 요청 한도 초과", e);
        } catch (AnthropicServiceException e) {
            throw new LlmUnavailableException("Claude API 오류 (" + e.statusCode() + ") - 크레딧·요청 형식 확인", e);
        } catch (AnthropicIoException e) {
            throw new LlmUnavailableException("Claude API 에 연결할 수 없음", e);
        } catch (RuntimeException e) {
            throw new LlmUnavailableException("Claude API 요청 실패", e);
        }
    }
    /**
     * [12-06 비용 절감] 시스템 프롬프트(규칙, 모든 후기에 같음)에 캐시 표시를 단다.
     * 5분 안에 다음 후기를 보면 그 부분은 입력 요금의 0.1배(Sonnet 5.5 는 0.05배)만 낸다.
     */
    static MessageCreateParams params(String model, String systemPrompt, String userContent,
                                      Map<String, Object> jsonSchema, long maxTokens) {
        JsonOutputFormat.Schema.Builder schema = JsonOutputFormat.Schema.builder();
        jsonSchema.forEach((key, value) -> schema.putAdditionalProperty(key, JsonValue.from(value)));
        OutputConfig output = OutputConfig.builder()
                .effort(OutputConfig.Effort.of("low"))
                .format(JsonOutputFormat.builder().schema(schema.build()).build())
                .build();
        return MessageCreateParams.builder()
                .model(model)
                .maxTokens(maxTokens)
                .systemOfTextBlockParams(List.of(TextBlockParam.builder()
                        .text(systemPrompt)
                        .cacheControl(CacheControlEphemeral.builder().build())
                        .build()))
                .outputConfig(output)
                .addUserMessage(userContent)
                .build();
    }

    /**
     * 요금 기준 입력 토큰: 캐시 안 쓴 입력 + 캐시 쓰기 × 1.25 + 캐시 읽기 × 0.1 (Sonnet·Opus 5.5 는 0.05).
     * REVIEW_LLM_EXTRACTIONS.input_tokens 에 이 값을 남겨 "토큰 × 단가" 로 실제 비용을 셀 수 있게 한다.
     */
    static long billedInput(String model, long input, long cacheWrite, long cacheRead) {
        double readRate = model != null && (model.contains("sonnet-5-5") || model.contains("opus-5-5")) ? 0.05 : 0.1;
        return input + Math.round(cacheWrite * 1.25) + Math.round(cacheRead * readRate);
    }
}
