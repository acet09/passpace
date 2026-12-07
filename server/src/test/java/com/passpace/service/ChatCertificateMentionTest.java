package com.passpace.service;

import org.junit.jupiter.api.Test;

import java.util.List;

import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.junit.jupiter.api.Assertions.assertNull;
import static org.junit.jupiter.api.Assertions.assertTrue;

/**
 * [동건] 채팅 질문에서 자격증을 알아보는 규칙.
 * [12-05] 찾는 말은 ChatPlanQuestion.CERTS 한 곳에만 있다 (예전에는 ChatServiceImpl·앱·웹에 같은 정규식이 따로 있었다).
 */
class ChatCertificateMentionTest {

    private static List<String> ids(String message) {
        return ChatPlanQuestion.certs(message).stream().map(ChatPlanQuestion.CertAsk::id).toList();
    }

    @Test
    void adspIsRecognizedByAbbreviationOrKoreanName() {
        assertEquals(List.of("ADSP"), ids("adsp 계획 짜줘"));
        assertEquals(List.of("ADSP"), ids("데이터분석 준전문가 준비하려고"));
        assertEquals(List.of("IPE"), ids("정처기 필기 계획"));
    }

    @Test
    void computerLiteracyMeansFirstGradeUnlessSecondGradeIsNamed() {
        assertEquals(List.of("CA1"), ids("컴활 1급 실기 계획"));
        assertEquals(List.of("CA1"), ids("컴퓨터활용능력 공부 계획"));
        assertEquals(List.of("CA2"), ids("컴활 2급 계획 짜줘"));
        // 1급과 2급을 함께 말하면 1급은 지원 대상이다
        assertTrue(ids("컴활 2급 말고 컴활 1급 계획").contains("CA1"));
    }

    @Test
    void newCertificatesAreRecognizedByNameOrAbbreviation() {
        assertEquals(List.of("CA2"), ids("컴퓨터활용능력 2급 필기"));
        // [12-07] 산업안전기사·전산회계는 IT 자격증이 아니라 대상에서 뺐다
        assertEquals(List.of(), ids("산업안전기사 필기 계획"));
        assertEquals(List.of(), ids("산안기 실기 준비"));
        assertEquals(List.of(), ids("전산회계 1급 계획"));
        assertEquals(List.of(), ids("전산회계 2급"));
        assertEquals(List.of(), ids("산업안전산업기사"));
        assertEquals(List.of("BIGDATA"), ids("빅분기 계획 짜줘"));
        assertEquals(List.of("BIGDATA"), ids("빅데이터 분석기사 실기"));
        assertEquals(List.of(), ids("빅데이터 공부"));
    }

    /** [12-05] IT 자격증 11종. 이름이 비슷한 예전 자격증(SQLD·ADsP·정보처리기사)과 섞이지 않아야 한다. */
    @Test
    void added1205CertificatesAreRecognizedAndNotConfusedWithSimilarNames() {
        assertEquals(List.of("SECENG"), ids("정보보안기사 필기 계획 짜줘"));
        assertEquals(List.of("INFOIND"), ids("정처산기 실기 준비"));
        assertEquals(List.of("INFOIND"), ids("정보처리 산업기사 계획"));
        assertEquals(List.of("OFFICEIND"), ids("사무자동화산업기사 계획"));
        assertEquals(List.of("WEBDESIGN"), ids("웹디자인개발기능사 필기"));
        assertEquals(List.of("CGRAPHIC"), ids("컴그기 실기 계획"));
        assertEquals(List.of("NETADMIN2"), ids("네트워크관리사 2급 계획"));
        assertEquals(List.of("NETADMIN2"), ids("네관사 준비"));
        assertEquals(List.of("LINUX2"), ids("리눅스마스터 2급 계획 짜줘"));
        assertEquals(List.of("SQLP"), ids("sqlp 계획"));
        assertEquals(List.of("ADP", "SQLD"), ids("ADP랑 SQLD 같이 계획"));
        assertEquals(List.of("ADP"), ids("데이터분석 전문가 준비"));
        assertEquals(List.of("DASP"), ids("dasp 계획 세워줘"));
        assertEquals(List.of("AWSSAA"), ids("AWS SAA 계획"));
        assertEquals(List.of("AWSSAA"), ids("aws 자격증 공부 계획"));
        // 지원하지 않는 급수·비슷한 이름
        assertEquals(List.of(), ids("네트워크관리사 1급 계획"));
        assertEquals(List.of(), ids("리눅스마스터 1급 계획"));
        assertEquals(List.of(), ids("정보보안산업기사 계획"));
        // 예전 자격증과 새 자격증이 서로의 규칙에 걸리지 않는다
        assertEquals(List.of("IPE", "SQLD", "ADSP"), ids("정처기 필기랑 SQLD, ADsP 계획"));
        assertEquals(List.of("ADP"), ids("ADP 필기 계획"));
        assertEquals(List.of("DASP"), ids("DAsP 계획"));
    }

    /** 상담 도우미가 꺼져 있을 때의 과목 안내: 물은 자격증의 안내로 답하고, 정보처리기사만 물었으면 예전 흐름으로 간다 */
    @Test
    void subjectGuideIsChosenByTheCertificateAsked() {
        assertTrue(ChatServiceImpl.certGuide("SQLP 과목 알려줘").startsWith("SQLP는"));
        assertTrue(ChatServiceImpl.certGuide("sqld 과목이 뭐야").startsWith("SQLD는"));
        assertTrue(ChatServiceImpl.certGuide("ADP 어때").startsWith("ADP는"));
        assertTrue(ChatServiceImpl.certGuide("컴활 2급 어때").startsWith("컴퓨터활용능력 2급은"));
        assertTrue(ChatServiceImpl.certGuide("컴활 2급 말고 컴활 1급").startsWith("컴퓨터활용능력 1급은"));
        assertNull(ChatServiceImpl.certGuide("전산회계 2급"));   // [12-07] 대상에서 뺌
        assertTrue(ChatServiceImpl.certGuide("정보보안기사").endsWith("'정보보안기사 필기 계획 세워줘'라고 입력하면 직접 계산할 수 있어요."));
        assertNull(ChatServiceImpl.certGuide("정처기 과목 알려줘"));
        assertNull(ChatServiceImpl.certGuide("안녕하세요"));
    }
}
