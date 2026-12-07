package com.passpace.constant;

/**
 * [용성] DATA_SOURCES 에 미리 넣어 둔 출처 번호 (DB 의 DATA_SOURCES 행 번호와 같아야 한다).
 * 출처 번호는 이 클래스 한 곳에서만 정한다 (다른 클래스·SQL 에 숫자를 직접 적지 않는다).
 */
public final class CollectSources {

    /** 국가자격 시험일정 조회 API(15074408) */
    public static final long EXAM_SCHEDULE_API = 1L;
    /**
     * 예상 시험일정 (공식 공고 전의 일정). 자격증 정보 메뉴는 "예상", 홈·학습 목표 화면은 "샘플"로 표시한다.
     * DB 의 출처 이름은 "샘플 시험일정(실제 일정 아님)" 이다.
     */
    public static final long PROJECTED_SCHEDULE = 2L;
    /** velog 합격·불합격 후기 */
    public static final long VELOG_REVIEW = 3L;
    /** 더미 후기 (관리자 "수집 데이터" 화면에서 DUMMY 로 구분) */
    public static final long DUMMY_REVIEW = 4L;
    /** 티스토리 합격·불합격 후기 (permission_checked_at 이 채워져야 수집됨) */
    public static final long TISTORY_REVIEW = 7L;
    /** SQLD 시험일정 공공데이터 API (한국데이터산업진흥원_데이터 자격검정 시험 정보 15062838) */
    public static final long SQLD_SCHEDULE_API = 8L;
    /** 소수 공개 사례 기반 참고 학습시간 잠정값 (DATA_SOURCES 6) */
    public static final long PROVISIONAL_REFERENCE = 6L;
    /**
     * [11-29] 공개 자료를 보고 사람이 넣은 고정값 (DATA_SOURCES 9).
     * 수집한 값이 있으면 화면은 수집값을 먼저 쓰고, 수집기는 이 출처 행을 덮어쓰면서 출처를 비운다.
     */
    public static final long MANUAL_FIXED = 9L;

    private CollectSources() {
    }
}
