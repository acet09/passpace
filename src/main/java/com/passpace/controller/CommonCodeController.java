package com.passpace.controller;

import com.passpace.constant.ExamType;
import com.passpace.constant.MajorType;
import com.passpace.constant.StudyMethod;
import com.passpace.service.ReplanAdvisor;
import com.passpace.util.ResponseUtil;
import io.swagger.v3.oas.annotations.Operation;
import io.swagger.v3.oas.annotations.security.SecurityRequirements;
import io.swagger.v3.oas.annotations.tags.Tag;
import org.springframework.http.ResponseEntity;
import org.springframework.web.bind.annotation.GetMapping;
import org.springframework.web.bind.annotation.RestController;

import java.util.ArrayList;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;

/**
 * [동건 · 12-02] 공통코드 조회 (기획안 미구현 #8). 화면의 선택 항목을 서버 값과 같게 맞출 때 쓴다.
 * DB 가 아니라 서버의 enum 값을 그대로 돌려준다 (코드 → 화면에 보일 이름).
 */
@Tag(name = "공통코드", description = "화면 선택 항목")
@RestController
public class CommonCodeController {

    public record Code(String code, String label) {
    }

    @Operation(summary = "공통코드", description = "전공 구분, 시험 구분, 학습 방식, 이해도, 지연 사유. **인증 불필요**")
    @SecurityRequirements
    @GetMapping("/api/common/codes")
    public ResponseEntity<?> codes() {
        Map<String, List<Code>> codes = new LinkedHashMap<>();
        List<Code> majors = new ArrayList<>();
        for (MajorType m : MajorType.values())
            if (!"RELATED".equals(m.name())) majors.add(new Code(m.name(), m.getLabel()));   // [11-30] removed from choices
        codes.put("majorType", majors);
        List<Code> exams = new ArrayList<>();
        for (ExamType e : ExamType.values()) exams.add(new Code(e.name(), e.getLabel()));
        codes.put("examType", exams);
        List<Code> methods = new ArrayList<>();
        for (StudyMethod m : StudyMethod.values()) methods.add(new Code(m.name(), m.getLabel()));
        codes.put("studyMethod", methods);
        codes.put("familiarity", List.of(new Code("1", "낯섦"), new Code("2", "보통"), new Code("3", "익숙함")));
        List<Code> reasons = new ArrayList<>();
        for (ReplanAdvisor.Reason r : ReplanAdvisor.Reason.values()) reasons.add(new Code(r.name(), r.label()));
        codes.put("delayReason", reasons);
        return ResponseUtil.SUCCESS(codes);
    }
}
