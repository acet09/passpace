package com.passpace.service;

import com.fasterxml.jackson.databind.JsonNode;
import com.fasterxml.jackson.databind.ObjectMapper;
import com.passpace.constant.CollectSources;
import com.passpace.error.exception.CollectException;
import com.passpace.dto.collect.CollectDtos.CollectResult;
import com.passpace.dto.collect.CollectDtos.ExamScheduleItem;
import com.passpace.repository.ExamRoundRepository;
import com.passpace.repository.ExamRoundRepository.StoredRound;
import com.passpace.repository.SyncJobRepository;
import com.passpace.constant.ExamType;
import org.slf4j.Logger;
import org.slf4j.LoggerFactory;
import org.springframework.beans.factory.annotation.Value;
import org.springframework.stereotype.Service;

import java.io.IOException;
import java.net.URI;
import java.net.URLEncoder;
import java.net.http.HttpClient;
import java.net.http.HttpRequest;
import java.net.http.HttpResponse;
import java.nio.charset.StandardCharsets;
import java.time.Duration;
import java.time.LocalDate;
import java.util.ArrayList;
import java.util.Iterator;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;
import java.util.Objects;
import java.util.regex.Matcher;
import java.util.regex.Pattern;

/**
 * [용성] SQLD 시험일정 수집 - 공공데이터포털 "한국데이터산업진흥원_데이터 자격검정 시험 정보"(15062838) API
 *
 *  - 공식 기관 공공데이터 API (인증키는 정처기 일정 API 와 같은 passpace.collect.data-go-kr-key)
 *  - 파일데이터형이라 해마다 새 파일(uddi)이 추가된다 → API 문서(Swagger)에서 가장 최근 파일을 자동 선택
 *  - 응답에 2010년부터의 SQLD·SQLP·DAP 등이 섞여 있어
 *    시험명 "SQLD" + 시험구분 "일반검정" + 최근 2년 회차만 EXAM_ROUNDS 에 저장 (같은 회차 중복 행은 1개로)
 *
 * 응답 항목: 순번, 시험명, 시험구분, 회차, 시험일, 시험시작시간, 접수시작일, 접수마감일, 시험장소, 합격자발표일, 시험유형
 */
@Service
public class SqldScheduleCollectService {

    private static final Logger log = LoggerFactory.getLogger(SqldScheduleCollectService.class);
    private static final String SQLD_CODE = "SQLD";
    private static final String DOCS_URL = "https://infuser.odcloud.kr/oas/docs?namespace=15062838/v1";
    private static final String API_BASE = "https://api.odcloud.kr/api";
    /** Swagger summary 끝의 파일 날짜: "..._20260106" */
    private static final Pattern FILE_DATE = Pattern.compile("_(\\d{8})\\s*$");
    /** [11-14] 같은 API(15062838)에 ADsP 일정도 들어 있다 → ADsP 회차도 저장 (CERTIFICATIONS 에 ADSP 행이 없으면 건너뜀) */
    private static final String ADSP_CODE = "ADSP";
    private static final Pattern ADSP_NAME = Pattern.compile("(?i)ADsP|데이터\\s*분석\\s*준\\s*전문가");
    /**
     * [12-05] 같은 API 에 들어 있는 다른 데이터 자격: {자격증 코드, 시험명 규칙, 표시 이름}.
     * 시험명 예: "SQL 전문가(SQLP)", "데이터분석 전문가(ADP)-필기", "데이터 분석 전문가(ADP)-실기", "데이터아키텍처 준전문가(DAsP)"
     * CERTIFICATIONS 에 그 코드의 행이 없으면 건너뛴다.
     */
    private static final Object[][] MORE_CERTS = {
            {"SQLP", Pattern.compile("\\(SQLP\\)"), "SQLP"},
            {"ADP", Pattern.compile("\\(ADP\\)"), "ADP"},
            {"DASP", Pattern.compile("(?i)\\(DAsP\\)"), "DAsP"}};

    /** [11-14] 대상 연도: ExamCollectServiceImpl 과 같은 키. 0 이면 지금처럼 최근 2년, 그 밖이면 그 연도만 */
    @Value("${passpace.collect.exam-year:0}")
    private int configuredYear;

    private final ExamRoundRepository examRoundRepository;
    private final SyncJobRepository syncJobRepository;
    private final ObjectMapper objectMapper;
    private final String serviceKey;
    private final HttpClient http = HttpClient.newBuilder()
            .version(HttpClient.Version.HTTP_1_1)
            .connectTimeout(Duration.ofSeconds(10))
            .build();

    public SqldScheduleCollectService(ExamRoundRepository examRoundRepository, SyncJobRepository syncJobRepository,
                                      ObjectMapper objectMapper,
                                      @Value("${passpace.collect.data-go-kr-key:}") String serviceKey) {
        this.examRoundRepository = examRoundRepository;
        this.syncJobRepository = syncJobRepository;
        this.objectMapper = objectMapper;
        this.serviceKey = serviceKey == null ? "" : serviceKey.trim();
    }

    public synchronized CollectResult collect() {
        String mode = "API(15062838 데이터 자격검정 시험 정보)";
        if (serviceKey.isEmpty()) {
            return new CollectResult("SQLD_SCHEDULE", mode, 0, 0, 0, "SKIPPED",
                    "application-local.yml 에 data-go-kr-key 가 없습니다. 공공데이터포털 15062838 활용신청 후 같은 인증키를 쓰면 됩니다.");
        }
        long certId = examRoundRepository.findCertificationId(SQLD_CODE)
                .orElseThrow(() -> new IllegalStateException("CERTIFICATIONS 에 SQLD 가 없습니다 (db/02_seed.sql)."));

        long jobId = syncJobRepository.start(CollectSources.SQLD_SCHEDULE_API, "SQLD_SCHEDULE");
        int success = 0, skipped = 0;
        try {
            String path = latestFilePath();
            List<ExamScheduleItem> items = byYear(parse(get(API_BASE + path + "?page=1&perPage=1000&returnType=JSON&serviceKey="
                    + URLEncoder.encode(serviceKey, StandardCharsets.UTF_8)), LocalDate.now().minusYears(2)));
            if (items.isEmpty()) {
                syncJobRepository.finish(jobId, 0, 0, 0, "FAILED", "EMPTY_RESULT", "SQLD 회차 0건 - 기존 데이터 유지");
                return new CollectResult("SQLD_SCHEDULE", mode, 0, 0, 0, "FAILED", "SQLD 회차가 0건입니다. 기존 데이터를 유지합니다.");
            }
            for (ExamScheduleItem item : items) {
                var stored = examRoundRepository.find(certId, item.examYear(), item.roundNo(), item.examType().name());
                if (stored.isEmpty()) {
                    examRoundRepository.insert(certId, CollectSources.SQLD_SCHEDULE_API, SQLD_CODE, item);
                    success++;
                } else {
                    String changed = changedFields(stored.get(), item);
                    if (changed == null) {
                        examRoundRepository.touch(stored.get().examRoundId());
                        skipped++;
                    } else {
                        examRoundRepository.insertChangeLog(stored.get().examRoundId(), jobId, stored.get(), item, changed);
                        examRoundRepository.update(stored.get().examRoundId(), CollectSources.SQLD_SCHEDULE_API, item);
                        success++;
                    }
                }
            }
            String adspNote = collectAdsp(path, jobId);
            for (Object[] c : MORE_CERTS) {
                adspNote += " / " + collectByName(path, jobId, (String) c[0], (Pattern) c[1], (String) c[2]);
            }
            syncJobRepository.finish(jobId, success, 0, skipped, "SUCCESS", null, null);
            ExamScheduleItem last = items.get(items.size() - 1);
            return new CollectResult("SQLD_SCHEDULE", mode, success, 0, skipped, "SUCCESS",
                    "SQLD " + items.size() + "개 회차(" + yearLabel() + "): 저장·변경 " + success + "건, 변경 없음 " + skipped
                            + "건 / 가장 최근 제" + last.roundNo() + "회 시험일 " + last.examStart() + " / " + adspNote);
        } catch (CollectException e) {
            syncJobRepository.finish(jobId, success, 0, skipped, "FAILED", e.getFailType(), e.getMessage());
            return new CollectResult("SQLD_SCHEDULE", mode, success, 0, skipped, "FAILED", e.getMessage());
        }
    }

    /** [11-14] exam-year 가 정해져 있으면 그 연도 회차만 */
    private List<ExamScheduleItem> byYear(List<ExamScheduleItem> items) {
        if (configuredYear <= 0) return items;
        return items.stream().filter(i -> i.examYear() == configuredYear).toList();
    }

    private String yearLabel() {
        return configuredYear > 0 ? configuredYear + "년" : "최근 2년";
    }

    /**
     * [11-14] 같은 응답 파일에서 ADsP 일반검정 회차를 골라 저장. 날짜가 바뀐 회차만 수정하고 변경 기록을 남기는 규칙은 SQLD 와 같다.
     * ADSP 자격증 행이 없거나 실패해도 SQLD 결과에는 영향을 주지 않는다.
     */
    private String collectAdsp(String path, long jobId) {
        return collectByName(path, jobId, ADSP_CODE, ADSP_NAME, "ADsP");
    }

    /** [12-05] collectAdsp 를 자격증 코드·시험명 규칙만 바꿔 쓸 수 있게 한 것 (SQLP · ADP · DAsP) */
    private String collectByName(String path, long jobId, String code, Pattern name, String label) {
        var certId = examRoundRepository.findCertificationId(code);
        if (certId.isEmpty()) return label + " 건너뜀(CERTIFICATIONS 에 " + code + " 없음)";
        try {
            List<ExamScheduleItem> items = byYear(parseByName(get(API_BASE + path + "?page=1&perPage=1000&returnType=JSON&serviceKey="
                    + URLEncoder.encode(serviceKey, StandardCharsets.UTF_8)), LocalDate.now().minusYears(2), name, label));
            int saved = 0, same = 0;
            for (ExamScheduleItem item : items) {
                var stored = examRoundRepository.find(certId.get(), item.examYear(), item.roundNo(), item.examType().name());
                if (stored.isEmpty()) {
                    examRoundRepository.insert(certId.get(), CollectSources.SQLD_SCHEDULE_API, code, item);
                    saved++;
                } else {
                    String changed = changedFields(stored.get(), item);
                    if (changed == null) {
                        examRoundRepository.touch(stored.get().examRoundId());
                        same++;
                    } else {
                        examRoundRepository.insertChangeLog(stored.get().examRoundId(), jobId, stored.get(), item, changed);
                        examRoundRepository.update(stored.get().examRoundId(), CollectSources.SQLD_SCHEDULE_API, item);
                        saved++;
                    }
                }
            }
            return label + " " + items.size() + "개 회차: 저장·변경 " + saved + "건, 변경 없음 " + same + "건";
        } catch (CollectException e) {
            return label + " 실패: " + e.getMessage();
        }
    }

    /** [11-14] 시험명 조건만 다른 parse (ADsP 용). 일반검정 · from 이후 · 회차별 1건 · 시험일 순 */
    List<ExamScheduleItem> parseByName(String body, LocalDate from, Pattern name, String label) {
        JsonNode data = readJson(body).path("data");
        if (!data.isArray()) return List.of();
        Map<String, ExamScheduleItem> byRound = new LinkedHashMap<>();
        for (JsonNode d : data) {
            String examName = d.path("시험명").asText("");
            if (!name.matcher(examName).find()) continue;
            // [12-05] 시험명에 "실기" 가 있으면 실기 회차 (ADP 는 같은 회차에 필기·실기가 따로 있다)
            ExamType type = examName.contains("실기") ? ExamType.PRACTICAL : ExamType.WRITTEN;
            if (!"일반검정".equals(d.path("시험구분").asText(""))) continue;
            LocalDate exam = date(d.path("시험일").asText(""));
            int round = d.path("회차").asInt(-1);
            if (exam == null || round < 0 || exam.isBefore(from)) continue;
            byRound.putIfAbsent(round + ":" + type, new ExamScheduleItem(exam.getYear(), round, type,
                    date(d.path("접수시작일").asText("")), date(d.path("접수마감일").asText("")),
                    exam, exam, date(d.path("합격자발표일").asText("")),
                    label + " 제" + round + "회"));
        }
        List<ExamScheduleItem> items = new ArrayList<>(byRound.values());
        items.sort((a, b) -> a.examStart().compareTo(b.examStart()));
        return items;
    }

    /** [11-26] 최신 데이터 파일 원본 JSON (자격증 정보 수집에서 빅데이터분석기사 일정을 고를 때 사용). 키 없으면 null */
    String latestRawData() {
        if (serviceKey.isEmpty()) return null;
        return get(API_BASE + latestFilePath() + "?page=1&perPage=1000&returnType=JSON&serviceKey="
                + URLEncoder.encode(serviceKey, StandardCharsets.UTF_8));
    }

    /** API 문서에서 summary 날짜(_YYYYMMDD)가 가장 늦은 데이터 파일 경로 */
    String latestFilePath() {
        JsonNode docs = readJson(get(DOCS_URL));
        String best = null, bestDate = "";
        for (Iterator<Map.Entry<String, JsonNode>> it = docs.path("paths").fields(); it.hasNext(); ) {
            Map.Entry<String, JsonNode> e = it.next();
            Matcher m = FILE_DATE.matcher(e.getValue().path("get").path("summary").asText(""));
            String date = m.find() ? m.group(1) : "";
            if (best == null || date.compareTo(bestDate) > 0) {
                best = e.getKey();
                bestDate = date;
            }
        }
        if (best == null) throw new CollectException("PARSE_ERROR", "API 문서에서 데이터 파일 경로를 찾지 못했습니다.");
        log.info("SQLD 일정 API 파일 선택: {} ({})", best, bestDate);
        return best;
    }

    /** 응답 JSON → SQLD 일반검정 회차 (from 이후, 회차별 1건, 시험일 순) */
    List<ExamScheduleItem> parse(String body, LocalDate from) {
        JsonNode data = readJson(body).path("data");
        if (!data.isArray()) return List.of();
        Map<Integer, ExamScheduleItem> byRound = new LinkedHashMap<>();
        for (JsonNode d : data) {
            if (!d.path("시험명").asText("").contains("SQLD")) continue;
            if (!"일반검정".equals(d.path("시험구분").asText(""))) continue;
            LocalDate exam = date(d.path("시험일").asText(""));
            int round = d.path("회차").asInt(-1);
            if (exam == null || round < 0 || exam.isBefore(from)) continue;
            byRound.putIfAbsent(round, new ExamScheduleItem(exam.getYear(), round, ExamType.WRITTEN,
                    date(d.path("접수시작일").asText("")), date(d.path("접수마감일").asText("")),
                    exam, exam, date(d.path("합격자발표일").asText("")),
                    "SQLD 제" + round + "회"));
        }
        List<ExamScheduleItem> items = new ArrayList<>(byRound.values());
        items.sort((a, b) -> a.examStart().compareTo(b.examStart()));
        return items;
    }

    private String get(String url) {
        HttpRequest req = HttpRequest.newBuilder(URI.create(url)).timeout(Duration.ofSeconds(30))
                .header("Accept", "application/json").GET().build();
        try {
            HttpResponse<String> res = http.send(req, HttpResponse.BodyHandlers.ofString(StandardCharsets.UTF_8));
            if (res.statusCode() == 401 || res.statusCode() == 403) {
                throw new CollectException("HTTP_" + res.statusCode(),
                        "인증 실패(" + res.statusCode() + "). 공공데이터포털 15062838 활용신청 승인 여부와 인증키를 확인하세요.");
            }
            if (res.statusCode() >= 400) {
                throw new CollectException("HTTP_" + res.statusCode(), "API 호출 실패(" + res.statusCode() + ")");
            }
            return res.body();
        } catch (IOException e) {
            throw new CollectException("NETWORK", "API 연결 실패: " + e.getMessage());
        } catch (InterruptedException e) {
            Thread.currentThread().interrupt();
            throw new CollectException("NETWORK", "요청이 중단되었습니다");
        }
    }

    private JsonNode readJson(String body) {
        try {
            return objectMapper.readTree(body);
        } catch (IOException e) {
            throw new CollectException("PARSE_ERROR", "응답을 JSON 으로 읽지 못했습니다: " + e.getMessage());
        }
    }

    private static LocalDate date(String s) {
        if (s == null || s.length() < 10) return null;
        try {
            return LocalDate.parse(s.substring(0, 10).replace('.', '-'));
        } catch (Exception e) {
            return null;
        }
    }

    private static String changedFields(StoredRound b, ExamScheduleItem a) {
        List<String> c = new ArrayList<>();
        if (!Objects.equals(b.regStart(), a.regStart())) c.add("\"reg_start_at\"");
        if (!Objects.equals(b.regEnd(), a.regEnd())) c.add("\"reg_end_at\"");
        if (!Objects.equals(b.examStart(), a.examStart())) c.add("\"exam_start_date\"");
        if (!Objects.equals(b.resultDate(), a.resultDate())) c.add("\"result_date\"");
        return c.isEmpty() ? null : "[" + String.join(",", c) + "]";
    }
}
