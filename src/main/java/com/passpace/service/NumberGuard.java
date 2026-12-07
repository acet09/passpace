package com.passpace.service;

import java.math.BigDecimal;
import java.util.LinkedHashSet;
import java.util.Set;
import java.util.regex.Matcher;
import java.util.regex.Pattern;

/**
 * [동건] 처리 ⑤ 숫자 검증 (Spring 없이 테스트 가능한 순수 클래스)
 * LLM 답변에 나온 숫자가 Java 가 보낸 자료에 실제로 있는 숫자인지 확인한다.
 * → 원문·통계에 없는 시간·합격률을 LLM 이 지어내는 것을 막는다 (기획안 5.5)
 * 0~12 는 "1단계", "3월", "2주차" 같은 서수·월로 자주 쓰여 항상 허용한다.
 *
 * [12-06] 빠져나가던 두 가지를 막는다.
 *  - "2만 원", "3천 명"처럼 한국어 단위로 쓴 수는 값으로 바꿔 본다 (2만 → 20000). 예전에는 "2"만 보여서 통과했다.
 *  - 퍼센트(%)·금액(원)은 0~12 라도 자료에 같은 모양("10%", "5000원")이 있어야 한다.
 *    → "합격률은 10% 정도예요"처럼 작은 수로 지어낸 합격률·응시료를 막는다.
 */
public class NumberGuard {

    private static final Pattern NUMBER = Pattern.compile("\\d+(?:\\.\\d+)?");
    /** 한국어 큰 단위: "2만", "1.5만", "3천", "1억" */
    private static final Pattern KOREAN_UNIT = Pattern.compile("(\\d+(?:\\.\\d+)?)\\s?(억|만|천)(?![천만억])");
    /** 단위까지 맞아야 하는 수: 퍼센트·금액 */
    private static final Pattern STRICT = Pattern.compile("(\\d+(?:\\.\\d+)?)\\s*(%|퍼센트|원(?![칙리인래하]))");

    /** 자료 텍스트에 들어 있는 모든 숫자 + 0~12 + 퍼센트·금액 모양("45.2%", "19400원") */
    public Set<String> allowedNumbers(String payload) {
        Set<String> result = numbersIn(payload);
        for (int i = 0; i <= 12; i++) result.add(String.valueOf(i));
        result.addAll(strictIn(payload));
        return result;
    }

    /** 허용되지 않은 숫자 목록 (비어 있으면 통과). 숫자는 있어도 단위가 맞지 않는 퍼센트·금액은 "10%"처럼 단위를 붙여 돌려준다. */
    public Set<String> findViolations(String answer, Set<String> allowed) {
        Set<String> violations = numbersIn(answer);
        violations.removeAll(allowed);
        for (String token : strictIn(answer)) {
            String number = token.substring(0, token.length() - 1);
            if (!violations.contains(number) && !allowed.contains(token)) violations.add(token);
        }
        return violations;
    }

    /** "1,234" → 1234, "2.50" → 2.5, "03" → 3, "2만" → 20000 으로 맞춘 숫자들 */
    static Set<String> numbersIn(String text) {
        Set<String> found = new LinkedHashSet<>();
        if (text == null) return found;
        Matcher m = NUMBER.matcher(prepare(text));
        while (m.find()) found.add(normalize(m.group()));
        return found;
    }

    /** 퍼센트·금액: "45.2 %" → "45.2%", "19,400원" → "19400원", "2만 원" → "20000원" */
    static Set<String> strictIn(String text) {
        Set<String> found = new LinkedHashSet<>();
        if (text == null) return found;
        Matcher m = STRICT.matcher(prepare(text));
        while (m.find()) found.add(normalize(m.group(1)) + ("원".equals(m.group(2)) ? "원" : "%"));
        return found;
    }

    /** 천 단위 쉼표를 빼고 한국어 큰 단위를 숫자로 바꾼다 */
    private static String prepare(String text) {
        String plain = text.replaceAll("(?<=\\d),(?=\\d{3}(?:\\D|$))", "");
        Matcher m = KOREAN_UNIT.matcher(plain);
        StringBuilder sb = new StringBuilder();
        while (m.find()) {
            BigDecimal unit = switch (m.group(2)) {
                case "억" -> BigDecimal.valueOf(100_000_000L);
                case "만" -> BigDecimal.valueOf(10_000L);
                default -> BigDecimal.valueOf(1_000L);
            };
            String value = new BigDecimal(m.group(1)).multiply(unit).stripTrailingZeros().toPlainString();
            m.appendReplacement(sb, value);
        }
        m.appendTail(sb);
        return sb.toString();
    }

    static String normalize(String number) {
        try {
            return new BigDecimal(number.replace(",", "")).stripTrailingZeros().toPlainString();
        } catch (NumberFormatException e) {
            return number;
        }
    }
}
