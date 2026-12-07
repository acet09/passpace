package com.passpace.collect.llm;

import com.fasterxml.jackson.databind.JsonNode;
import com.fasterxml.jackson.databind.ObjectMapper;

import java.util.ArrayList;
import java.util.List;

/**
 * [용성 · 12-06] LLM 응답(JSON)을 읽은 값. 아직 검증 전이다.
 * 모르는 값: 문자열 "UNKNOWN", 숫자 0, 근거 "".
 */
public record LlmReviewExtraction(
        boolean personalReview,
        String passed,
        String examType,
        String majorType,
        String majorEvidence,
        int prepDays,
        int dailyMinutes,
        double totalHours,
        String timeEvidence,
        List<Subject> subjects,
        String confidence
) {

    public record Subject(String subjectName, String difficulty, double studyHours, double ratioPercent, String evidence) {
    }

    private static final ObjectMapper MAPPER = new ObjectMapper();

    /** @throws IllegalArgumentException JSON 이 아니거나 필수 칸이 없을 때 */
    public static LlmReviewExtraction parse(String json) {
        JsonNode n;
        try {
            n = MAPPER.readTree(json);
        } catch (Exception e) {
            throw new IllegalArgumentException("LLM 응답이 JSON 이 아님", e);
        }
        if (n == null || !n.isObject() || !n.has("isPersonalReview"))
            throw new IllegalArgumentException("LLM 응답에 isPersonalReview 가 없음");
        List<Subject> subjects = new ArrayList<>();
        for (JsonNode s : n.path("subjects")) {
            subjects.add(new Subject(
                    s.path("subjectName").asText(""),
                    s.path("difficulty").asText("NORMAL"),
                    s.path("studyHours").asDouble(0),
                    s.path("ratioPercent").asDouble(0),
                    s.path("evidence").asText("")));
        }
        return new LlmReviewExtraction(
                n.path("isPersonalReview").asBoolean(false),
                n.path("passed").asText("UNKNOWN"),
                n.path("examType").asText("UNKNOWN"),
                n.path("majorType").asText("UNKNOWN"),
                n.path("majorEvidence").asText(""),
                n.path("prepDays").asInt(0),
                n.path("dailyMinutes").asInt(0),
                n.path("totalHours").asDouble(0),
                n.path("timeEvidence").asText(""),
                List.copyOf(subjects),
                n.path("confidence").asText("LOW"));
    }
}
