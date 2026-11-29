-- =====================================================================
-- [용성·11-29] 합격률 고정값 (자동 수집이 없는 자격증: SQLD·ADsP·컴활 1·2급·빅분기·전산회계 1·2급)
--   db/12~16 다음에 실행. 여러 번 실행해도 안전하다
--   [수집값 우선] 고정값 행은 출처 DATA_SOURCES 9(사람이 넣은 고정값)로 표시한다
--     - 서버는 그 자격증에 수집한 합격률 행이 하나라도 있으면 고정값 행을 숨긴다 (JdbcCertificationInfoQuery)
--     - 수집기가 고정값 행을 갱신하면 출처 표시를 지운다 (CertInfoCollectService)
--     - 같은 자격증·연도·회차·구분 행이 이미 있으면 합격률이 비어 있을 때만 채우고(수집값을 덮지 않음), 없으면 새 행을 넣는다
--     - 연도 단위 통계(회차 없음)는 round_no = NULL, 시험일 = 그해 12월 31일로 넣는다
--       (시험일이 비어 있으면 일정 화면에 '다가오는 시험' 으로 잘못 잡힐 수 있어 지난 날짜로 둔다)
--   앱은 최근 3건만 보여 준다 (PASS_RATE_LIMIT = 3)
--   출처 (확인일 2026-11-29)
--     SQLD    : 2022 응시 32,474·합격 15,845(48.79%) / 2021 56.54% / 2023 47.81% — 데이터자격검정 공개치 인용 자료
--     ADsP    : 2021~2023 응시·합격자 — 와우패스 수험정보(데이터자격검정 공개치)
--     컴활    : 2024 1급 필기 171,271·39,396 / 실기 6.9%, 2급 필기 226,313·72,126 / 실기 139,854·60,857,
--               2025 1급 필기 26.9%·실기 8.8%, 2급 필기 34.8%·실기 44.1% — 국가기술자격 통계연보 인용 자료
--     빅분기  : 11회 실기 4,076·2,232 / 12회 필기 10,067·2,914 / 12회 실기 3,783·1,749 — 회차별 합격자 발표 정리 자료
--     전산회계: 122회(2025-09-28) 1급 57.45%·2급 47.87% / 123회(2025-12-06) 1급 49.28%·2급 49.23% — 한국세무사회 발표 인용 자료
-- 되돌리기: 맨 아래 주석
-- =====================================================================

-- 0) 출처: 사람이 넣은 고정값
INSERT INTO DATA_SOURCES (source_id, source_name, source_type, provider_name, base_url, active_yn, created_at)
SELECT 9, '공개 자료 확인 고정값(사람이 입력)', 'MANUAL', '패스페이스', NULL, 'Y', NOW()
FROM DUAL WHERE NOT EXISTS (SELECT 1 FROM DATA_SOURCES WHERE source_id = 9);

-- 0-1) 이 파일의 이전 판(출처 표시 없음)으로 넣은 행에 출처 표시
UPDATE EXAM_ROUNDS
   SET source_id = 9
 WHERE source_id IS NULL AND reg_start_at IS NULL AND pass_rate IS NOT NULL
   AND source_exam_code IN ('SQLD', 'ADSP', 'CA1', 'CA2', 'BIGDATA', 'ACC1', 'ACC2');

CREATE TEMPORARY TABLE IF NOT EXISTS tmp_pass_rates (
  code VARCHAR(20), y INT, r INT NULL, t VARCHAR(20), ex DATE,
  applicants INT NULL, passed INT NULL, rate DECIMAL(5,2)
);
DELETE FROM tmp_pass_rates;

INSERT INTO tmp_pass_rates (code, y, r, t, ex, applicants, passed, rate) VALUES
  ('SQLD',    2021, NULL, 'WRITTEN',   '2021-12-31', NULL,   NULL,   56.54),
  ('SQLD',    2022, NULL, 'WRITTEN',   '2022-12-31', 32474,  15845,  48.79),
  ('SQLD',    2023, NULL, 'WRITTEN',   '2023-12-31', NULL,   NULL,   47.81),
  ('ADSP',    2021, NULL, 'WRITTEN',   '2021-12-31', 23346,  12340,  52.86),
  ('ADSP',    2022, NULL, 'WRITTEN',   '2022-12-31', 30517,  19310,  63.28),
  ('ADSP',    2023, NULL, 'WRITTEN',   '2023-12-31', 44202,  28350,  64.14),
  ('CA1',     2024, NULL, 'WRITTEN',   '2024-12-31', 171271, 39396,  23.00),
  ('CA1',     2024, NULL, 'PRACTICAL', '2024-12-31', NULL,   11713,   6.90),
  ('CA1',     2025, NULL, 'WRITTEN',   '2025-12-31', NULL,   NULL,   26.90),
  ('CA1',     2025, NULL, 'PRACTICAL', '2025-12-31', NULL,   NULL,    8.80),
  ('CA2',     2024, NULL, 'WRITTEN',   '2024-12-31', 226313, 72126,  31.87),
  ('CA2',     2024, NULL, 'PRACTICAL', '2024-12-31', 139854, 60857,  43.51),
  ('CA2',     2025, NULL, 'WRITTEN',   '2025-12-31', NULL,   NULL,   34.80),
  ('CA2',     2025, NULL, 'PRACTICAL', '2025-12-31', NULL,   NULL,   44.10),
  ('BIGDATA', 2025, 11,   'PRACTICAL', '2025-11-29', 4076,   2232,   54.76),
  ('BIGDATA', 2026, 12,   'WRITTEN',   '2026-04-04', 10067,  2914,   28.95),
  ('BIGDATA', 2026, 12,   'PRACTICAL', '2026-06-20', 3783,   1749,   46.23),
  ('ACC1',    2025, 122,  'WRITTEN',   '2025-09-28', NULL,   NULL,   57.45),
  ('ACC1',    2025, 123,  'WRITTEN',   '2025-12-06', NULL,   NULL,   49.28),
  ('ACC2',    2025, 122,  'WRITTEN',   '2025-09-28', NULL,   NULL,   47.87),
  ('ACC2',    2025, 123,  'WRITTEN',   '2025-12-06', NULL,   NULL,   49.23);

-- 1) 이미 있는 회차 행에는 합격률이 비어 있을 때만 채운다 (수집값·일정 값은 건드리지 않음)
UPDATE EXAM_ROUNDS e
JOIN CERTIFICATIONS c ON c.certification_id = e.certification_id
JOIN tmp_pass_rates v ON v.code = c.source_exam_code AND e.exam_year = v.y
                     AND e.round_no <=> v.r AND UPPER(e.exam_type) = v.t
   SET e.applicant_count = COALESCE(e.applicant_count, v.applicants),
       e.pass_count      = COALESCE(e.pass_count, v.passed),
       e.pass_rate       = v.rate
 WHERE e.pass_rate IS NULL;

-- 2) 없는 행은 새로 넣는다 (지난 시험이므로 시험일만 넣음)
INSERT INTO EXAM_ROUNDS (certification_id, source_id, source_exam_code, exam_year, round_no, exam_type,
                         exam_date, exam_start_date, exam_end_date, applicant_count, pass_count, pass_rate, last_synced_at)
SELECT c.certification_id, 9, c.source_exam_code, v.y, v.r, v.t, v.ex, v.ex, v.ex,
       v.applicants, v.passed, v.rate, NOW()
FROM tmp_pass_rates v
JOIN CERTIFICATIONS c ON c.source_exam_code = v.code
WHERE NOT EXISTS (SELECT 1 FROM EXAM_ROUNDS e
                  WHERE e.certification_id = c.certification_id AND e.exam_year = v.y
                    AND e.round_no <=> v.r AND UPPER(e.exam_type) = v.t);

DROP TEMPORARY TABLE tmp_pass_rates;

-- 확인: 자격증별 합격률 행 수 (정처기·산안기는 자동 수집분)
SELECT c.certification_id, c.cert_name, COUNT(e.pass_rate) AS pass_rate_rows
FROM CERTIFICATIONS c LEFT JOIN EXAM_ROUNDS e ON e.certification_id = c.certification_id
GROUP BY c.certification_id, c.cert_name ORDER BY 1;

-- [되돌리기] 이 파일로 새로 넣은 행만 지운다 (기존 행에 채운 합격률은 남음)
-- DELETE FROM EXAM_ROUNDS WHERE source_id = 9;
