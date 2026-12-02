package com.passpace.service;

import com.passpace.constant.ExamType;
import com.passpace.domain.StudyReference;
import com.passpace.dto.cert.CertificationViews.CertDetail;
import com.passpace.dto.cert.CertificationViews.CertSummary;
import com.passpace.dto.cert.CertificationViews.ExamInfo;
import com.passpace.dto.cert.CertificationViews.NextEvent;
import com.passpace.dto.cert.CertificationViews.PassRate;
import com.passpace.repository.StudyReferenceQuery;
import org.slf4j.Logger;
import org.slf4j.LoggerFactory;
import org.springframework.stereotype.Service;

import java.util.ArrayList;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;

/**
 * [동건 · 12-02] 상담 도우미에 보여 줄 "자격증 정보" 글 (기획안 미구현 #10 자격증 정보 질문 답변, #5 자격증 추천).
 *
 * 지원 자격증 정보 메뉴와 같은 DB 값(용성의 {@link CertificationInfoService})을 글로 옮긴다.
 * 시행기관·응시자격·응시료·문항 수·시험 시간·합격 기준·최근 합격률·다음 일정·합격 후기 참고 공부시간.
 * LLM 은 이 글의 숫자만 말할 수 있다 (NumberGuard). 값이 없는 칸은 적지 않는다 (지어내지 않음).
 *
 * DB 값은 자주 바뀌지 않으므로 {@value #CACHE_MILLIS}ms 동안 만든 글을 다시 쓴다.
 */
@Service
public class ChatCertFacts {

    private static final Logger log = LoggerFactory.getLogger(ChatCertFacts.class);
    private static final long CACHE_MILLIS = 10 * 60 * 1000L;
    private static final int TEXT = 160;

    /** 시험 구분별 합격 후기 참고 공부시간 */
    public record Reference(String examTypeLabel, double hours, int sampleCount, boolean verified) {
    }

    private final CertificationInfoService infoService;
    private final StudyReferenceQuery referenceQuery;
    private volatile String cached;
    private volatile long cachedAt;

    public ChatCertFacts(CertificationInfoService infoService, StudyReferenceQuery referenceQuery) {
        this.infoService = infoService;
        this.referenceQuery = referenceQuery;
    }

    /** 자격증 정보 글. 읽지 못하면 null (그 자료 없이 답한다). */
    public String text() {
        long now = System.currentTimeMillis();
        String current = cached;
        if (current != null && now - cachedAt < CACHE_MILLIS) return current;
        try {
            List<CertDetail> details = new ArrayList<>();
            Map<Long, List<Reference>> references = new LinkedHashMap<>();
            for (CertSummary summary : infoService.list(null, null)) {
                CertDetail detail = infoService.detail(summary.certificationId()).orElse(null);
                if (detail == null) continue;
                details.add(detail);
                references.put(summary.certificationId(), references(detail));
            }
            if (details.isEmpty()) return null;
            String text = describe(details, references, ChatAssistant.GOAL_NAMES);
            cached = text;
            cachedAt = now;
            return text;
        } catch (RuntimeException e) {
            log.warn("자격증 정보를 읽지 못해 그 자료 없이 답합니다: {}", e.getMessage());
            return null;
        }
    }

    private List<Reference> references(CertDetail detail) {
        List<Reference> list = new ArrayList<>();
        for (ExamInfo exam : detail.exams()) {
            ExamType type = ExamType.fromCode(exam.examType());
            if (type == null) continue;
            StudyReference ref = referenceQuery.find(detail.basic().certificationId(), type, null).orElse(null);
            if (ref != null && ref.totalHours() > 0)
                list.add(new Reference(exam.examTypeLabel(), ref.totalHours(), ref.sampleCount(), ref.verified()));
        }
        return list;
    }

    /** Spring·DB 없이 테스트할 수 있는 글 만들기 */
    static String describe(List<CertDetail> details, Map<Long, List<Reference>> references, List<String> planGoals) {
        StringBuilder sb = new StringBuilder();
        for (CertDetail d : details) {
            CertSummary b = d.basic();
            boolean planned = planGoals.stream().anyMatch(g -> g.startsWith(b.name()));
            sb.append("● ").append(b.name());
            List<String> head = new ArrayList<>();
            add(head, "분야", b.category());
            add(head, "종류", b.certType());
            add(head, "시행기관", b.issuingOrg());
            if (!head.isEmpty()) sb.append(" (").append(String.join(", ", head)).append(")");
            sb.append(" / 이 앱의 학습계획: ").append(planned ? "만들 수 있음" : "아직 만들 수 없음 (정보만 제공)").append("\n");
            line(sb, "소개", b.summary());
            line(sb, "응시자격", d.eligibility());
            for (ExamInfo e : d.exams()) {
                List<String> parts = new ArrayList<>();
                if (e.fee() != null) parts.add("응시료 " + String.format("%,d", e.fee()) + "원");
                if (e.questionCount() != null) parts.add(e.questionCount() + "문항");
                if (e.durationMinutes() != null) parts.add("시험 시간 " + StudyProgressBrief.minutes(e.durationMinutes()));
                add(parts, "방식", e.method());
                add(parts, "합격 기준", e.passCriteria());
                if (e.subjects() != null && !e.subjects().isEmpty())
                    parts.add("과목 " + e.subjects().size() + "개: " + String.join(", ", e.subjects()));
                if (!parts.isEmpty())
                    sb.append("  · ").append(e.examTypeLabel() == null ? e.examType() : e.examTypeLabel())
                            .append(": ").append(String.join(" / ", parts)).append("\n");
            }
            List<String> rates = new ArrayList<>();
            for (PassRate r : d.passRates()) {
                if (r.passRate() == null) continue;
                rates.add(r.examYear() + "년 " + (r.roundNo() == null ? "" : r.roundNo() + "회 ")
                        + (r.examTypeLabel() == null ? "" : r.examTypeLabel() + " ")
                        + AnswerComposer.num(Math.round(r.passRate() * 10) / 10.0) + "%");
            }
            if (!rates.isEmpty()) sb.append("  · 최근 합격률: ").append(String.join(", ", rates)).append("\n");
            if (b.alwaysOpen()) sb.append("  · 일정: 상시 시험 (원하는 날짜에 접수)\n");
            else if (b.nextEvent() != null) {
                NextEvent n = b.nextEvent();
                sb.append("  · 다음 일정: ").append(n.label()).append(" ").append(n.date())
                        .append(" (").append(n.dDay()).append("일 남음")
                        .append(n.projected() ? ", 지난 일정으로 짐작한 예상 날짜라 공식 공고 확인 필요" : "").append(")\n");
            }
            List<Reference> refs = references.getOrDefault(b.certificationId(), List.of());
            if (!refs.isEmpty()) {
                List<String> items = new ArrayList<>();
                for (Reference r : refs)
                    items.add((r.examTypeLabel() == null ? "" : r.examTypeLabel() + " ")
                            + AnswerComposer.num(Math.round(r.hours() * 10) / 10.0) + "시간 ("
                            + (r.verified() ? "합격 후기 " + r.sampleCount() + "건의 중간값" : "소수 사례의 잠정값") + ")");
                sb.append("  · 참고 공부시간: ").append(String.join(", ", items)).append(" — 합격 보장 시간이 아님\n");
            }
            if (d.notes() != null) {
                line(sb, "필기 면제", d.notes().writtenExemption());
                line(sb, "유효기간", d.notes().validity());
                line(sb, "준비물", d.notes().requiredItems());
                line(sb, "합격 발표", d.notes().resultNotice());
                line(sb, "연관 자격증", d.notes().relatedCerts());
            }
            line(sb, "공식 사이트", d.officialUrl() == null ? null : "자격증 정보 화면의 '공식 사이트' 버튼");
        }
        sb.append("위에 없는 값(예: 없는 시험의 응시료·합격률)은 자료 없음 → 공식 공고에서 확인하라고 안내\n");
        return sb.toString();
    }

    private static void add(List<String> parts, String label, String value) {
        if (value != null && !value.isBlank()) parts.add(label + " " + oneLine(value));
    }

    private static void line(StringBuilder sb, String label, String value) {
        if (value != null && !value.isBlank()) sb.append("  · ").append(label).append(": ").append(oneLine(value)).append("\n");
    }

    private static String oneLine(String text) {
        String flat = text.replaceAll("\\s+", " ").trim();
        return flat.length() <= TEXT ? flat : flat.substring(0, TEXT) + "…";
    }
}
