package com.passpace.repository;

import com.passpace.constant.CertScope;
import com.passpace.constant.CollectSources;
import org.junit.jupiter.api.Test;

import static org.assertj.core.api.Assertions.assertThat;

/** 출처 번호·제외 자격증 코드를 상수 한 곳으로 모은 뒤에도 값과 SQL 이 예전과 같은지 확인 */
class SharedConstantSqlTest {

    @Test
    void 출처_번호는_DATA_SOURCES_행_번호_그대로다() {
        assertThat(CollectSources.EXAM_SCHEDULE_API).isEqualTo(1L);
        assertThat(CollectSources.PROJECTED_SCHEDULE).isEqualTo(2L);
        assertThat(CollectSources.VELOG_REVIEW).isEqualTo(3L);
        assertThat(CollectSources.DUMMY_REVIEW).isEqualTo(4L);
        assertThat(CollectSources.PROVISIONAL_REFERENCE).isEqualTo(6L);
        assertThat(CollectSources.TISTORY_REVIEW).isEqualTo(7L);
        assertThat(CollectSources.SQLD_SCHEDULE_API).isEqualTo(8L);
        assertThat(CollectSources.MANUAL_FIXED).isEqualTo(9L);
    }

    @Test
    void 수집_데이터_화면의_출처_구분_SQL_은_예전_글자_그대로다() {
        assertThat(JdbcCollectDataQuery.SOURCE_CASE).isEqualTo("""
                CASE
                  WHEN p.source_id = 3 THEN 'VELOG'
                  WHEN p.source_id = 7 THEN 'TISTORY'
                  WHEN p.source_id = 4 THEN 'DUMMY'
                  WHEN p.source_id IS NULL AND p.source_url LIKE 'https://blog.naver.com/%' THEN 'NAVER_BLOG'
                  WHEN p.source_id IS NULL AND p.source_url LIKE 'https://cafe.naver.com/%' THEN 'NAVER_CAFE'
                  ELSE 'OTHER' END""");
    }

    @Test
    void 대상_밖_자격증과_메뉴에서만_빼는_코드는_따로_둔다() {
        assertThat(CertScope.OUT_OF_SCOPE_CODES).containsExactly("SAFETY", "ACC1", "ACC2");
        assertThat(CertScope.INFO_MENU_HIDDEN_CODE).isEqualTo("LINUX2");
        // 리눅스마스터 2급은 대상 밖이 아니다 (플래너·챗봇·후기는 계속 쓴다)
        assertThat(CertScope.OUT_OF_SCOPE_CODES).doesNotContain(CertScope.INFO_MENU_HIDDEN_CODE);
    }

    @Test
    void 자격증_정보_메뉴의_제외_조건_SQL_은_예전_글자_그대로다() {
        assertThat(JdbcCertificationInfoQuery.CERT_SQL).isEqualTo("""
                SELECT c.certification_id, c.cert_name, c.cert_type, c.issuing_org, c.pass_criteria,
                       i.grade, i.category, i.summary, i.eligibility, i.eligibility_check_url, i.always_open_yn,
                       i.written_exemption, i.required_items, i.validity, i.refund_note, i.refund_url,
                       i.result_notice, i.related_certs, i.official_url, i.apply_url, i.info_verified_at
                FROM CERTIFICATIONS c
                LEFT JOIN CERTIFICATION_INFO i ON i.certification_id = c.certification_id
                WHERE c.active_yn = 'Y'
                  AND COALESCE(c.source_exam_code, '') NOT IN ('SAFETY', 'ACC1', 'ACC2', 'LINUX2')
                """);
    }
}
