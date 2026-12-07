package com.passpace.service;

import com.passpace.constant.ExamType;
import com.passpace.domain.ExtractedReview;
import org.junit.jupiter.api.Test;

import static org.assertj.core.api.Assertions.assertThat;

/** [12-07] 리눅스마스터 1급 후기 수집: 1급/2급 판별과 1차(필기)·2차(실기) 시험 구분 */
class CertificateDetectorLinuxTest {

    private final RuleBasedReviewExtractor extractor = new RuleBasedReviewExtractor();

    @Test
    void 일급과_이급을_나눈다() {
        assertThat(CertificateDetector.detect("리눅스마스터 1급 합격 후기", "한 달 공부")).contains("LINUX1");
        assertThat(CertificateDetector.detect("리마 1급 2차 합격", "")).contains("LINUX1");
        // 1급 글 본문의 "리눅스마스터 공부"는 2급으로 세지 않는다
        assertThat(CertificateDetector.detect("리눅스마스터 1급 후기", "리눅스마스터 공부를 시작한 이유")).contains("LINUX1");
        assertThat(CertificateDetector.detect("리눅스마스터 2급 합격 후기", "")).contains("LINUX2");
        assertThat(CertificateDetector.detect("리눅스마스터 합격 후기", "")).contains("LINUX2");
        // 제목에 1급·2급이 함께 있으면 보류
        assertThat(CertificateDetector.detect("리눅스마스터 2급, 리눅스마스터 1급 연달아 합격", "")).isEmpty();
    }

    @Test
    void 일급은_차수로_시험_구분을_정한다() {
        assertThat(type("리눅스마스터 1급 2차 합격 후기", "작업형 연습")).isEqualTo(ExamType.PRACTICAL);
        assertThat(type("리눅스마스터 1급 실기 후기", "")).isEqualTo(ExamType.PRACTICAL);
        assertThat(type("리눅스마스터 1급 1차 합격 후기", "")).isEqualTo(ExamType.WRITTEN);
        assertThat(type("리눅스마스터 1급 필기 후기", "")).isEqualTo(ExamType.WRITTEN);
        // 2급은 1차·2차 모두 필기
        assertThat(type("리눅스마스터 2급 2차 합격 후기", "")).isEqualTo(ExamType.WRITTEN);
    }

    @Test
    void 일급_과목을_사전에서_찾는다() {
        assertThat(java.util.Arrays.stream(RuleBasedReviewExtractor.subjectAliases()).map(a -> a[1]))
                .contains("리눅스 실무의 이해", "리눅스 시스템 관리", "네트워크 및 서비스의 활용");
    }

    private ExamType type(String title, String text) {
        String code = CertificateDetector.detect(title, text).orElseThrow();
        ExtractedReview r = CertificateDetector.adjustExamType(code, extractor.extract(title, text), title, text);
        return r.examType();
    }
}
