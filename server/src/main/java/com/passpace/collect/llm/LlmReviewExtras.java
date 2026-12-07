package com.passpace.collect.llm;

import com.fasterxml.jackson.databind.JsonNode;
import com.fasterxml.jackson.databind.ObjectMapper;
import com.passpace.constant.StudyMethod;

import java.util.Collections;
import java.util.LinkedHashMap;
import java.util.LinkedHashSet;
import java.util.List;
import java.util.Map;
import java.util.Set;

/**
 * [용성 · 12-06 3차] LLM 응답에서 기존 표에 칸이 없는 추가 정보(학습 방식·과목별 공부법)를 검증해 모은다.
 * REVIEW_LLM_EXTRACTIONS.extra_json 에 저장해 두고, 나중에 학습전략(근거 묶음)·도커 DB 로 옮길 때 쓴다.
 *
 * - studyMethod: 근거 구절이 본문에 있을 때만
 * - subjectTips: 과목 목록 안의 과목만, LLM 요약(원문 아님)
 * - 교재·강의 이름은 상업성 문제로 모으지 않는다 (12-06 용성 결정)
 */
public record LlmReviewExtras(StudyMethod studyMethod, Map<String, String> subjectTips) {

    private static final ObjectMapper MAPPER = new ObjectMapper();
    static final int MAX_TIP = 60;

    public static final LlmReviewExtras EMPTY = new LlmReviewExtras(null, Map.of());

    public boolean isEmpty() {
        return studyMethod == null && subjectTips.isEmpty();
    }

    /** LLM 응답 JSON 에서 추가 정보를 뽑아 검증한다. JSON 이 이상하면 빈 값 */
    public static LlmReviewExtras from(String json, String title, String text, List<String> subjectNames) {
        JsonNode n;
        try {
            n = MAPPER.readTree(json);
        } catch (Exception e) {
            return EMPTY;
        }
        if (n == null || !n.isObject()) return EMPTY;
        String body = LlmExtractionValidator.normalize((title == null ? "" : title) + "\n" + (text == null ? "" : text));

        StudyMethod method = StudyMethod.fromCode(n.path("studyMethod").asText(""));
        if (method != null && !LlmExtractionValidator.found(n.path("methodEvidence").asText(""), body)) method = null;

        Set<String> allowed = new LinkedHashSet<>(subjectNames);
        Map<String, String> tips = new LinkedHashMap<>();
        for (JsonNode s : n.path("subjects")) {
            String subject = s.path("subjectName").asText("");
            String tip = s.path("studyTip").asText("").strip();
            if (!allowed.contains(subject) || tip.isEmpty() || tips.containsKey(subject)) continue;
            tips.put(subject, tip.length() > MAX_TIP ? tip.substring(0, MAX_TIP) : tip);
        }
        return new LlmReviewExtras(method, Collections.unmodifiableMap(tips));
    }

    /** extra_json 칸에 넣을 JSON. 비어 있으면 null */
    public String toJson() {
        if (isEmpty()) return null;
        Map<String, Object> m = new LinkedHashMap<>();
        if (studyMethod != null) m.put("studyMethod", studyMethod.name());
        if (!subjectTips.isEmpty()) m.put("subjectTips", new LinkedHashMap<>(subjectTips));
        try {
            return MAPPER.writeValueAsString(m);
        } catch (Exception e) {
            return null;
        }
    }
}
