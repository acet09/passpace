package com.passpace.constant;

import java.util.List;

/**
 * 지원 범위에서 빼는 자격증 코드 (CERTIFICATIONS.source_exam_code).
 * 후기 판정(CertificateDetector)과 자격증 정보 메뉴 조회(JdbcCertificationInfoQuery)가 이 한 곳을 쓴다.
 */
public final class CertScope {

    /** 산업안전기사 */
    public static final String SAFETY = "SAFETY";
    /** 전산회계 1급 */
    public static final String ACCOUNTING1 = "ACC1";
    /** 전산회계 2급 */
    public static final String ACCOUNTING2 = "ACC2";

    /** IT 자격증이 아니라 대상에서 뺀 자격증 (산업안전기사·전산회계 1·2급) */
    public static final List<String> OUT_OF_SCOPE_CODES = List.of(SAFETY, ACCOUNTING1, ACCOUNTING2);

    /**
     * 자격증 정보 메뉴에서만 빼는 코드: 리눅스마스터 2급(LINUX2).
     * 메뉴에는 1차(LINUX2_1)·2차(LINUX2_2) 두 항목으로 나눠 보여 준다.
     * 대상 밖 자격증이 아니다 → 플래너·챗봇·후기는 LINUX2 를 계속 쓴다.
     */
    public static final String INFO_MENU_HIDDEN_CODE = "LINUX2";

    private CertScope() {
    }
}
