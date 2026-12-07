package com.passpace.service;

import java.util.ArrayList;
import java.util.List;

/**
 * [동건] 과목별 학습시간에 관한 공개 학습일지 기반의 잠정 기준값.
 *
 * 중요: 이 클래스가 제공하는 hours는 과목별 실측 '평균'이 아니다.
 * 특정 합격자의 과목별로 식별 가능한 공부시간 + 그 작성자의 공통 공부시간을
 * 식별 가능한 시간의 비율로 배분한 '한 사례 기반 미리보기 추정치'다.
 * 기존 2026 정보처리기사 5과목을 2027 4과목으로 대응한 것은 더 큰 불확실성을 갖는다.
 * 현재 과목별 50명 이상 합격자 표본을 확보하지 못했으므로 대표 평균으로 표시하면 안 된다.
 *
 * 외부 데이터 수집 담당의 DB/API를 임의 변경하지 않고 챗봇 데모에서만 이용한다.
 */
public final class StudyHoursEvidence {
    private StudyHoursEvidence() { }

    public record Observation(String title, int year, double totalHours,
                              String calculation, boolean estimated, String url,
                              boolean usedForBaseline) { }

    public record SubjectEstimate(String name, double hours,
                                  double directlyRecordedHours, int directAuthorCount,
                                  int matchingSyllabusAuthors, String referenceType,
                                  String derivation) { }

    public record CertificateEstimate(String version, String method, String warning,
                                      double referenceTotalHours,
                                      int baselineAuthors, int matchingSyllabusAuthors,
                                      String status,
                                      List<Observation> observations,
                                      List<SubjectEstimate> subjects) {
        /** 이 값은 근거 링크 개수이지 과목별 통계 표본 수와 같지 않다. */
        public int sourceCount() { return observations.size(); }
    }

    private static final String IP_LOG_URL =
            "https://hwankr.tistory.com/entry/정보처리기사-필기-후기";
    private static final String SQLD_LOG_URL = "https://letsgomin.com/2727/";
    private static final String SQLD_EXTRA_URL = "https://bedenblog.tistory.com/273";
    private static final String IP_PRACTICAL_URL = "https://kicdor.tistory.com/63";

    /**
     * 2026 합격자의 5과목별 단독 학습 기록: 226,242,240,117,181분.
     * 추가 공통 기출·오답 430분. 총 1,436분 (23시간56분).
     *
     * [12-02] 2027년 4과목에는 총 시간을 균등하게 나눈다.
     * 예전에는 구 소프트웨어 설계+개발(226+242분)을 새 '소프트웨어 개발' 한 과목에 합쳐
     * 그 과목만 다른 과목의 약 두 배(47%)가 됐다. 과목이 합쳐졌다고 공부량이 두 배라는 근거는 없고,
     * 구 5과목 1명의 기록으로 새 4과목의 비율을 정할 수도 없어 균등 분배로 바꿨다.
     * 신 출제기준의 직접 측정 합격자는 0명이다.
     */
    public static CertificateEstimate informationProcessingWritten2027() {
        List<String> names = List.of("소프트웨어 개발", "데이터베이스 구축",
                "프로그래밍 언어 활용", "정보시스템 구축관리");
        double total = 1436 / 60.0;
        double each = round2(total / names.size());
        List<SubjectEstimate> subjects = names.stream().map(name -> new SubjectEstimate(name, each, 0, 1, 0,
                "2026년 구 5과목 1명의 총 학습시간을 2027년 4과목에 균등 분배",
                "총 1,436분(23시간 56분)을 4과목에 똑같이 나눈 " + each + "시간. " +
                "구 5과목 기록(설계 226분, 개발 242분, DB 240분, 언어 117분, 구축관리 181분, 공통 기출 430분)은 " +
                "2027 개편에서 과목이 합쳐지고 범위가 옮겨져 새 과목별 비율로 쓰지 않음.")).toList();
        return new CertificateEstimate(
                "정보처리기사 필기 — 2027~2029 출제기준 (4과목)",
                "2026년 합격자 1명의 총 학습시간 23시간 56분을 2027년 4과목에 균등 분배. " +
                "과목별 비율은 실측이 아닌 잠정 모형.",
                "2027년 과목별 실측 합격자 0명, 이전 출제기준 1명만 참고. " +
                "과목당 50명 기준 미충족. 전체 합격자의 평균이나 필요 학습시간을 뜻하지 않습니다.",
                1436 / 60.0, 1, 0, "PROVISIONAL_LEGACY_MAPPING",
                List.of(new Observation(
                        "2026 정보처리기사 필기 합격자의 일자·과목별 기록", 2026, 1436 / 60.0,
                        "설계 226분, 개발 242분, DB 240분, 언어 117분, 구축관리 181분, " +
                        "공통 기출·오답 430분. 2027 4과목은 직접 실측 아님.",
                        false, IP_LOG_URL, true)), subjects);
    }

    /**
     * 2026 합격자: 모델링 단독 120분, SQL 단독 180분, 공통/혼합 840분.
     * 2025 재응시 합격자: 모델링 단독 180분, 공통 360분(산정에서는 제외).
     * SQLD는 2024 개정 이후 동일 2과목. 2026 학습일지 1건으로만
     * 19시간 전체를 과목별로 잠정 분해한다. 과목별 전체 시간 실측은 아니다.
     */
    public static CertificateEstimate sqld() {
        List<SubjectEstimate> calculated = proportionalCaseEstimate(
                List.of("데이터 모델링의 이해", "SQL 기본 및 활용"),
                new int[]{120, 180}, 840, 1, 1,
                "2026년 합격자 1명의 단독 과목시간 + 공통/혼합시간의 모형 배분",
                "원문: 모델링 단독 120분, SQL 단독 180분, 공통·혼합 840분. " +
                "2025년 다른 합격자의 모델링 단독 180분 기록은 별도 참고만 하고 " +
                "기준값 산정에는 섞지 않음.");
        List<SubjectEstimate> subjects = new ArrayList<>(calculated);
        SubjectEstimate model = subjects.get(0);
        // 모델링을 별도로 기록한 합격자 2명. 기준값 산출에는 2026 한 사람만 사용.
        subjects.set(0, new SubjectEstimate(model.name(), model.hours(),
                model.directlyRecordedHours(), 2, 2, model.referenceType(),
                model.derivation() + " [모델링 과목 단독 부분기록 추가 작성자 1명 확인]") );
        return new CertificateEstimate(
                "SQLD — 2024 개정 이후 (2과목)",
                "2026년 합격자 1명의 과목별 단독 활동시간 2h/3h 및 공통·혼합 14h를 " +
                "단독 활동시간 비율(2:3)로 배분한 시범 추정.",
                "2026년 자료 1명의 전체 공부시간 19시간을 임시 배분했습니다. " +
                "다른 2025년 재응시자 1명의 모델링 3시간 기록은 참고만 합니다. " +
                "과목 전체 학습 완료시간을 직접 잰 평균이 아니며 과목당 50명 기준 미충족입니다.",
                19, 1, 1, "PROVISIONAL_SHARED_ALLOCATION",
                List.of(
                        new Observation("2026 SQLD 합격자의 과목별·혼합 학습일지", 2026, 19,
                                "모델링 120분, SQL 180분, 혼합·취약점 복습 840분", false,
                                SQLD_LOG_URL, true),
                        new Observation("2025 SQLD 재응시 합격자 후기", 2025, 9,
                                "모델링 180분과 과목 불명 360분. 재응시자이므로 기준값 계산에서 제외", false,
                                SQLD_EXTRA_URL, false)), List.copyOf(subjects));
    }

    /** 단일 실기 과목 기록 1명, 통계적으로 대표성이 없음을 표시한다. */
    public static CertificateEstimate informationProcessingPractical() {
        return new CertificateEstimate(
                "정보처리기사 실기 — 정보처리 실무",
                "과목이 1개인 실기 합격 후기 1건의 자기보고 총 학습시간 그대로 사용",
                "실기 학습시간 1명 사례뿐이며 평균이 아닙니다. 50명 표본 기준 미충족입니다.",
                60.25, 1, 1, "PROVISIONAL_SINGLE_CASE",
                List.of(new Observation("2025 정보처리기사 실기 합격 후기", 2025, 60.25,
                        "60시간 15분 자기보고", false, IP_PRACTICAL_URL, true)),
                List.of(new SubjectEstimate("정보처리 실무", 60.25, 60.25,
                        1, 1, "실기 1인 사례 — 평균 아님",
                        "한 과목만 있는 실기. 작성자 1명의 전체 학습시간을 사용")));
    }

    /**
     * 과목별 학습 기록이 없는 자격증의 상태값: 총 학습시간(수집 후기 소표본)을
     * 공식 문항 수·배점 비율로 나눈 잠정값. 과목별 실측이 아니다.
     */
    public static final String OFFICIAL_WEIGHT_STATUS = "PROVISIONAL_OFFICIAL_WEIGHT_SPLIT";

    public static boolean usesOfficialWeights(CertificateEstimate estimate) {
        return estimate != null && OFFICIAL_WEIGHT_STATUS.equals(estimate.status());
    }

    /**
     * ADsP 3과목 (객관식 50문항: 데이터 이해 10 · 데이터분석 기획 10 · 데이터분석 30).
     * 총 시간은 패스페이스가 수집한 합격 후기 42건의 평균을 2026-11-15에 옮겨 적은 값이다.
     * DB에 후기 실측 평균(VERIFIED)이 있으면 PlanCatalogService가 그 값으로 바꾼다.
     * 여기 값은 후기가 없는 DB에서도 계획을 계산할 수 있게 하는 대체값이다.
     */
    public static CertificateEstimate adsp() {
        double total = 43.70;
        return new CertificateEstimate(
                "ADsP — 2024 개정 이후 (3과목, 객관식 50문항)",
                "수집 합격 후기 42건의 총 학습시간 평균 43.7시간을 공식 문항 수 비율(10:10:30)로 배분.",
                "과목별 학습시간을 직접 잰 값이 아닙니다. 총 시간은 2026-11-15 기준 수집 후기 42건의 평균(3~225시간으로 " +
                "개인차 큼)이고, 과목별 시간은 문항 수 비율로 나눈 잠정값입니다. 과목당 50명 기준 미충족입니다.",
                total, 42, 42, OFFICIAL_WEIGHT_STATUS,
                List.of(new Observation("패스페이스 수집 ADsP 합격 후기 42건 집계 (2026-11-15 기준)", 2026, total,
                        "작성자당 1건·최근 3년 합격 후기 42건의 총 학습시간 평균. " +
                        "총 시간을 적지 않은 글은 준비기간×하루시간으로 환산", true, "", true)),
                officialWeightEstimate(List.of("데이터 이해", "데이터분석 기획", "데이터분석"),
                        new int[]{10, 10, 30}, total, "수집 후기 42건 평균 × 공식 문항 수 비율 — 과목별 실측 아님",
                        "공식 문항 수: 데이터 이해 10 · 데이터분석 기획 10 · 데이터분석 30 (총 50문항)."));
    }

    /**
     * 컴퓨터활용능력 1급 필기 3과목 (과목당 20문항).
     * 수집 합격 후기 중 준비기간·하루시간이 함께 적힌 글은 3건뿐이다 (최소 표본 10건 미달).
     * 자동 추출값이 글 제목과 맞지 않는 1건을 빼고 2건(28시간, 49시간)의 평균을 쓴다.
     */
    public static CertificateEstimate computerLiteracy1Written() {
        double total = 38.5;
        return new CertificateEstimate(
                "컴퓨터활용능력 1급 필기 — 2024~2026 출제기준 (3과목)",
                "수집 합격 후기 2건의 준비기간×하루시간 환산값(28시간, 49시간) 평균 38.5시간을 " +
                "과목당 20문항 동일 비율로 배분.",
                "합격 후기 2건의 환산값이며 대표 평균이 아닙니다. 과목별 학습시간을 직접 잰 값도 아닙니다. " +
                "과목당 50명 기준 미충족입니다.",
                total, 2, 2, OFFICIAL_WEIGHT_STATUS,
                List.of(collected("컴활 1급 필기 합격 후기", 2026, 14, 120,
                                "https://rootingforme.tistory.com/entry/컴활-1급-필기-1트-합격후기", true),
                        collected("컴활 1급 필기 합격 후기", 2025, 14, 210,
                                "https://yonggun03.tistory.com/36", true),
                        new Observation("컴활 1급 필기 합격 후기 (육아 병행)", 2025, 63,
                                "글 제목은 18일·하루 3~4시간(약 63시간)인데 수집기 자동 추출값은 240일×4시간. " +
                                "값이 서로 달라 기준값 계산에서 제외", true,
                                "https://misbasetherapy.tistory.com/entry/컴활-필기-1급-합격-후기-육아병행-공부시간-18일-하루-3-4시간1트-합격",
                                false)),
                officialWeightEstimate(List.of("컴퓨터 일반", "스프레드시트 일반", "데이터베이스 일반"),
                        new int[]{20, 20, 20}, total, "수집 후기 2건 환산 평균 × 공식 문항 수 비율 — 과목별 실측 아님",
                        "공식 문항 수: 과목당 20문항 (총 60문항)."));
    }

    /**
     * 컴퓨터활용능력 1급 실기 2과목 (스프레드시트 실무·데이터베이스 실무, 각 100점·45분).
     * 수집 합격 후기 중 준비기간·하루시간이 함께 적힌 글 9건 (최소 표본 10건 미달).
     * 24.5~600시간으로 편차가 커서 평균(약 139시간) 대신 중앙값 60시간을 쓴다.
     */
    public static CertificateEstimate computerLiteracy1Practical() {
        double total = 60.0;
        return new CertificateEstimate(
                "컴퓨터활용능력 1급 실기 — 2024~2026 출제기준 (2과목)",
                "수집 합격 후기 9건의 준비기간×하루시간 환산값 중 중앙값 60시간을 두 과목 동일 배점(각 100점)으로 배분. " +
                "270·600시간 같은 극단값의 영향을 줄이려고 평균 대신 중앙값 사용.",
                "합격 후기 9건의 환산값이며 대표 평균이 아닙니다 (24.5~600시간으로 개인차 큼). " +
                "과목별 학습시간을 직접 잰 값도 아닙니다. 과목당 50명 기준 미충족입니다.",
                total, 9, 9, OFFICIAL_WEIGHT_STATUS,
                List.of(collected("컴활 1급 실기 합격 후기", 2025, 7, 210, "https://pddktudh.tistory.com/10", true),
                        collected("컴활 1급 실기 합격 후기", 2025, 14, 180, "https://acejumin6.tistory.com/46", true),
                        collected("컴활 1급 실기 단기합격 글", 2026, 14, 180,
                                "https://naeplan.tistory.com/entry/2026-컴퓨터활용능력-1급-완전-정복-가이드-실기-단기합격-로드맵", true),
                        collected("컴활 1급 실기 합격 후기", 2026, 20, 150, "https://hidell.tistory.com/2173", true),
                        collected("컴활 1급·2급 비교 글", 2026, 60, 60,
                                "https://gnsolution7.tistory.com/entry/컴퓨터활용능력-1급-vs-2급-독학인강학원-비용·기간·합격률체감까지-“현실-비교”-가이드", true),
                        collected("컴활 1급 실기 합격 후기", 2025, 28, 150, "https://yoonraccoon.tistory.com/409", true),
                        collected("컴활 1급 2개월 합격 후기", 2025, 60, 90,
                                "https://studydrawer.tistory.com/entry/컴활-1급-자격증-2개월-만에-합격한-후기", true),
                        collected("컴활 1급 실기 합격 후기", 2026, 90, 180, "https://infoguide-note.tistory.com/30", true),
                        collected("컴활 1급 실기 합격 후기", 2025, 300, 120, "https://sungjangtong.tistory.com/182", true)),
                officialWeightEstimate(List.of("스프레드시트 실무", "데이터베이스 실무"),
                        new int[]{100, 100}, total, "수집 후기 9건 환산 중앙값 × 공식 배점 비율 — 과목별 실측 아님",
                        "공식 배점: 스프레드시트 실무 100점 · 데이터베이스 실무 100점 (각 45분)."));
    }

    // ------------------------------------------------------------------
    // [12-02] 컴퓨터활용능력 2급 · 빅데이터분석기사 ([12-07] 산업안전기사·전산회계 1·2급은 IT 자격증이 아니라 뺐다)
    //   총 시간: 2026-12-02 팀 공용 DB(수집 후기 69,670건, 유효 13,432건)의 STUDY_REFERENCE_STATS 확정(VERIFIED) 행.
    //            유효 합격 후기 중 총 학습시간(없으면 준비일수 × 하루 시간)을 읽을 수 있는 글의 중앙값(작성자당 1건, 최근 3년).
    //            개인차가 커서 평균 대신 중앙값을 쓴다.
    //   과목별: 과목별로 잰 기록이 없어 공식 문항 수·배점 비율로 나눈다
    //            (컴활 2급·빅분기 필기는 과목당 20문항).
    //   서버가 보는 DB 에 확정 행이 있으면 PlanCatalogService 가 그 DB 의 값으로 바꾼다.
    //   여기 값은 DB 에 확정 행이 없을 때(로컬 DB 등) 쓰는 기본값이다.
    // ------------------------------------------------------------------

    /** 컴퓨터활용능력 2급 필기 2과목 (과목당 20문항). 합격 후기 140건: 2.5~2880시간, 중앙값 25시간. */
    public static CertificateEstimate computerLiteracy2Written() {
        return collectedMedian("컴퓨터활용능력 2급 필기 — 2024~2026 출제기준 (2과목)", "컴퓨터활용능력 2급 필기", 140, 25.0,
                "2.5~2880시간", List.of("컴퓨터 일반", "스프레드시트 일반"), "공식 문항 수: 과목당 20문항 (총 40문항).");
    }

    /** 컴퓨터활용능력 2급 실기 1과목. 합격 후기 99건: 2~2572.5시간, 중앙값 36시간. */
    public static CertificateEstimate computerLiteracy2Practical() {
        return collectedMedian("컴퓨터활용능력 2급 실기 — 2024~2026 출제기준 (1과목)", "컴퓨터활용능력 2급 실기", 99, 36.0,
                "2~2572.5시간", List.of("스프레드시트 실무"), "실기는 1과목이라 총 시간을 그대로 씁니다.");
    }

    /** 빅데이터분석기사 필기 4과목 (과목당 20문항). 합격 후기 64건: 5~450시간, 중앙값 42시간. */
    public static CertificateEstimate bigDataWritten() {
        return collectedMedian("빅데이터분석기사 필기 — 4과목 (과목당 20문항)", "빅데이터분석기사 필기", 64, 42.0, "5~450시간",
                List.of("빅데이터 분석 기획", "빅데이터 탐색", "빅데이터 모델링", "빅데이터 결과 해석"),
                "공식 문항 수: 과목당 20문항 (총 80문항).");
    }

    /** 빅데이터분석기사 실기 1과목. 합격 후기 64건: 10~1080시간, 중앙값 58시간. */
    public static CertificateEstimate bigDataPractical() {
        return collectedMedian("빅데이터분석기사 실기 — 1과목", "빅데이터분석기사 실기", 64, 58.0, "10~1080시간",
                List.of("빅데이터 분석 실무"), "실기는 1과목이라 총 시간을 그대로 씁니다.");
    }

    // ------------------------------------------------------------------
    // [12-05] IT 자격증 11종 (용성 수집 추가분: 정보보안기사 · 정보처리산업기사 · 사무자동화산업기사 ·
    //         웹디자인개발기능사 · 컴퓨터그래픽기능사 · 네트워크관리사 2급 · 리눅스마스터 2급 · SQLP · ADP · DAsP · AWS SAA)
    //   총 시간: 2026-12-05 팀 공용 DB 의 STUDY_REFERENCE_STATS 확정(VERIFIED) 행 (작성자당 1건, 2024년 이후 합격 후기의 중앙값).
    //   과목별: 과목별로 잰 기록이 없어 공식 문항 수·배점 비율로 나눈다.
    //   서버가 보는 DB 에 확정 행이 있으면 PlanCatalogService 가 그 DB 의 총 시간으로 바꾼다 (비율은 여기 값).
    //   과목 이름은 CERTIFICATION_SUBJECTS(수기 자료 manual_certs.json)와 같아야 한다 — 다르면 과목 ID 를 찾지 못한다.
    // ------------------------------------------------------------------

    /** 정보보안기사 필기 5과목 (과목당 20문항). 합격 후기 20건: 3~720시간, 중앙값 55시간. */
    public static CertificateEstimate infoSecurityWritten() {
        return collectedMedian1205("정보보안기사 필기 — 5과목 (과목당 20문항)", "정보보안기사 필기", 20, 55.0, "3~720시간",
                List.of("시스템 보안", "네트워크 보안", "어플리케이션 보안", "정보보안 일반", "정보보안 관리 및 법규"),
                null, "공식 문항 수: 과목당 20문항 (총 100문항).");
    }

    /** 정보보안기사 실기 1과목 (필답형). 합격 후기 12건: 11~1260시간, 중앙값 330시간. */
    public static CertificateEstimate infoSecurityPractical() {
        return collectedMedian1205("정보보안기사 실기 — 1과목 (필답형)", "정보보안기사 실기", 12, 330.0, "11~1260시간",
                List.of("정보보안 실무"), null, "실기는 1과목이라 총 시간을 그대로 씁니다.");
    }

    /** 정보처리산업기사 필기 3과목 (과목당 20문항). 합격 후기 16건: 7~1080시간, 중앙값 59.5시간. */
    public static CertificateEstimate infoProcessingIndustrialWritten() {
        return collectedMedian1205("정보처리산업기사 필기 — 3과목 (과목당 20문항)", "정보처리산업기사 필기", 16, 59.5,
                "7~1080시간", List.of("정보시스템 기반 기술", "프로그래밍 언어 활용", "데이터베이스 활용"),
                null, "공식 문항 수: 과목당 20문항 (총 60문항).");
    }

    /** 정보처리산업기사 실기 1과목 (필답형). 합격 후기 24건: 9~840시간, 중앙값 270시간. */
    public static CertificateEstimate infoProcessingIndustrialPractical() {
        return collectedMedian1205("정보처리산업기사 실기 — 1과목 (필답형)", "정보처리산업기사 실기", 24, 270.0, "9~840시간",
                List.of("정보처리 실무"), null, "실기는 1과목이라 총 시간을 그대로 씁니다.");
    }

    /** 사무자동화산업기사 필기 3과목 (과목당 20문항). 합격 후기 37건: 2.57~2160시간, 중앙값 38.5시간. */
    public static CertificateEstimate officeAutomationWritten() {
        return collectedMedian1205("사무자동화산업기사 필기 — 3과목 (과목당 20문항)", "사무자동화산업기사 필기", 37, 38.5,
                "2.57~2160시간", List.of("사무자동화 시스템", "사무경영관리 개론", "프로그래밍 일반"),
                null, "공식 문항 수: 과목당 20문항 (총 60문항).");
    }

    /** 사무자동화산업기사 실기 1과목 (작업형). 합격 후기 19건: 5~270시간, 중앙값 21시간. */
    public static CertificateEstimate officeAutomationPractical() {
        return collectedMedian1205("사무자동화산업기사 실기 — 1과목 (작업형)", "사무자동화산업기사 실기", 19, 21.0, "5~270시간",
                List.of("사무자동화 실무"), null, "실기는 1과목이라 총 시간을 그대로 씁니다.");
    }

    /** 웹디자인개발기능사 필기 (통합 1과목, 60문항). 합격 후기 16건: 3~75시간, 중앙값 10시간. */
    public static CertificateEstimate webDesignWritten() {
        return collectedMedian1205("웹디자인개발기능사 필기 — 통합 1과목 (60문항)", "웹디자인개발기능사 필기", 16, 10.0, "3~75시간",
                List.of("웹디자인 필기 (통합 1과목)"), null, "필기는 통합 1과목이라 총 시간을 그대로 씁니다.");
    }

    /** 웹디자인개발기능사 실기 1과목 (작업형). 합격 후기 13건: 35~1350시간, 중앙값 70시간. */
    public static CertificateEstimate webDesignPractical() {
        return collectedMedian1205("웹디자인개발기능사 실기 — 1과목 (작업형)", "웹디자인개발기능사 실기", 13, 70.0, "35~1350시간",
                List.of("웹디자인 실무"), null, "실기는 1과목이라 총 시간을 그대로 씁니다.");
    }

    /** 컴퓨터그래픽기능사 필기 (통합 1과목, 60문항). 합격 후기 25건: 5~171.5시간, 중앙값 21시간. */
    public static CertificateEstimate computerGraphicsWritten() {
        return collectedMedian1205("컴퓨터그래픽기능사 필기 — 통합 1과목 (60문항)", "컴퓨터그래픽기능사 필기", 25, 21.0,
                "5~171.5시간", List.of("컴퓨터그래픽 필기 (통합 1과목)"), null, "필기는 통합 1과목이라 총 시간을 그대로 씁니다.");
    }

    /** 컴퓨터그래픽기능사 실기 1과목 (작업형). 합격 후기 15건: 1.83~270시간, 중앙값 90시간. */
    public static CertificateEstimate computerGraphicsPractical() {
        return collectedMedian1205("컴퓨터그래픽기능사 실기 — 1과목 (작업형)", "컴퓨터그래픽기능사 실기", 15, 90.0, "1.83~270시간",
                List.of("컴퓨터그래픽 실무"), null, "실기는 1과목이라 총 시간을 그대로 씁니다.");
    }

    /** 네트워크관리사 2급 필기 4과목 (50문항: 10·17·18·5). 합격 후기 18건: 3.5~180시간, 중앙값 11.25시간. */
    public static CertificateEstimate networkAdmin2Written() {
        return collectedMedian1205("네트워크관리사 2급 필기 — 4과목 (50문항)", "네트워크관리사 2급 필기", 18, 11.25, "3.5~180시간",
                List.of("네트워크 일반", "TCP/IP", "NOS", "네트워크 운용기기"), new int[]{10, 17, 18, 5},
                "문항 수: 네트워크 일반 10 · TCP/IP 17 · NOS 18 · 네트워크 운용기기 5 (총 50문항, 기출 답안표 기준).");
    }

    /** 네트워크관리사 2급 실기 1과목. 합격 후기 15건: 3.5~225시간, 중앙값 14시간. */
    public static CertificateEstimate networkAdmin2Practical() {
        return collectedMedian1205("네트워크관리사 2급 실기 — 1과목", "네트워크관리사 2급 실기", 15, 14.0, "3.5~225시간",
                List.of("네트워크 실무"), null, "실기는 1과목이라 총 시간을 그대로 씁니다.");
    }

    /**
     * 리눅스마스터 2급 3과목 (1차 리눅스 일반 50문항, 2차 80문항). 합격 후기 64건: 4~910시간, 중앙값 38.5시간.
     * 2차 두 과목의 문항 수는 공식 안내에 없어 80문항을 반씩(40·40) 본다.
     */
    public static CertificateEstimate linuxMaster2() {
        return collectedMedian1205("리눅스마스터 2급 — 3과목 (1차 50문항 + 2차 80문항)", "리눅스마스터 2급", 64, 38.5, "4~910시간",
                List.of("리눅스 일반", "리눅스 운영 및 관리", "리눅스 활용"), new int[]{50, 40, 40},
                "문항 수: 1차 리눅스 일반 50문항, 2차 80문항 (2차 두 과목의 문항 수는 공식 안내에 없어 40문항씩으로 봄).");
    }

    /**
     * [12-07] 리눅스마스터 2급 1차 (리눅스 일반 50문항). 1차만 잰 후기가 없어
     * 2급 전체 합격 후기 64건의 중앙값 38.5시간을 1차 50문항 : 2차 80문항 비율로 나눈 잠정값 (38.5 × 50/130 ≈ 14.8시간).
     */
    public static CertificateEstimate linuxMaster2First() {
        return collectedMedian1205("리눅스마스터 2급 1차 — 1과목 (50문항)", "리눅스마스터 2급 1차", 64, 14.8, "4~910시간(2급 전체)",
                List.of("리눅스 일반"), null,
                "1차만 잰 후기가 없어 2급 전체 중앙값 38.5시간을 1차 50문항 : 2차 80문항 비율로 나눔 (38.5 × 50/130).");
    }

    /**
     * [12-07] 리눅스마스터 2급 2차 (리눅스 운영 및 관리, 리눅스 활용 80문항). 2차만 잰 후기가 없어
     * 2급 전체 중앙값 38.5시간을 문항 비율로 나눈 잠정값 (38.5 × 80/130 ≈ 23.7시간). 두 과목은 40문항씩으로 본다.
     */
    public static CertificateEstimate linuxMaster2Second() {
        return collectedMedian1205("리눅스마스터 2급 2차 — 2과목 (80문항)", "리눅스마스터 2급 2차", 64, 23.7, "4~910시간(2급 전체)",
                List.of("리눅스 운영 및 관리", "리눅스 활용"), new int[]{40, 40},
                "2차만 잰 후기가 없어 2급 전체 중앙값 38.5시간을 1차 50문항 : 2차 80문항 비율로 나눔 (38.5 × 80/130). "
                        + "2차 두 과목의 문항 수는 공식 안내에 없어 40문항씩으로 봄.");
    }

    /** [12-07] 리눅스마스터 1급 2차 실기의 과목 이름 (공식 과목 표기 확인 전이라 한 과목으로 본다) */
    public static final String LINUX1_PRACTICAL_SUBJECT = "리눅스 실기 (작업형)";

    /**
     * [12-07] 리눅스마스터 1급 1차 (필기 100문항, 3과목). 앱이 모은 1급 후기가 아직 없어 팀이 정한 잠정 기준시간 100시간.
     * 웹 조사로 찾은 1차 합격 후기 2건(147시간, 56~100시간)의 가운데쯤. 과목당 문항 수는 공식 안내에 없어 균등 배분.
     */
    public static CertificateEstimate linuxMaster1First() {
        return provisionalLinux1("리눅스마스터 1급 1차 — 3과목 (100문항)", 100.0,
                List.of("리눅스 실무의 이해", "리눅스 시스템 관리", "네트워크 및 서비스의 활용"), new int[]{20, 20, 20},
                "웹 조사로 찾은 1차 합격 후기 2건(147시간, 56~100시간)의 가운데쯤으로 팀이 정한 값.");
    }

    /**
     * [12-07] 리눅스마스터 1급 2차 (단답·서술 + 작업형 실기, 100분). 2차 합격 후기를 찾지 못해 팀이 정한 잠정 기준시간 60시간
     * (2급 2차 23.7시간보다 어렵고 작업형 실기가 있어 크게 잡음).
     */
    public static CertificateEstimate linuxMaster1Second() {
        return provisionalLinux1("리눅스마스터 1급 2차 — 실기 (100분)", 60.0, List.of(LINUX1_PRACTICAL_SUBJECT), new int[]{20},
                "2차 합격 후기를 찾지 못해, 2급 2차(23.7시간)보다 어렵고 작업형 실기가 있는 점을 보고 팀이 정한 값.");
    }

    private static CertificateEstimate provisionalLinux1(String version, double hours, List<String> subjects, int[] weights,
                                                         String basis) {
        return new CertificateEstimate(version,
                "잠정 기준시간 " + hours + "시간. " + basis,
                "잠정 기준: 앱이 모은 리눅스마스터 1급 합격 후기가 아직 없어 정한 값이며 실측 통계가 아닙니다. "
                        + "후기가 10건 이상 모이면 실측값으로 바꿉니다.",
                hours, 0, 0, OFFICIAL_WEIGHT_STATUS,
                List.of(new Observation("리눅스마스터 1급 잠정 기준시간 (2026-12-07 팀 결정)", 2026, hours, basis, true, "", true)),
                officialWeightEstimate(subjects, weights, hours, "잠정 기준시간 — 과목별 실측 아님",
                        subjects.size() == 1 ? "1과목" : "과목당 문항 수 미공개 → 균등 배분"));
    }

    /** SQLP 3과목 (모델링 10점 · SQL 기본 20점 · 고급 활용 및 튜닝 70점). 합격 후기 18건: 7~240시간, 중앙값 82.5시간. */
    public static CertificateEstimate sqlp() {
        return collectedMedian1205("SQLP — 3과목 (객관식 70문항 + 서술형 2문항)", "SQLP", 18, 82.5, "7~240시간",
                List.of("데이터 모델링의 이해", "SQL 기본 및 활용", "SQL 고급 활용 및 튜닝"), new int[]{10, 20, 70},
                "공식 배점: 데이터 모델링의 이해 10점 · SQL 기본 및 활용 20점 · SQL 고급 활용 및 튜닝 70점 (객관식 40점 + 서술형 30점).");
    }

    /** ADP 필기 5과목 (10·10·10·60·10점). 합격 후기 18건: 21~540시간, 중앙값 135시간. */
    public static CertificateEstimate adpWritten() {
        return collectedMedian1205("ADP 필기 — 5과목 (객관식 80문항 + 서술형 1문항)", "ADP 필기", 18, 135.0, "21~540시간",
                List.of("데이터 이해", "데이터 처리 기술 이해", "데이터분석 기획", "데이터분석", "데이터 시각화"),
                new int[]{10, 10, 10, 60, 10},
                "공식 배점: 데이터 이해 10 · 데이터 처리 기술 이해 10 · 데이터분석 기획 10 · 데이터분석 60(객관식 40 + 서술형 20) · 데이터 시각화 10점.");
    }

    /** ADP 실기 1과목 (작업형). 합격 후기 17건: 7.5~900시간, 중앙값 75시간. */
    public static CertificateEstimate adpPractical() {
        return collectedMedian1205("ADP 실기 — 1과목 (작업형)", "ADP 실기", 17, 75.0, "7.5~900시간",
                List.of("데이터분석 실무"), null, "실기는 1과목이라 총 시간을 그대로 씁니다.");
    }

    /** DAsP 4과목 (50문항: 10·10·10·20). 합격 후기 16건: 6.08~798시간, 중앙값 24.75시간. */
    public static CertificateEstimate dasp() {
        return collectedMedian1205("DAsP — 4과목 (50문항)", "DAsP", 16, 24.75, "6.08~798시간",
                List.of("전사아키텍처 이해", "데이터 요건 분석", "데이터 표준화", "데이터 모델링"), new int[]{10, 10, 10, 20},
                "공식 문항 수: 전사아키텍처 이해 10 · 데이터 요건 분석 10 · 데이터 표준화 10 · 데이터 모델링 20 (총 50문항).");
    }

    /** AWS SAA 4영역 (출제 비중 30·26·24·20%). 합격 후기 20건: 2.1~2610시간, 중앙값 43.5시간. */
    public static CertificateEstimate awsSaa() {
        return collectedMedian1205("AWS SAA — 4영역 (65문항)", "AWS SAA", 20, 43.5, "2.1~2610시간",
                List.of("보안 아키텍처 설계", "복원력 있는 아키텍처 설계", "고성능 아키텍처 설계", "비용 최적화 아키텍처 설계"),
                new int[]{30, 26, 24, 20},
                "공식 출제 비중(SAA-C03 시험 안내서): 보안 30% · 복원력 26% · 고성능 24% · 비용 최적화 20%.");
    }

    /** [12-05] 2026-12-05 집계 기준. weights 가 null 이면 과목 수대로 똑같이 나눈다. */
    private static CertificateEstimate collectedMedian1205(String version, String name, int count, double median,
                                                           String range, List<String> subjects, int[] weights,
                                                           String weightBasis) {
        int[] w = weights;
        if (w == null) {
            w = new int[subjects.size()];
            java.util.Arrays.fill(w, 20);
        }
        return collectedMedian(version, name, count, median, range, subjects, w, weightBasis, "2026-12-05");
    }

    /** 합격 후기 n건의 중앙값을 과목 수대로 똑같이 나눈 값 (과목당 문항 수가 같은 시험). */
    private static CertificateEstimate collectedMedian(String version, String name, int count, double median,
                                                       String range, List<String> subjects, String weightBasis) {
        int[] weights = new int[subjects.size()];
        java.util.Arrays.fill(weights, 20);
        return collectedMedian(version, name, count, median, range, subjects, weights, weightBasis);
    }

    /** 합격 후기 n건의 중앙값을 공식 문항 수·배점 비율(weights)로 나눈 값. */
    private static CertificateEstimate collectedMedian(String version, String name, int count, double median,
                                                       String range, List<String> subjects, int[] weights,
                                                       String weightBasis) {
        return collectedMedian(version, name, count, median, range, subjects, weights, weightBasis, "2026-12-02");
    }

    /** @param baseDate 집계한 날 (근거 문구에 적는다) */
    private static CertificateEstimate collectedMedian(String version, String name, int count, double median,
                                                       String range, List<String> subjects, int[] weights,
                                                       String weightBasis, String baseDate) {
        boolean even = java.util.Arrays.stream(weights).distinct().count() == 1;
        String split = subjects.size() == 1 ? "1과목이라 그대로 사용."
                : even ? "과목당 문항 수가 같아 과목 수대로 균등 배분." : "공식 배점 비율대로 배분.";
        return new CertificateEstimate(version,
                "수집 합격 후기 " + count + "건의 총 학습시간 중앙값 " + median + "시간. " + split,
                "합격 후기 " + count + "건의 중앙값이며 대표 평균이 아닙니다 (" + range + "으로 개인차 큼). "
                        + "과목별 학습시간을 직접 잰 값도 아닙니다. 과목당 50명 기준 미충족입니다.",
                median, count, count, OFFICIAL_WEIGHT_STATUS,
                List.of(new Observation("패스페이스 수집 " + name + " 합격 후기 " + count + "건 집계 (" + baseDate + " 기준)", 2026,
                        median, "검증된 최근 3년 합격 후기 " + count + "건의 총 학습시간 중앙값. "
                        + "총 시간을 적지 않은 글은 준비기간×하루시간으로 환산", true, "", true)),
                officialWeightEstimate(subjects, weights, median,
                        "수집 후기 " + count + "건 중앙값 × 공식 문항 수·배점 비율 — 과목별 실측 아님", weightBasis));
    }

    /** 수집기가 글에서 자동으로 읽은 준비기간·하루시간. 사람이 원문을 다시 확인한 값은 아니다. */
    private static Observation collected(String title, int year, int prepDays, int dailyMinutes,
                                         String url, boolean usedForBaseline) {
        String daily = dailyMinutes % 60 == 0 ? (dailyMinutes / 60) + "시간"
                : (dailyMinutes / 60) + "시간 " + (dailyMinutes % 60) + "분";
        return new Observation(title, year, round2(prepDays * dailyMinutes / 60.0),
                "준비 " + prepDays + "일 × 하루 " + daily + " 환산 (수집기 자동 추출값)", true, url, usedForBaseline);
    }

    /** 총 시간을 공식 문항 수·배점 비율로 나눈다. 과목별로 직접 기록된 시간·작성자는 0이다. */
    private static List<SubjectEstimate> officialWeightEstimate(List<String> subjects, int[] weights,
                                                                double totalHours, String referenceType,
                                                                String weightBasis) {
        if (subjects.size() != weights.length || !(totalHours > 0))
            throw new IllegalArgumentException("과목 비중 구조 불일치");
        int sum = 0;
        for (int w : weights) {
            if (w <= 0) throw new IllegalArgumentException("과목 비중이 필요합니다");
            sum += w;
        }
        List<SubjectEstimate> results = new ArrayList<>();
        for (int i = 0; i < subjects.size(); i++) {
            double hours = round2(totalHours * weights[i] / sum);
            results.add(new SubjectEstimate(subjects.get(i), hours, 0, 0, 0, referenceType,
                    "총 " + totalHours + "시간 × 비중 " + weights[i] + "/" + sum + " = " + hours + "시간. " + weightBasis));
        }
        return List.copyOf(results);
    }

    private static List<SubjectEstimate> proportionalCaseEstimate(
            List<String> subjects, int[] directMinutes, int sharedMinutes,
            int directAuthors, int matchedStandardAuthors,
            String referenceType, String commonDerivation) {
        if (subjects.size() != directMinutes.length || sharedMinutes < 0)
            throw new IllegalArgumentException("후기 자료 구조 불일치");
        int totalDirect = 0;
        for (int value : directMinutes) {
            if (value <= 0) throw new IllegalArgumentException("과목별 기록시간이 필요합니다");
            totalDirect += value;
        }
        List<SubjectEstimate> results = new ArrayList<>();
        for (int i = 0; i < subjects.size(); i++) {
            double allocatedShared = sharedMinutes * ((double) directMinutes[i] / totalDirect);
            double estimated = (directMinutes[i] + allocatedShared) / 60.0;
            results.add(new SubjectEstimate(subjects.get(i), round2(estimated),
                    round2(directMinutes[i] / 60.0), directAuthors,
                    matchedStandardAuthors, referenceType,
                    "직접 식별 " + directMinutes[i] + "분 + 공통학습 " + sharedMinutes +
                    "분 중 비율배분 " + Math.round(allocatedShared) + "분. " + commonDerivation));
        }
        return List.copyOf(results);
    }

    private static double round2(double value) {
        return Math.round(value * 100.0) / 100.0;
    }
}
