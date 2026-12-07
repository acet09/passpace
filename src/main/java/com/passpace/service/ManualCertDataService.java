package com.passpace.service;

import com.fasterxml.jackson.databind.JsonNode;
import com.fasterxml.jackson.databind.ObjectMapper;
import com.passpace.constant.CollectSources;
import com.passpace.dto.collect.CollectDtos.CollectResult;
import org.slf4j.Logger;
import org.slf4j.LoggerFactory;
import org.springframework.beans.factory.annotation.Value;
import org.springframework.boot.context.event.ApplicationReadyEvent;
import org.springframework.context.event.EventListener;
import org.springframework.jdbc.core.JdbcTemplate;
import org.springframework.stereotype.Component;

import java.io.InputStream;
import java.nio.file.Files;
import java.nio.file.Path;
import java.nio.file.Paths;
import java.nio.file.StandardCopyOption;
import java.util.ArrayList;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;
import java.util.Objects;

/**
 * [12-05] 수기 입력 자격증 자료를 파일에서 읽어 DB 에 넣는다 (값을 자바 코드에 적지 않는다).
 *
 *  파일: {data-dir}/manual/certs.json  (없으면 프로그램 안의 기본 파일 resources/collect/manual_certs.json 을 복사)
 *  읽는 때: 서버 시작, 관리자 화면 "수기 자료 다시 읽기" (POST /admin/collect/jobs/sync/start, target=MANUAL)
 *
 *  넣는 것: CERTIFICATIONS · CERTIFICATION_SUBJECTS · CERTIFICATION_EXAM_INFO · CERTIFICATION_INFO · EXAM_ROUNDS
 *
 *  수집값 우선 규칙 (수집이 가능해지면 수집한 값이 수기 값을 대신한다)
 *   - 시험 정보·자격증 정보의 칸: DB 값이 비어 있거나 "지난번에 이 파일로 넣은 값 그대로"일 때만 파일 값으로 바꾼다.
 *     수집이나 사람이 DB 에서 바꾼 칸은 건드리지 않는다. 지난번 값은 manual/.applied.json 에 둔다.
 *   - 시험일정: 그 회차 행이 없으면 넣고, 있으면 출처가 예상(2)·수기(9)인 행만 고친다. 공공 API 가 넣은 행은 그대로 둔다.
 *     ("projected": true → 출처 2 = 화면에 예상으로 표시)
 *   - 과목: 없는 과목만 더한다. 이미 있는 과목은 이름·번호를 바꾸지 않는다 (후기 과목 언급·학습계획이 번호를 쓴다).
 *   - "active": true 인 자격증은 과목이 들어간 뒤 active_yn 을 'Y' 로 바꾼다.
 */
@Component
public class ManualCertDataService {

    private static final Logger log = LoggerFactory.getLogger(ManualCertDataService.class);
    private static final String DEFAULT_RESOURCE = "/collect/manual_certs.json";

    /** 파일의 이름 → DB 열 (자격증 정보) */
    private static final Map<String, String> INFO_COLUMNS = columns("grade", "grade", "category", "category", "summary", "summary",
            "eligibility", "eligibility", "eligibilityCheckUrl", "eligibility_check_url", "writtenExemption", "written_exemption",
            "requiredItems", "required_items", "validity", "validity", "refundNote", "refund_note", "refundUrl", "refund_url",
            "resultNotice", "result_notice", "relatedCerts", "related_certs", "officialUrl", "official_url", "applyUrl", "apply_url");
    /** 파일의 이름 → DB 열 (시험 정보) */
    private static final Map<String, String> EXAM_COLUMNS = columns("fee", "exam_fee", "questions", "question_count",
            "minutes", "duration_minutes", "method", "exam_method", "passCriteria", "pass_criteria", "scopeYear", "scope_year");

    private final JdbcTemplate jdbc;
    private final Path file, appliedFile;
    private final ObjectMapper json = new ObjectMapper();

    public ManualCertDataService(JdbcTemplate jdbc, @Value("${passpace.collect.data-dir:collect-data}") String dataDir) {
        this.jdbc = jdbc;
        Path dir = Paths.get(dataDir).toAbsolutePath().normalize().resolve("manual");
        this.file = dir.resolve("certs.json");
        this.appliedFile = dir.resolve(".applied.json");
    }

    @EventListener(ApplicationReadyEvent.class)
    public void onStart() {
        CollectResult r = apply();
        if (r.success() > 0 || !"SUCCESS".equals(r.status())) log.info("수기 자격증 자료: {}", r.message());
    }

    /** 파일을 읽어 DB 에 반영한다. 여러 번 실행해도 결과가 같다 */
    public synchronized CollectResult apply() {
        String mode = "수기 자료 파일(manual/certs.json)";
        int changed = 0, failed = 0, kept = 0;
        List<String> notes = new ArrayList<>();
        JsonNode root, previous;
        try {
            if (Files.notExists(file)) copyDefault();
            root = json.readTree(Files.readString(file));
            int added = addMissingDefaults(root);
            if (added > 0) log.info("수기 자격증 자료: 기본 파일에 새로 생긴 자격증 {}종을 manual/certs.json 에 더했습니다", added);
            previous = Files.exists(appliedFile) ? json.readTree(Files.readString(appliedFile)) : json.createObjectNode();
        } catch (Exception e) {
            return new CollectResult("MANUAL", mode, 0, 1, 0, "FAILED", "파일을 읽지 못했습니다: " + e.getMessage());
        }
        String verifiedAt = text(root.path("verifiedAt"));
        for (JsonNode c : root.path("certs")) {
            String code = text(c.path("code"));
            try {
                int[] n = applyCert(c, findCert(previous, code), verifiedAt);
                changed += n[0];
                kept += n[1];
            } catch (Exception e) {
                failed++;
                notes.add(code + " 실패: " + e.getMessage());
                log.warn("수기 자격증 자료: {} 를 넣지 못했습니다: {}", code, e.getMessage());
            }
        }
        if (failed == 0) {
            try {
                Files.copy(file, appliedFile, StandardCopyOption.REPLACE_EXISTING);
            } catch (Exception e) {
                notes.add("반영 기록(.applied.json)을 쓰지 못했습니다: " + e.getMessage());
            }
        }
        String message = "자격증 " + root.path("certs").size() + "종 · 넣거나 바꾼 값 " + changed + "건 · 수집값이 있어 그대로 둔 값 " + kept + "건"
                + (notes.isEmpty() ? "" : " / " + String.join(" / ", notes));
        return new CollectResult("MANUAL", mode, changed, failed, kept, failed == 0 ? "SUCCESS" : "FAILED", message);
    }

    /** @return {넣거나 바꾼 값 수, 수집값이 있어 그대로 둔 값 수} */
    private int[] applyCert(JsonNode c, JsonNode prev, String verifiedAt) {
        String code = text(c.path("code"));
        if (code == null || code.isBlank()) throw new IllegalArgumentException("code 가 없습니다");
        int changed = 0, kept = 0;
        if (count("SELECT COUNT(*) FROM CERTIFICATIONS WHERE source_exam_code = ?", code) == 0) {
            changed += jdbc.update("INSERT INTO CERTIFICATIONS (cert_name, cert_type, issuing_org, source_exam_code, active_yn) VALUES (?, ?, ?, ?, 'N')",
                    text(c.path("name")), text(c.path("type")), text(c.path("org")), code);
        }
        long id = Objects.requireNonNull(jdbc.queryForObject(
                "SELECT MIN(certification_id) FROM CERTIFICATIONS WHERE source_exam_code = ?", Long.class, code));

        // 과목: 없는 것만 더한다
        var subjects = c.path("subjects").fields();
        while (subjects.hasNext()) {
            var e = subjects.next();
            int order = 1;
            for (JsonNode name : e.getValue()) {
                if (count("SELECT COUNT(*) FROM CERTIFICATION_SUBJECTS WHERE certification_id = ? AND exam_type = ? AND subject_name = ?",
                        id, e.getKey(), name.asText()) == 0) {
                    changed += jdbc.update("INSERT INTO CERTIFICATION_SUBJECTS (certification_id, subject_name, exam_type, display_order) VALUES (?, ?, ?, ?)",
                            id, name.asText(), e.getKey(), order);
                }
                order++;
            }
        }

        // 시험 정보: 시험 구분마다 한 줄
        for (JsonNode exam : c.path("exams")) {
            String type = text(exam.path("examType"));
            if (count("SELECT COUNT(*) FROM CERTIFICATION_EXAM_INFO WHERE certification_id = ? AND exam_type = ?", id, type) == 0) {
                jdbc.update("INSERT INTO CERTIFICATION_EXAM_INFO (certification_id, exam_type) VALUES (?, ?)", id, type);
            }
            int[] n = updateCells("CERTIFICATION_EXAM_INFO", "certification_id = ? AND exam_type = ?", new Object[]{id, type},
                    EXAM_COLUMNS, exam, findExam(prev, type));
            changed += n[0];
            kept += n[1];
        }

        // 자격증 정보
        JsonNode info = c.path("info");
        if (info.isObject()) {
            boolean created = false;
            if (count("SELECT COUNT(*) FROM CERTIFICATION_INFO WHERE certification_id = ?", id) == 0) {
                jdbc.update("INSERT INTO CERTIFICATION_INFO (certification_id, always_open_yn) VALUES (?, ?)", id,
                        info.path("alwaysOpen").asBoolean(false) ? "Y" : "N");
                created = true;
            }
            int[] n = updateCells("CERTIFICATION_INFO", "certification_id = ?", new Object[]{id}, INFO_COLUMNS, info, prev.path("info"));
            // 상시 시험 여부는 NULL 이 될 수 없는 열이라 따로 본다 (지난번 파일 값 그대로일 때만 바꾼다)
            String open = info.path("alwaysOpen").asBoolean(false) ? "Y" : "N";
            String current = jdbc.queryForObject("SELECT always_open_yn FROM CERTIFICATION_INFO WHERE certification_id = ?", String.class, id);
            if (!open.equals(current) && prev.path("info").has("alwaysOpen")
                    && (prev.path("info").path("alwaysOpen").asBoolean(false) ? "Y" : "N").equals(current)) {
                n[0] += jdbc.update("UPDATE CERTIFICATION_INFO SET always_open_yn = ? WHERE certification_id = ?", open, id);
            }
            if ((created || n[0] > 0) && verifiedAt != null) {
                jdbc.update("UPDATE CERTIFICATION_INFO SET info_verified_at = ? WHERE certification_id = ?", verifiedAt, id);
            }
            changed += n[0];
            kept += n[1];
        }

        // 시험일정
        for (JsonNode r : c.path("rounds")) {
            int[] n = applyRound(id, code, r);
            changed += n[0];
            kept += n[1];
        }
        JsonNode same = c.path("sameRoundsAs");
        if (same.isObject()) {
            // 일정이 같은 다른 자격증(예: 기사·산업기사)의 그 해 회차를 없는 것만 옮긴다 (예상 출처로 표시)
            changed += jdbc.update("INSERT IGNORE INTO EXAM_ROUNDS (certification_id, source_id, source_exam_code, exam_year, round_no, exam_type, "
                            + "reg_start_at, reg_end_at, add_reg_start_at, add_reg_end_at, exam_date, exam_start_date, exam_end_date, result_date, last_synced_at) "
                            + "SELECT ?, ?, ?, r.exam_year, r.round_no, r.exam_type, r.reg_start_at, r.reg_end_at, r.add_reg_start_at, r.add_reg_end_at, "
                            + "r.exam_date, r.exam_start_date, r.exam_end_date, r.result_date, NOW() "
                            + "FROM EXAM_ROUNDS r JOIN CERTIFICATIONS s ON s.certification_id = r.certification_id "
                            + "WHERE s.source_exam_code = ? AND r.exam_year = ?",
                    id, CollectSources.PROJECTED_SCHEDULE, code, text(same.path("code")), same.path("year").asInt());
        }

        if (c.path("active").asBoolean(false)
                && count("SELECT COUNT(*) FROM CERTIFICATION_SUBJECTS WHERE certification_id = ?", id) > 0) {
            changed += jdbc.update("UPDATE CERTIFICATIONS SET active_yn = 'Y' WHERE certification_id = ? AND active_yn <> 'Y'", id);
        }
        return new int[]{changed, kept};
    }

    private int[] applyRound(long id, String code, JsonNode r) {
        int year = r.path("year").asInt(), round = r.path("round").asInt();
        String type = text(r.path("examType")), examStart = text(r.path("examStart"));
        if (examStart == null) throw new IllegalArgumentException(year + "년 " + round + "회 examStart 가 없습니다");
        long source = r.path("projected").asBoolean(false) ? CollectSources.PROJECTED_SCHEDULE : CollectSources.MANUAL_FIXED;
        Object[] dates = {text(r.path("regStart")), text(r.path("regEnd")), examStart, examStart,
                text(r.path("examEnd")) == null ? examStart : text(r.path("examEnd")), text(r.path("result"))};
        List<Map<String, Object>> rows = jdbc.queryForList("SELECT exam_round_id, source_id, DATE(reg_start_at) a, DATE(reg_end_at) b, "
                + "exam_date c, exam_start_date d, exam_end_date e, result_date f FROM EXAM_ROUNDS "
                + "WHERE certification_id = ? AND exam_year = ? AND round_no = ? AND exam_type = ?", id, year, round, type);
        if (rows.isEmpty()) {
            jdbc.update("INSERT INTO EXAM_ROUNDS (certification_id, source_id, source_exam_code, exam_year, round_no, exam_type, "
                            + "reg_start_at, reg_end_at, exam_date, exam_start_date, exam_end_date, result_date, last_synced_at) "
                            + "VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, NOW())",
                    id, source, code, year, round, type, dates[0], dates[1], dates[2], dates[3], dates[4], dates[5]);
            return new int[]{1, 0};
        }
        Map<String, Object> row = rows.get(0);
        Number rowSource = (Number) row.get("source_id");
        // 공공 API 등 수집이 넣은 회차는 그대로 둔다
        if (rowSource != null && rowSource.longValue() != CollectSources.PROJECTED_SCHEDULE
                && rowSource.longValue() != CollectSources.MANUAL_FIXED) return new int[]{0, 1};
        if (rowSource == null) {
            // 출처가 빈 행 = 합격률 수집이 만든(또는 갱신한) 회차. 날짜가 비어 있을 때만 날짜를 채우고 출처는 건드리지 않는다
            if (row.get("c") != null || row.get("d") != null) return new int[]{0, 1};
            jdbc.update("UPDATE EXAM_ROUNDS SET reg_start_at = ?, reg_end_at = ?, exam_date = ?, exam_start_date = ?, exam_end_date = ?, result_date = ? "
                    + "WHERE exam_round_id = ?", dates[0], dates[1], dates[2], dates[3], dates[4], dates[5], row.get("exam_round_id"));
            return new int[]{1, 0};
        }
        boolean same = rowSource != null && rowSource.longValue() == source;
        String[] keys = {"a", "b", "c", "d", "e", "f"};
        for (int i = 0; same && i < keys.length; i++) same = same(row.get(keys[i]), dates[i]);
        if (same) return new int[]{0, 0};
        jdbc.update("UPDATE EXAM_ROUNDS SET source_id = ?, reg_start_at = ?, reg_end_at = ?, exam_date = ?, exam_start_date = ?, "
                        + "exam_end_date = ?, result_date = ?, last_synced_at = NOW() WHERE exam_round_id = ?",
                source, dates[0], dates[1], dates[2], dates[3], dates[4], dates[5], row.get("exam_round_id"));
        return new int[]{1, 0};
    }

    /**
     * 한 줄의 여러 칸을 파일 값으로 맞춘다.
     * DB 값이 비어 있거나 지난번 파일 값과 같을 때만 바꾸고, 그 밖(수집·직접 수정)은 그대로 둔다.
     * 파일에 없는 이름은 건드리지 않는다. 열 이름은 이 클래스의 고정 목록만 쓴다.
     */
    private int[] updateCells(String table, String where, Object[] key, Map<String, String> columns, JsonNode now, JsonNode before) {
        Map<String, Object> row = jdbc.queryForMap("SELECT " + String.join(", ", columns.values()) + " FROM " + table + " WHERE " + where, key);
        int changed = 0, kept = 0;
        for (var e : columns.entrySet()) {
            if (!now.has(e.getKey())) continue;
            Object value = value(now.get(e.getKey())), current = row.get(e.getValue());
            if (same(current, value)) continue;
            boolean mine = current == null || (before != null && before.has(e.getKey()) && same(current, value(before.get(e.getKey()))));
            if (!mine) {
                kept++;
                continue;
            }
            Object[] args = new Object[key.length + 1];
            args[0] = value;
            System.arraycopy(key, 0, args, 1, key.length);
            changed += jdbc.update("UPDATE " + table + " SET " + e.getValue() + " = ? WHERE " + where, args);
        }
        return new int[]{changed, kept};
    }

    private void copyDefault() throws Exception {
        Files.createDirectories(file.getParent());
        try (InputStream in = ManualCertDataService.class.getResourceAsStream(DEFAULT_RESOURCE)) {
            if (in == null) throw new IllegalStateException("기본 파일이 없습니다: " + DEFAULT_RESOURCE);
            Files.copy(in, file);
        }
    }

    /**
     * [12-07] 기본 파일(프로그램 안)에는 있는데 manual/certs.json 에 없는 자격증(code 기준)을 파일 끝에 더하고 저장한다.
     * manual/certs.json 은 처음 한 번만 복사되므로, 이것이 없으면 나중에 기본 파일에 추가한 자격증
     * (예: 리눅스마스터 2급 1차·2차)이 이미 서버를 돌려 본 PC 에서는 DB 에 들어가지 않는다.
     * 이미 있는 자격증은 건드리지 않는다 (파일에서 고친 값이 그대로 남는다).
     *
     * @return 더한 자격증 수
     */
    private int addMissingDefaults(JsonNode root) throws Exception {
        if (!(root.path("certs") instanceof com.fasterxml.jackson.databind.node.ArrayNode certs)) return 0;
        JsonNode defaults;
        try (InputStream in = ManualCertDataService.class.getResourceAsStream(DEFAULT_RESOURCE)) {
            if (in == null) return 0;
            defaults = json.readTree(in);
        }
        int added = 0;
        for (JsonNode c : defaults.path("certs")) {
            String code = text(c.path("code"));
            if (code == null || findCert(root, code).isObject()) continue;
            certs.add(c);
            added++;
        }
        if (added > 0) Files.writeString(file, json.writerWithDefaultPrettyPrinter().writeValueAsString(root));
        return added;
    }

    private static JsonNode findCert(JsonNode root, String code) {
        for (JsonNode c : root.path("certs")) if (Objects.equals(text(c.path("code")), code)) return c;
        return com.fasterxml.jackson.databind.node.MissingNode.getInstance();
    }

    private static JsonNode findExam(JsonNode cert, String examType) {
        for (JsonNode e : cert.path("exams")) if (Objects.equals(text(e.path("examType")), examType)) return e;
        return null;
    }

    private static String text(JsonNode n) {
        return n == null || n.isMissingNode() || n.isNull() ? null : n.asText();
    }

    private static Object value(JsonNode n) {
        if (n == null || n.isNull() || n.isMissingNode()) return null;
        return n.isNumber() ? (Object) n.asLong() : n.asText();
    }

    /** DB 값과 파일 값을 글자로 바꿔 비교한다 (숫자 형·날짜 형 차이를 없앤다) */
    private static boolean same(Object a, Object b) {
        return Objects.equals(a == null ? null : String.valueOf(a), b == null ? null : String.valueOf(b));
    }

    private int count(String sql, Object... args) {
        Integer n = jdbc.queryForObject(sql, Integer.class, args);
        return n == null ? 0 : n;
    }

    private static Map<String, String> columns(String... pairs) {
        Map<String, String> m = new LinkedHashMap<>();
        for (int i = 0; i < pairs.length; i += 2) m.put(pairs[i], pairs[i + 1]);
        return m;
    }
}
