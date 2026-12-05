package com.passpace.service;

import org.apache.pdfbox.pdmodel.PDDocument;
import org.apache.pdfbox.text.PDFTextStripper;

import java.io.IOException;
import java.math.BigDecimal;
import java.util.ArrayList;
import java.util.List;
import java.util.regex.Matcher;
import java.util.regex.Pattern;

/**
 * [12-03] 합격률을 공개 자료에서 읽는 규칙 (Spring·DB 없이 테스트 가능).
 *
 *  1) 국가기술자격 통계연보(PDF, 한국산업인력공단 발간 · 큐넷 공개)
 *     - 대한상공회의소·한국데이터산업진흥원 등 다른 시행기관 종목도 들어 있다 (컴퓨터활용능력 1·2급, 빅데이터분석기사).
 *     - 종목마다 "종목명 소계 전체 …" 줄 아래에 연도별 줄이 있다:
 *       "25 전체 필기접수 필기응시 필기합격 필기합격률 실기접수 실기응시 실기합격 실기합격률 취득자"
 *  2) 민간자격정보서비스(pqi.or.kr) 자격 상세 화면의 자격취득현황 표(id="grdStatTb")
 *     - 줄: 검정연도 · 자격등급 · 검정횟수 · 접수자수 · 응시자수 · 취득자수 · 합격률  (SQLD = "개발자", ADsP = "준전문가")
 */
public final class PassRateSources {

    private PassRateSources() {
    }

    /** 한 해 · 한 시험(필기/실기)의 합격률 */
    public record YearRate(int year, String examType, Integer applicants, Integer passed, BigDecimal rate) {
    }

    /** PDF 글자 추출. 표의 한 줄이 한 줄로 나오도록 위치 순서로 정렬한다 (정렬하지 않으면 칸이 따로 떨어져 나온다). */
    public static String pdfText(byte[] pdf) throws IOException {
        try (PDDocument doc = PDDocument.load(pdf)) {
            PDFTextStripper stripper = new PDFTextStripper();
            stripper.setSortByPosition(true);
            return stripper.getText(doc);
        }
    }

    private static final String NUM = "([\\d,]+)";
    private static final String PCT = "(\\d{1,3}(?:\\.\\d+)?)";
    /** 연도별 "전체" 줄 (여성 줄은 "여"로 시작해 걸리지 않는다). 줄바꿈이 섞여도 읽도록 공백은 모두 \s+ */
    private static final Pattern YEAR_ROW = Pattern.compile(
            "(?<![\\d~])(\\d{2})\\s+전체\\s+" + NUM + "\\s+" + NUM + "\\s+" + NUM + "\\s+" + PCT
                    + "\\s+" + NUM + "\\s+" + NUM + "\\s+" + NUM + "\\s+" + PCT + "\\s+" + NUM);

    /**
     * 통계연보 글자에서 한 종목의 연도별 필기·실기 합격률을 읽는다.
     * itemName 은 연보의 표기 그대로 ("컴퓨터활용능력1급", "컴퓨터활용능력2급", "빅데이터분석").
     * 종목을 찾지 못하면 빈 목록.
     */
    public static List<YearRate> parseYearbook(String text, String itemName) {
        List<YearRate> out = new ArrayList<>();
        if (text == null) return out;
        Matcher head = Pattern.compile("(?m)^[ \\t]*" + Pattern.quote(itemName) + "\\s+소계\\s+전체").matcher(text);
        if (!head.find()) return out;
        int from = head.end();
        // 다음 종목의 "소계" 줄 앞까지가 이 종목의 구간
        int next = text.indexOf("소계", from);
        String section = text.substring(from, next < 0 ? Math.min(text.length(), from + 4000) : next);
        Matcher m = YEAR_ROW.matcher(section);
        while (m.find()) {
            int year = 2000 + Integer.parseInt(m.group(1));
            out.add(new YearRate(year, "WRITTEN", num(m.group(3)), num(m.group(4)), new BigDecimal(m.group(5))));
            out.add(new YearRate(year, "PRACTICAL", num(m.group(7)), num(m.group(8)), new BigDecimal(m.group(9))));
        }
        return out;
    }

    private static final Pattern PQI_TABLE = Pattern.compile("<table[^>]*id=\"grdStatTb\"[^>]*>(.*?)</table>", Pattern.DOTALL);
    private static final Pattern TR = Pattern.compile("<tr[^>]*>(.*?)</tr>", Pattern.DOTALL);
    private static final Pattern TD = Pattern.compile("<td[^>]*>(.*?)</td>", Pattern.DOTALL);

    /**
     * 민간자격정보서비스 자격취득현황 표에서 한 등급의 연도별 합격률을 읽는다.
     * gradePrefix: 자격등급 칸이 이 글자로 시작하는 줄만 ("개발자" = SQLD, "준전문가" = ADsP). 필기만 있는 시험이라 WRITTEN 으로 돌려준다.
     */
    public static List<YearRate> parsePqi(String html, String gradePrefix) {
        List<YearRate> out = new ArrayList<>();
        if (html == null) return out;
        Matcher table = PQI_TABLE.matcher(html);
        if (!table.find()) return out;
        Matcher tr = TR.matcher(table.group(1));
        while (tr.find()) {
            List<String> cells = new ArrayList<>();
            Matcher td = TD.matcher(tr.group(1));
            while (td.find()) cells.add(td.group(1).replaceAll("<[^>]+>", "").trim());
            if (cells.size() < 7 || !cells.get(1).startsWith(gradePrefix)) continue;
            try {
                int year = Integer.parseInt(cells.get(0));
                Integer applicants = num(cells.get(4));
                Integer passed = num(cells.get(5));
                BigDecimal rate = new BigDecimal(cells.get(6).replace("%", "").trim());
                out.add(new YearRate(year, "WRITTEN", applicants, passed, rate));
            } catch (NumberFormatException e) {
                // 숫자가 아닌 줄은 건너뛴다
            }
        }
        return out;
    }

    private static Integer num(String s) {
        String d = s == null ? "" : s.replaceAll("[^0-9]", "");
        return d.isEmpty() ? null : Integer.valueOf(d);
    }
}
