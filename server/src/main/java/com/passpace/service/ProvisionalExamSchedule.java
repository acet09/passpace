package com.passpace.service;

import java.time.LocalDate;

/**
 * 2027년 공식 일정 미공개 시의 데모 목표일. 2026년 공고의 월/일만 2027년으로 옮긴다.
 * 이 값은 시험일 예측이나 실제 시험 시행 공고가 절대 아니다.
 */
public final class ProvisionalExamSchedule {
    private ProvisionalExamSchedule() { }
    public record Suggestion(LocalDate targetDate, String notice, String basisUrl) { }

    /** 상시시험(정해진 회차 없이 접수한 날 응시)은 가상 목표일을 만들지 않고 안내만 한다. 해당 없으면 null. */
    public static Suggestion anytimeExam(String certificationName) {
        if (certificationName == null) return null;
        // [12-05] AWS SAA 는 회차 없이 원하는 날짜에 예약해 본다.
        if (certificationName.contains("AWS SAA"))
            return new Suggestion(null, "AWS SAA는 원하는 날짜에 예약해 보는 시험이라 정해진 시험일이 없습니다. "
                    + "예약한 응시일이나 끝내고 싶은 날짜를 직접 입력해 주세요.", "https://aws.amazon.com/ko/certification/");
        if (!certificationName.contains("컴퓨터활용능력")) return null;
        return new Suggestion(null, "컴퓨터활용능력은 상시시험이라 정해진 시험일이 없습니다. "
                + "접수한 응시일이나 끝내고 싶은 날짜를 직접 입력해 주세요.", "https://license.korcham.net/");
    }

    /** [12-05] 새 11종: 이름에 들어 있는 말, 필기(또는 하나뿐인 시험) 날짜, 실기 날짜(없으면 null), 회차 설명, 공식 사이트 */
    private record Added(String word, LocalDate written, LocalDate practical, String round, String url) { }

    /**
     * [12-05] 새 11종의 임시 목표일. 팀 수집 자료(EXAM_ROUNDS·manual_certs.json)의 2027년 첫 회차 "예상" 일정이다.
     * 지난 일정으로 짐작한 날짜이며 공식 공고가 아니다. 시험기간이 여러 날이면 마지막 날을 쓴다.
     */
    private static final java.util.List<Added> ADDED_1205 = java.util.List.of(
            new Added("정보보안기사", LocalDate.of(2027, 3, 5), LocalDate.of(2027, 4, 25), "1회",
                    "https://www.cq.or.kr/"),
            new Added("정보처리산업기사", LocalDate.of(2027, 3, 2), LocalDate.of(2027, 5, 5), "1회",
                    "https://www.q-net.or.kr/"),
            new Added("사무자동화산업기사", LocalDate.of(2027, 3, 2), LocalDate.of(2027, 5, 5), "1회",
                    "https://www.q-net.or.kr/"),
            new Added("웹디자인개발기능사", LocalDate.of(2027, 1, 23), LocalDate.of(2027, 3, 31), "1회",
                    "https://www.q-net.or.kr/"),
            new Added("컴퓨터그래픽기능사", LocalDate.of(2027, 1, 23), LocalDate.of(2027, 3, 31), "1회",
                    "https://www.q-net.or.kr/"),
            new Added("네트워크관리사 2급", LocalDate.of(2027, 1, 31), LocalDate.of(2027, 3, 7), "1회",
                    "https://www.icqa.or.kr/"),
            // [12-07] 1차·2차를 "리눅스마스터 2급"보다 먼저 본다 (이름 앞부분이 같다). 1차는 시험기간 마지막 날.
            new Added("리눅스마스터 2급 1차", LocalDate.of(2027, 2, 4), null, "1회 1차", "https://www.ihd.or.kr/"),
            new Added("리눅스마스터 2급 2차", LocalDate.of(2027, 3, 13), null, "1회 2차", "https://www.ihd.or.kr/"),
            new Added("리눅스마스터 1급 1차", LocalDate.of(2027, 3, 13), null, "1회 1차", "https://www.ihd.or.kr/"),
            new Added("리눅스마스터 1급 2차", LocalDate.of(2027, 5, 8), null, "1회 2차", "https://www.ihd.or.kr/"),
            new Added("리눅스마스터 2급", LocalDate.of(2027, 3, 13), null, "1회", "https://www.ihd.or.kr/"),
            new Added("SQLP", LocalDate.of(2027, 3, 6), null, "제56회", "https://www.dataq.or.kr/"),
            new Added("ADP", LocalDate.of(2027, 2, 6), LocalDate.of(2027, 5, 1), "제38회", "https://www.dataq.or.kr/"),
            new Added("DAsP", LocalDate.of(2027, 3, 20), null, "제62회", "https://www.dataq.or.kr/"));

    private static Suggestion added1205(String certificationName, LocalDate today) {
        for (Added a : ADDED_1205) {
            // "ADP 필기"·"ADP 실기"만 ADP 다 ("ADsP"·"DAsP" 에는 "ADP" 가 들어 있지 않다).
            if (!certificationName.startsWith(a.word())) continue;
            boolean practical = certificationName.contains("실기") && a.practical() != null;
            LocalDate date = practical ? a.practical() : a.written();
            if (!date.isAfter(today)) return null;
            return new Suggestion(date, "2027년 공식 시험일 아님 — 2027년 " + a.round() + (practical ? " 실기" : "")
                    + " 예상 일정(" + date.getMonthValue() + "월 " + date.getDayOfMonth()
                    + "일, 지난 일정으로 짐작한 날짜). 공식 공고 후 반드시 변경하세요.", a.url());
        }
        return null;
    }

    public static Suggestion forGoal(String certificationName, LocalDate today) {
        if (certificationName == null || today == null) return null;
        if (today.getYear() > 2027) return null;
        Suggestion added = added1205(certificationName, today);
        if (added != null) return added;
        LocalDate date;
        String basis;
        String url;
        if (certificationName.contains("ADsP")) {
            date = LocalDate.of(2027, 2, 7);
            basis = "2026 ADsP 제48회 시험일(2월 7일)의 월/일을 2027년에 가상 적용";
            url = "https://www.dataq.or.kr/";
        } else if (certificationName.contains("SQLD")) {
            date = LocalDate.of(2027, 3, 7);
            basis = "2026 SQLD 제60회 시험일(3월 7일)의 월/일을 2027년에 가상 적용";
            url = "https://www.dataq.or.kr/";
        } else if (certificationName.contains("빅데이터분석기사") && certificationName.contains("실기")) {
            date = LocalDate.of(2027, 6, 20);
            basis = "2026 빅데이터분석기사 제12회 실기 시험일(6월 20일)의 월/일을 2027년에 가상 적용";
            url = "https://www.dataq.or.kr/";
        } else if (certificationName.contains("빅데이터분석기사")) {
            date = LocalDate.of(2027, 4, 4);
            basis = "2026 빅데이터분석기사 제12회 필기 시험일(4월 4일)의 월/일을 2027년에 가상 적용";
            url = "https://www.dataq.or.kr/";
        } else if (certificationName.contains("정보처리기사") && certificationName.contains("실기")) {
            date = LocalDate.of(2027, 5, 6);
            basis = "2026 기사 1회 실기 시험기간 마지막 날(5월 6일)을 2027년에 가상 적용";
            url = "https://www.q-net.or.kr/crf005.do?id=crf00503s02&jmCd=1320&jmInfoDivCcd=B0";
        } else if (certificationName.contains("정보처리기사")) {
            date = LocalDate.of(2027, 3, 3);
            basis = "2026 기사 1회 필기 시험기간 마지막 날(3월 3일)을 2027년에 가상 적용";
            url = "https://www.q-net.or.kr/crf005.do?id=crf00503s02&jmCd=1320&jmInfoDivCcd=B0";
        } else return null;
        if (!date.isAfter(today)) return null;
        return new Suggestion(date, "2027년 공식 시험일 아님 — " + basis + ". 공식 공고 후 반드시 변경하세요.", url);
    }
}
