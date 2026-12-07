package com.passpace.collect.llm;

import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;

/**
 * [용성 · 12-06] 후기 추출 프롬프트와 응답 JSON 스키마.
 *
 * 원칙: LLM 은 본문에 적힌 것만 뽑고, 값마다 본문에서 그대로 복사한 짧은 근거 구절을 붙인다.
 *       근거가 본문에 정말 있는지, 숫자가 범위 안인지는 Java({@link LlmExtractionValidator})가 다시 확인한다.
 *       모르는 값: 문자열은 "UNKNOWN", 숫자는 0, 근거는 "" (구조화 출력에 null 을 쓰지 않는다).
 */
public final class ReviewExtractionPrompt {

    private ReviewExtractionPrompt() {
    }

    public static final String SYSTEM = """
            너는 한국어 자격증 시험 후기에서 정보를 뽑는 추출기다. 본문에 적힌 사실만 뽑고 추측하지 않는다.

            규칙
            1. isPersonalReview: 글쓴이 본인이 그 시험에 응시한 경험을 쓴 글이면 true.
               공부법 안내, 시험 소개, 책·강의 광고, 요약 정리본, 다른 사람 이야기만 있는 글이면 false.
               짧은 글이라도 본인의 공부 기간·방법·결과(점수, 합격 여부)가 있으면 true.
            2. passed: 합격 "PASS", 불합격 "FAIL", 알 수 없으면 "UNKNOWN".
            3. examType: 필기 "WRITTEN", 실기 "PRACTICAL", 알 수 없으면 "UNKNOWN".
            4. majorType: 글쓴이의 배경으로 판단한다.
               - "MAJOR": 관련 학과 전공(예: 컴퓨터공학과, 소프트웨어학과), 또는 그 분야 현직·경력자
               - "NON_MAJOR": 비전공, 관련 없는 학과, 관련 경력 없음
               - "UNKNOWN": 글에 배경이 없음. 제목이나 태그에 '비전공자 추천' 같은 말만 있고 본인 이야기가 아니면 UNKNOWN
               majorEvidence 에는 판단 근거가 된 본문 구절을 고치지 말고 그대로 30자 안으로 복사한다.
            5. 시간: prepDays(준비 기간, 일), dailyMinutes(하루 공부시간, 분), totalHours(총 공부시간, 시간).
               본문에 직접 적힌 값만 넣고 계산하지 않는다. "2주"는 prepDays 14, "하루 3시간"은 dailyMinutes 180.
               모르면 0. timeEvidence 에 근거 구절을 그대로 복사한다.
            6. subjects: 아래 [과목 목록]에 있는 과목만, 목록의 이름 그대로 쓴다. 글에서 그 과목을 직접 언급한 경우만 넣는다.
               - difficulty: 어렵다·헷갈렸다·과락 위기·가장 오래 걸렸다 → "HARD", 쉽다·금방·거저 → "EASY",
                 언급만 있고 난이도 표현이 없으면 "NORMAL"
                 HARD·EASY 는 그 과목에 대한 난이도 표현이 evidence 안에 함께 있어야 한다.
                 evidence 에는 과목 이름(또는 줄임말)과 난이도 표현("어려웠다", "헷갈렸다", "쉬웠다" 등)이 함께 들어간 구절을 복사한다.
                 지식이 부족했다·낯설었다·감점이 많았다·과락 위기 → "HARD", 점수 따기 쉬웠다·다 맞았다 → "EASY"
                 시험 전체 난이도, "기출은 어려웠다" 같은 일반 이야기, "전공자에게 유리" 같은 말은 과목 난이도가 아니다 → "NORMAL"
               - studyHours: 그 과목에 쓴 시간이 적혀 있으면 시간 단위 숫자, 없으면 0
               - ratioPercent: 글쓴이가 그 과목에 쓴 공부 비중(%)을 직접 적은 경우만 숫자 (예: "실무에 공부시간의 70%"), 없으면 0.
                 시험 배점·문항 비중(이론 30점·실무 70점, 20문항·80문항)은 공부 비중이 아니므로 0. evidence 에 그 % 숫자를 함께 복사한다.
               - evidence: 그 과목 언급 구절을 본문에서 그대로 40자 안으로 복사
               - studyTip: 글쓴이가 그 과목을 어떻게 공부했는지(순서·반복 방법·요령) 본문 내용을 40자 안으로 요약. 없으면 ""
                 교재·강의·강사·사이트·앱 이름은 쓰지 않는다 (예: "OO 책으로" → "요약서로", "OO 인강" → "인강으로")
               옛 과목명·줄임말(DB, 전산기구조 등)은 목록에서 가장 가까운 과목으로 맞춘다. 맞출 과목이 없으면 넣지 않는다.
            7. studyMethod: 글쓴이의 공부 방식. 개념·이론서 위주 "THEORY", 기출 문제 위주 "PAST_EXAM",
               이론과 기출을 함께 "BALANCED", 알 수 없으면 "UNKNOWN". methodEvidence 에 근거 구절을 그대로 40자 안으로 복사한다.
            8. confidence: 위 판단이 본문 근거로 분명하면 "HIGH", 일부 애매하면 "MEDIUM", 많이 애매하면 "LOW".
            """;

    /**
     * @param certName 자격증 이름
     * @param subjects 그 자격증의 과목 이름 (CERTIFICATION_SUBJECTS.subject_name)
     */
    /**
     * [12-06 비용 절감] 같은 모델에 한 번 더 물을 때 붙이는 안내. 원래 질문 뒤에 붙이므로 시스템 프롬프트 캐시는 그대로 맞는다.
     *
     * @param issues 앞선 답에서 검증이 버린 값과 이유 (비어 있으면 형식 오류)
     */
    public static String retryContent(String userContent, List<String> issues) {
        String why = issues.isEmpty()
                ? "앞선 답이 JSON 형식에 맞지 않았다. 스키마대로 다시 답하라."
                : "앞선 답에서 아래 값은 본문에서 근거를 찾지 못해 버렸다.\n- " + String.join("\n- ", issues)
                  + "\n근거(evidence)는 본문 문장을 그대로 복사하고, 본문에서 확인되지 않는 값은 0 또는 UNKNOWN 으로 답하라.";
        return userContent + "\n\n[다시 확인] " + why;
    }

    public static String userContent(String certName, List<String> subjects, String title, String text) {
        return "[자격증] " + certName + "\n"
                + "[과목 목록] " + String.join(" | ", subjects) + "\n"
                + "[제목] " + (title == null ? "" : title) + "\n"
                + "[본문]\n" + (text == null ? "" : text);
    }

    /** 구조화 출력 스키마. 과목 이름은 목록 안에서만 고르게 enum 으로 묶는다 */
    public static Map<String, Object> schema(List<String> subjects) {
        Map<String, Object> subjectProps = new LinkedHashMap<>();
        subjectProps.put("subjectName", subjects.isEmpty()
                ? Map.of("type", "string")
                : Map.of("type", "string", "enum", subjects));
        subjectProps.put("difficulty", Map.of("type", "string", "enum", List.of("HARD", "NORMAL", "EASY")));
        subjectProps.put("studyHours", Map.of("type", "number"));
        subjectProps.put("ratioPercent", Map.of("type", "number"));
        subjectProps.put("evidence", Map.of("type", "string"));
        subjectProps.put("studyTip", Map.of("type", "string"));
        Map<String, Object> subjectItem = Map.of(
                "type", "object",
                "properties", subjectProps,
                "required", List.of("subjectName", "difficulty", "studyHours", "ratioPercent", "evidence", "studyTip"),
                "additionalProperties", false);

        Map<String, Object> props = new LinkedHashMap<>();
        props.put("isPersonalReview", Map.of("type", "boolean"));
        props.put("passed", Map.of("type", "string", "enum", List.of("PASS", "FAIL", "UNKNOWN")));
        props.put("examType", Map.of("type", "string", "enum", List.of("WRITTEN", "PRACTICAL", "UNKNOWN")));
        props.put("majorType", Map.of("type", "string", "enum", List.of("MAJOR", "NON_MAJOR", "UNKNOWN")));
        props.put("majorEvidence", Map.of("type", "string"));
        props.put("prepDays", Map.of("type", "integer"));
        props.put("dailyMinutes", Map.of("type", "integer"));
        props.put("totalHours", Map.of("type", "number"));
        props.put("timeEvidence", Map.of("type", "string"));
        props.put("subjects", Map.of("type", "array", "items", subjectItem));
        props.put("studyMethod", Map.of("type", "string", "enum", List.of("THEORY", "PAST_EXAM", "BALANCED", "UNKNOWN")));
        props.put("methodEvidence", Map.of("type", "string"));
        props.put("confidence", Map.of("type", "string", "enum", List.of("HIGH", "MEDIUM", "LOW")));
        return Map.of(
                "type", "object",
                "properties", props,
                "required", List.copyOf(props.keySet()),
                "additionalProperties", false);
    }
}
