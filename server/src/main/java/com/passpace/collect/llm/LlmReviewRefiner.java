package com.passpace.collect.llm;

import com.passpace.collect.llm.LlmCaller.LlmReply;
import com.passpace.collect.llm.LlmExtractionValidator.Difficulty;
import com.passpace.collect.llm.LlmExtractionValidator.ValidSubject;
import com.passpace.collect.llm.LlmExtractionValidator.Validated;
import com.passpace.constant.MajorType;
import com.passpace.domain.ExtractedReview;
import com.passpace.error.exception.LlmUnavailableException;
import com.passpace.service.SubjectStudyExtractor.Mention;
import com.passpace.service.SubjectStudyExtractor.MentionType;
import org.slf4j.Logger;
import org.slf4j.LoggerFactory;
import org.springframework.beans.factory.annotation.Autowired;
import org.springframework.beans.factory.annotation.Value;
import org.springframework.stereotype.Service;

import java.util.ArrayList;
import java.util.LinkedHashSet;
import java.util.List;
import java.util.Set;
import java.util.stream.Collectors;

/**
 * [용성 · 12-06] 규칙 추출 결과를 LLM 으로 보정한다.
 *
 *  1차: 싼 모델(기본 claude-haiku-5-5)로 모든 후기를 본다.
 *  2차: [12-06 비용 절감] Java 검증에서 값이 많이 버려졌으면 같은 모델에 버린 값을 알려 주고 한 번 더 묻는다 (RecheckMode).
 *  실패: 키가 없거나 호출이 실패하면 규칙 추출 결과를 그대로 쓴다 (수집은 멈추지 않는다).
 *
 * 원문은 저장하지 않는다. 저장되는 근거는 "LLM 판정" 같은 요약 표시뿐이다.
 */
@Service
public class LlmReviewRefiner {

    private static final Logger log = LoggerFactory.getLogger(LlmReviewRefiner.class);
    private static final int EVIDENCE_MAX = 480;

    /**
     * [12-06 비용 절감] 1차 답이 애매할 때 다시 보는 방식.
     *  - RETRY (기본): 같은 모델에 버린 값을 알려 주고 한 번 더 묻는다. 상위 모델의 약 1/20 비용.
     *                  확신이 낮은(LOW) "후기 아님" 판정으로는 후기를 빼지 않는다 (규칙 판정에 맡김).
     *  - UPPER: 예전 방식. recheck-model(Sonnet)로 다시 본다. 재확인 비용이 전체 LLM 비용의 약 74%였다.
     *  - OFF: 다시 보지 않는다. 검증이 버린 값은 규칙 값으로 남는다.
     */
    public enum RecheckMode { RETRY, UPPER, OFF }

    private final LlmCaller caller;
    private final String primaryModel;
    private final String recheckModel;
    private final RecheckMode mode;

    /** 예전 방식(UPPER). 테스트용 */
    public LlmReviewRefiner(LlmCaller caller, String primaryModel, String recheckModel) {
        this(caller, primaryModel, recheckModel, RecheckMode.UPPER.name());
    }

    @Autowired
    public LlmReviewRefiner(LlmCaller caller,
                            @Value("${passpace.collect.llm.model:claude-haiku-5-5}") String primaryModel,
                            @Value("${passpace.collect.llm.recheck-model:claude-sonnet-5-5}") String recheckModel,
                            @Value("${passpace.collect.llm.recheck-mode:RETRY}") String recheckMode) {
        this.caller = caller;
        this.primaryModel = primaryModel;
        this.recheckModel = recheckModel == null ? "" : recheckModel.trim();
        this.mode = parseMode(recheckMode);
    }

    private static RecheckMode parseMode(String value) {
        if (value == null || value.isBlank()) return RecheckMode.RETRY;
        try {
            return RecheckMode.valueOf(value.trim().toUpperCase(java.util.Locale.ROOT));
        } catch (IllegalArgumentException e) {
            log.warn("passpace.collect.llm.recheck-mode='{}' 를 모름 → RETRY 로 돈다 (RETRY·UPPER·OFF)", value);
            return RecheckMode.RETRY;
        }
    }

    public boolean isAvailable() {
        return caller.isAvailable();
    }

    /**
     * 보정 결과.
     *
     * @param used           LLM 결과를 썼는가 (false 면 review·mentions 는 규칙 결과 그대로)
     * @param personalReview LLM 이 본 개인 응시 후기 여부 (used=false 면 null)
     * @param model          최종으로 쓴 모델
     * @param rechecked      한 번 더 물었는가 (RETRY: 같은 모델, UPPER: 상위 모델)
     */
    public record Outcome(boolean used, ExtractedReview review, List<Mention> mentions, Boolean personalReview,
                          String model, boolean rechecked, long inputTokens, long outputTokens,
                          List<String> issues, String failReason, LlmReviewExtras extras) {

        /** 추가 정보 없이 만든다 (실패·꺼짐) */
        public Outcome(boolean used, ExtractedReview review, List<Mention> mentions, Boolean personalReview,
                       String model, boolean rechecked, long inputTokens, long outputTokens,
                       List<String> issues, String failReason) {
            this(used, review, mentions, personalReview, model, rechecked, inputTokens, outputTokens, issues, failReason,
                    LlmReviewExtras.EMPTY);
        }
    }

    public Outcome refine(String certName, List<String> subjectNames, String title, String text,
                          ExtractedReview rule, List<Mention> ruleMentions) {
        if (!caller.isAvailable()) {
            return new Outcome(false, rule, ruleMentions, null, null, false, 0, 0, List.of(), "LLM 꺼짐");
        }
        String user = ReviewExtractionPrompt.userContent(certName, subjectNames, title, text);
        var schema = ReviewExtractionPrompt.schema(subjectNames);
        long in = 0, out = 0;

        Validated first = null;
        String firstText = null;
        String firstError = null;
        try {
            LlmReply reply = caller.call(primaryModel, ReviewExtractionPrompt.SYSTEM, user, schema);
            in += reply.inputTokens();
            out += reply.outputTokens();
            first = LlmExtractionValidator.validate(LlmReviewExtraction.parse(reply.text()), title, text, subjectNames);
            firstText = reply.text();
        } catch (IllegalArgumentException e) {
            firstError = e.getMessage();                 // 응답 형식 오류 → 다시 묻는다
        } catch (LlmUnavailableException e) {
            return new Outcome(false, rule, ruleMentions, null, null, false, in, out, List.of(), e.getMessage());
        }

        Validated chosen = first;
        String chosenText = firstText;
        String model = primaryModel;
        boolean rechecked = false;
        boolean upper = mode == RecheckMode.UPPER && !recheckModel.isEmpty() && !recheckModel.equals(primaryModel);
        boolean retry = mode == RecheckMode.RETRY;
        boolean wantRecheck = upper ? first == null || first.needsRecheck()
                : retry && (first == null || first.droppedMany());   // 확신만 낮은 답은 같은 모델이 다시 봐도 같다
        if (wantRecheck && (upper || retry)) {
            String againModel = upper ? recheckModel : primaryModel;
            String againUser = upper ? user
                    : ReviewExtractionPrompt.retryContent(user, first == null ? List.of() : first.issues());
            try {
                LlmReply reply = caller.call(againModel, ReviewExtractionPrompt.SYSTEM, againUser, schema);
                in += reply.inputTokens();
                out += reply.outputTokens();
                Validated second = LlmExtractionValidator.validate(
                        LlmReviewExtraction.parse(reply.text()), title, text, subjectNames);
                if (first == null || second.issues().size() <= first.issues().size()) {
                    chosen = second;
                    chosenText = reply.text();
                    model = againModel;
                }
                rechecked = true;
            } catch (IllegalArgumentException | LlmUnavailableException e) {
                log.info("재처리 실패({}), 1차 결과 사용: {}", mode, e.getMessage());
            }
        }
        if (chosen == null) {
            return new Outcome(false, rule, ruleMentions, null, null, rechecked, in, out, List.of(),
                    "LLM 응답 형식 오류: " + firstError);
        }
        LlmReviewExtras extras = LlmReviewExtras.from(chosenText, title, text, subjectNames);
        ExtractedReview merged = merge(rule, chosen, model, extras);
        List<Mention> mentions = mentions(chosen, ruleMentions, model);
        Boolean personal = chosen.personalReview();
        if (mode != RecheckMode.UPPER && !personal && chosen.lowConfidence()) {
            personal = null;   // 확신이 낮은 "후기 아님"으로는 빼지 않는다 (예전엔 상위 모델이 다시 봤던 경우)
        }
        return new Outcome(true, merged, mentions, personal, model, rechecked, in, out,
                chosen.issues(), null, extras);
    }

    /** 규칙 결과 위에 검증을 통과한 LLM 값만 덮는다. 응시 연도·회차·학습 방식·인증 여부는 규칙 값을 쓴다 */
    static ExtractedReview merge(ExtractedReview rule, Validated v, String model) {
        return merge(rule, v, model, LlmReviewExtras.EMPTY);
    }

    /** [3차] 학습 방식은 규칙 값이 없을 때만 LLM 값(근거 확인됨)으로 채운다 */
    static ExtractedReview merge(ExtractedReview rule, Validated v, String model, LlmReviewExtras extras) {
        MajorType major = v.majorType() != null ? v.majorType()
                : majorDroppedForEvidence(v) ? rule.majorType() : null;
        String subjects = v.subjects().isEmpty() ? rule.studySubjects()
                : v.subjects().stream().map(ValidSubject::subjectName).collect(Collectors.joining(","));
        String evidence = summary(rule.evidenceText(), v, model);
        return new ExtractedReview(
                v.passed() != null ? v.passed() : rule.passed(),
                v.examType() != null ? v.examType() : rule.examType(),
                rule.examYear(),
                rule.roundNo(),
                major,
                v.prepDays() != null ? v.prepDays() : rule.prepDays(),
                v.dailyMinutes() != null ? v.dailyMinutes() : rule.dailyMinutes(),
                v.totalHours() != null ? v.totalHours() : rule.totalHours(),
                subjects,
                rule.studyMethod() != null ? rule.studyMethod() : extras.studyMethod(),
                rule.proof(),
                evidence);
    }

    /** LLM 이 전공을 말했지만 근거가 없어 버린 경우 → 규칙 값을 그대로 둔다. LLM 이 "모름"이라고 했으면 규칙 값도 쓰지 않는다 */
    private static boolean majorDroppedForEvidence(Validated v) {
        return v.issues().stream().anyMatch(s -> s.startsWith("전공 근거"));
    }

    /** LLM 과목 언급을 먼저, 그다음 LLM 이 다루지 않은 규칙 언급을 붙인다 (같은 과목·종류는 한 번만) */
    static List<Mention> mentions(Validated v, List<Mention> ruleMentions, String model) {
        List<Mention> out = new ArrayList<>();
        String note = "LLM 판정 (" + model + ")";
        for (ValidSubject s : v.subjects()) {
            if (s.studyHours() != null)
                out.add(new Mention(s.subjectName(), MentionType.HOURS, s.studyHours(), null, false, note));
            if (s.ratioPercent() != null)
                out.add(new Mention(s.subjectName(), MentionType.RATIO, null, s.ratioPercent(), false, note));
            if (s.difficulty() == Difficulty.HARD)
                out.add(new Mention(s.subjectName(), MentionType.DIFFICULT, null, null, false, note));
            if (s.difficulty() == Difficulty.EASY)
                out.add(new Mention(s.subjectName(), MentionType.EASY, null, null, false, note));
        }
        Set<String> keys = new LinkedHashSet<>();
        out.forEach(m -> keys.add(m.subjectName() + "|" + m.type()));
        if (ruleMentions != null) {
            for (Mention m : ruleMentions) {
                if (keys.add(m.subjectName() + "|" + m.type())) out.add(m);
            }
        }
        return List.copyOf(out);
    }

    private static String summary(String ruleEvidence, Validated v, String model) {
        StringBuilder sb = new StringBuilder();
        if (ruleEvidence != null && !ruleEvidence.isBlank()) sb.append(ruleEvidence.strip()).append(" | ");
        sb.append("LLM 보정(").append(model).append("): ");
        sb.append("전공 ").append(v.majorType() == null ? "모름" : v.majorType().getLabel());
        if (v.prepDays() != null) sb.append(", 준비 ").append(v.prepDays()).append("일");
        if (v.dailyMinutes() != null) sb.append(", 하루 ").append(v.dailyMinutes()).append("분");
        if (v.totalHours() != null) sb.append(", 총 ").append(v.totalHours().stripTrailingZeros().toPlainString()).append("시간");
        List<String> hard = v.subjects().stream().filter(s -> s.difficulty() == Difficulty.HARD)
                .map(ValidSubject::subjectName).toList();
        if (!hard.isEmpty()) sb.append(", 어려운 과목 ").append(String.join("·", hard));
        String s = sb.toString();
        return s.length() > EVIDENCE_MAX ? s.substring(0, EVIDENCE_MAX) : s;
    }
}
