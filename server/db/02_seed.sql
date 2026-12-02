-- =====================================================================
-- 02_seed.sql : 기준 데이터 (01_schema.sql 다음에 실행, 01 을 다시 실행했으면 02 도 다시)
--   = 11-30 까지의 옛 03·09·11·13·14·15·16·17 을 실행한 최종 결과를 한 파일로 정리
--     (옛 03 의 테스트용 더미 후기 48건은 뺐다 → 옛 04 더미 삭제 파일도 필요 없음)
--   자격증 9종: 1 정보처리기사(1320) · 2 SQLD · 3 컴활 1급(CA1) · 4 ADsP · 5 산업안전기사(SAFETY)
--               6 컴활 2급(CA2) · 7 빅데이터분석기사(BIGDATA) · 8 전산회계 1급(ACC1) · 9 전산회계 2급(ACC2)
--     → 자격증 번호는 고정 (앱 플래너 key "db-5-WRITTEN" 등). 코드값은 CertificateDetector 와 같아야 한다
--
--   ※ 배포(도커) DB 를 데이터 덤프(90_passpace_data.sql)로 채울 때는 이 파일을 넣지 않는다
--     (덤프에 기준 데이터가 모두 들어 있다. 둘 다 넣으면 과목 번호가 어긋날 수 있음)
--   ※ 값의 출처는 각 구역 주석. 수험정보 사이트 재인용이 많아 공식 사이트로 최종 확인 권장
-- =====================================================================
USE passpace_merged;

-- ---------------------------------------------------------------------
-- 1. 수집 출처 (번호 고정: 코드 CollectSources 가 이 번호를 쓴다)
--    permission_checked_at: 약관·robots.txt·AI 활용 허용 여부를 사람이 확인한 날짜 (비어 있는 CRAWL 출처는 수집 안 함)
--    9 = 공개 자료를 보고 사람이 넣은 고정값 → 같은 자격증에 수집값이 생기면 화면이 고정값을 숨긴다
-- ---------------------------------------------------------------------
INSERT INTO DATA_SOURCES (source_id, source_name, source_type, provider_name, base_url, active_yn, created_at, permission_checked_at) VALUES
 (1, '국가자격 시험일정 조회 API(15074408)', 'API', '한국산업인력공단', 'https://apis.data.go.kr/B490007/qualExamSchd/getQualExamSchdList', 'Y', NOW(), NULL),
 (2, '샘플 시험일정(실제 일정 아님)', 'SAMPLE', '패스페이스', NULL, 'Y', NOW(), NULL),
 (3, 'velog 합격·불합격 후기', 'CRAWL', 'velog', 'https://velog.io', 'Y', NOW(), '2026-11-03 00:00:00'),
 (4, '테스트용 더미 후기(지어낸 데이터)', 'DUMMY', '패스페이스', NULL, 'Y', NOW(), NULL),
 (5, '이용자 직접 입력 후기', 'USER_INPUT', '패스페이스', NULL, 'Y', NOW(), NULL),
 (6, '공개 학습일지 기반 잠정 추정(소수 사례)', 'PROVISIONAL', '패스페이스', NULL, 'Y', NOW(), NULL),
 (7, '티스토리 합격·불합격 후기', 'CRAWL', 'tistory', 'https://www.tistory.com', 'Y', NOW(), NULL),
 (8, '데이터 자격검정 시험 정보 API(15062838)', 'API', '한국데이터산업진흥원', 'https://api.odcloud.kr/api/15062838/v1', 'Y', NOW(), NULL),
 (9, '공개 자료 확인 고정값(사람이 입력)', 'MANUAL', '패스페이스', NULL, 'Y', NOW(), NULL);

-- ---------------------------------------------------------------------
-- 2. 자격증 9종 · 과목 (과목명은 공식 출제기준으로 최종 확인 필요, '확인 필요' 표시)
--    전산회계는 이론+실무를 한 번에 보는 시험 → WRITTEN 하나로 저장 (SQLD·ADsP 와 같은 방식)
-- ---------------------------------------------------------------------
INSERT INTO CERTIFICATIONS (certification_id, cert_name, cert_type, issuing_org, source_exam_code, active_yn, pass_criteria) VALUES
 (1, '정보처리기사', '국가기술자격(기사)', '한국산업인력공단', '1320', 'Y', '필기: 과목당 40점 이상·전 과목 평균 60점 이상 / 실기: 60점 이상 (큐넷에서 확인 필요)'),
 (2, 'SQLD', '국가공인 민간자격', '한국데이터산업진흥원', 'SQLD', 'Y', '과목별 40% 이상·총점 60점 이상 (데이터자격검정 홈페이지에서 확인 필요)'),
 (3, '컴퓨터활용능력 1급', '국가기술자격', '대한상공회의소', 'CA1', 'Y', NULL),
 (4, 'ADsP', '국가공인 민간자격', '한국데이터산업진흥원', 'ADSP', 'Y', NULL),
 (5, '산업안전기사', '국가기술자격(기사)', '한국산업인력공단', 'SAFETY', 'Y', '필기: 과목당 40점 이상·전 과목 평균 60점 이상 / 실기: 60점 이상 (큐넷에서 확인 필요)'),
 (6, '컴퓨터활용능력 2급', '국가기술자격', '대한상공회의소', 'CA2', 'Y', NULL),
 (7, '빅데이터분석기사', '국가기술자격(기사)', '한국데이터산업진흥원', 'BIGDATA', 'Y', '필기: 과목당 40점 이상·전 과목 평균 60점 이상 / 실기: 60점 이상 (데이터자격검정에서 확인 필요)'),
 (8, '전산회계 1급', '국가공인 민간자격', '한국세무사회', 'ACC1', 'Y', '100점 만점에 70점 이상 (과락 없음)'),
 (9, '전산회계 2급', '국가공인 민간자격', '한국세무사회', 'ACC2', 'Y', '100점 만점에 70점 이상 (과락 없음)');

INSERT INTO CERTIFICATION_SUBJECTS (certification_subject_id, certification_id, subject_name, exam_type, base_hours, no_base_hours, display_order, scope_version, official_reference_url, source_id, verified_at) VALUES
 (1, 1, '소프트웨어 개발', 'WRITTEN', NULL, NULL, 1, '2027~2029', NULL, NULL, NULL),
 (2, 1, '데이터베이스 구축', 'WRITTEN', NULL, NULL, 2, '2027~2029', NULL, NULL, NULL),
 (3, 1, '프로그래밍 언어 활용', 'WRITTEN', NULL, NULL, 3, '2027~2029', NULL, NULL, NULL),
 (4, 1, '정보시스템 구축관리', 'WRITTEN', NULL, NULL, 4, '2027~2029', NULL, NULL, NULL),
 (5, 1, '정보처리 실무', 'PRACTICAL', NULL, NULL, 1, '2027~2029', NULL, NULL, NULL),
 (6, 2, '데이터 모델링의 이해', 'WRITTEN', NULL, NULL, 1, '2024~', NULL, NULL, NULL),
 (7, 2, 'SQL 기본 및 활용', 'WRITTEN', NULL, NULL, 2, '2024~', NULL, NULL, NULL),
 (8, 3, '컴퓨터 일반', 'WRITTEN', NULL, NULL, 1, '2024~2026', NULL, NULL, NULL),
 (9, 3, '스프레드시트 일반', 'WRITTEN', NULL, NULL, 2, '2024~2026', NULL, NULL, NULL),
 (10, 3, '데이터베이스 일반', 'WRITTEN', NULL, NULL, 3, '2024~2026', NULL, NULL, NULL),
 (11, 3, '스프레드시트 실무', 'PRACTICAL', NULL, NULL, 1, '2024~2026', NULL, NULL, NULL),
 (12, 3, '데이터베이스 실무', 'PRACTICAL', NULL, NULL, 2, '2024~2026', NULL, NULL, NULL),
 (13, 4, '데이터 이해', 'WRITTEN', NULL, NULL, 1, '2026', NULL, NULL, NULL),
 (14, 4, '데이터분석 기획', 'WRITTEN', NULL, NULL, 2, '2026', NULL, NULL, NULL),
 (15, 4, '데이터분석', 'WRITTEN', NULL, NULL, 3, '2026', NULL, NULL, NULL),
 (16, 5, '산업재해 예방 및 안전보건교육', 'WRITTEN', NULL, NULL, 1, '확인 필요', NULL, NULL, NULL),
 (17, 5, '인간공학 및 위험성 평가·관리', 'WRITTEN', NULL, NULL, 2, '확인 필요', NULL, NULL, NULL),
 (18, 5, '기계·기구 및 설비 안전관리', 'WRITTEN', NULL, NULL, 3, '확인 필요', NULL, NULL, NULL),
 (19, 5, '전기설비 안전관리', 'WRITTEN', NULL, NULL, 4, '확인 필요', NULL, NULL, NULL),
 (20, 5, '화학설비 안전관리', 'WRITTEN', NULL, NULL, 5, '확인 필요', NULL, NULL, NULL),
 (21, 5, '건설공사 안전관리', 'WRITTEN', NULL, NULL, 6, '확인 필요', NULL, NULL, NULL),
 (22, 5, '산업안전관리 실무', 'PRACTICAL', NULL, NULL, 1, '확인 필요', NULL, NULL, NULL),
 (23, 6, '컴퓨터 일반', 'WRITTEN', NULL, NULL, 1, '2024~2026', NULL, NULL, NULL),
 (24, 6, '스프레드시트 일반', 'WRITTEN', NULL, NULL, 2, '2024~2026', NULL, NULL, NULL),
 (25, 6, '스프레드시트 실무', 'PRACTICAL', NULL, NULL, 1, '2024~2026', NULL, NULL, NULL),
 (26, 7, '빅데이터 분석 기획', 'WRITTEN', NULL, NULL, 1, '확인 필요', NULL, NULL, NULL),
 (27, 7, '빅데이터 탐색', 'WRITTEN', NULL, NULL, 2, '확인 필요', NULL, NULL, NULL),
 (28, 7, '빅데이터 모델링', 'WRITTEN', NULL, NULL, 3, '확인 필요', NULL, NULL, NULL),
 (29, 7, '빅데이터 결과 해석', 'WRITTEN', NULL, NULL, 4, '확인 필요', NULL, NULL, NULL),
 (30, 7, '빅데이터 분석 실무', 'PRACTICAL', NULL, NULL, 1, '확인 필요', NULL, NULL, NULL),
 (31, 8, '이론 (회계원리·원가회계·세무회계)', 'WRITTEN', NULL, NULL, 1, '2026', NULL, NULL, NULL),
 (32, 8, '실무 (KcLep 프로그램)', 'WRITTEN', NULL, NULL, 2, '2026', NULL, NULL, NULL),
 (33, 9, '이론 (회계원리)', 'WRITTEN', NULL, NULL, 1, '2026', NULL, NULL, NULL),
 (34, 9, '실무 (KcLep 프로그램)', 'WRITTEN', NULL, NULL, 2, '2026', NULL, NULL, NULL);

-- ---------------------------------------------------------------------
-- 3. 참고 학습시간 잠정값 (PROVISIONAL, 평균 아님)
--    정처기·SQLD: 공개 학습일지 1~2건 기반 (동건 정리)
--    컴활 1급·ADsP: 공식 문항·배점 비율 (mean_hours 는 비율로만 쓰인다 = 동건 플래너 총 시간 × 공식 비율)
--    후기 수집 뒤 관리자 [기준 학습시간 갱신]을 실행하면 유효 표본 10건 이상인 조합은 VERIFIED 행이 생겨 우선 쓰인다
-- ---------------------------------------------------------------------
INSERT INTO STUDY_REFERENCE_STATS (certification_id, exam_type, mean_hours, min_hours, max_hours, sample_count, base_date, certification_subject_id, major_type, stat_status, source_id, source_note, stat_key, updated_at) VALUES
 (1, 'WRITTEN', 23.93, NULL, NULL, 1, '2026-11-07', NULL, NULL, 'PROVISIONAL', 6, '2026 합격자 1명 일지(구 5과목)를 2027 4과목에 임시 대응. 평균 아님', '1:WRITTEN:ALL:ALL', NOW()),
 (1, 'WRITTEN', 5.98, NULL, NULL, 1, '2026-12-02', 1, NULL, 'PROVISIONAL', 6, '총 23.93시간을 2027 4과목에 균등 분배 (과목별 실측 아님)', '1:WRITTEN:1:ALL', NOW()),
 (1, 'WRITTEN', 5.98, NULL, NULL, 1, '2026-12-02', 2, NULL, 'PROVISIONAL', 6, '총 23.93시간을 2027 4과목에 균등 분배 (과목별 실측 아님)', '1:WRITTEN:2:ALL', NOW()),
 (1, 'WRITTEN', 5.98, NULL, NULL, 1, '2026-12-02', 3, NULL, 'PROVISIONAL', 6, '총 23.93시간을 2027 4과목에 균등 분배 (과목별 실측 아님)', '1:WRITTEN:3:ALL', NOW()),
 (1, 'WRITTEN', 5.98, NULL, NULL, 1, '2026-12-02', 4, NULL, 'PROVISIONAL', 6, '총 23.93시간을 2027 4과목에 균등 분배 (과목별 실측 아님)', '1:WRITTEN:4:ALL', NOW()),
 (1, 'PRACTICAL', 60.25, NULL, NULL, 1, '2026-11-07', NULL, NULL, 'PROVISIONAL', 6, '2025 실기 합격 후기 1건 자기보고. 평균 아님', '1:PRACTICAL:ALL:ALL', NOW()),
 (1, 'PRACTICAL', 60.25, NULL, NULL, 1, '2026-11-07', 5, NULL, 'PROVISIONAL', 6, '실기 단일 과목 = 전체 시간', '1:PRACTICAL:5:ALL', NOW()),
 (2, 'WRITTEN', 19.00, NULL, NULL, 1, '2026-11-07', NULL, NULL, 'PROVISIONAL', 6, '2026 SQLD 합격자 1명 일지. 평균 아님', '2:WRITTEN:ALL:ALL', NOW()),
 (2, 'WRITTEN', 7.60, NULL, NULL, 1, '2026-11-07', 6, NULL, 'PROVISIONAL', 6, '모델링 단독 120분 + 공통 840분 비율배분', '2:WRITTEN:6:ALL', NOW()),
 (2, 'WRITTEN', 11.40, NULL, NULL, 1, '2026-11-07', 7, NULL, 'PROVISIONAL', 6, 'SQL 단독 180분 + 공통 840분 비율배분', '2:WRITTEN:7:ALL', NOW()),
 (3, 'WRITTEN', 12.83, NULL, NULL, 0, '2026-11-20', 8, NULL, 'PROVISIONAL', NULL, '공식 문항 수 비율 20/60. 과목별 실측 아님', '3:WRITTEN:8:ALL', NOW()),
 (3, 'WRITTEN', 12.83, NULL, NULL, 0, '2026-11-20', 9, NULL, 'PROVISIONAL', NULL, '공식 문항 수 비율 20/60. 과목별 실측 아님', '3:WRITTEN:9:ALL', NOW()),
 (3, 'WRITTEN', 12.83, NULL, NULL, 0, '2026-11-20', 10, NULL, 'PROVISIONAL', NULL, '공식 문항 수 비율 20/60. 과목별 실측 아님', '3:WRITTEN:10:ALL', NOW()),
 (3, 'PRACTICAL', 30.00, NULL, NULL, 0, '2026-11-20', 11, NULL, 'PROVISIONAL', NULL, '공식 배점 비율 100/200. 과목별 실측 아님', '3:PRACTICAL:11:ALL', NOW()),
 (3, 'PRACTICAL', 30.00, NULL, NULL, 0, '2026-11-20', 12, NULL, 'PROVISIONAL', NULL, '공식 배점 비율 100/200. 과목별 실측 아님', '3:PRACTICAL:12:ALL', NOW()),
 (4, 'WRITTEN', 8.74, NULL, NULL, 0, '2026-11-20', 13, NULL, 'PROVISIONAL', NULL, '공식 문항 수 비율 10/50 (합격자 1인 실제 일정 1일:1일:3일과 일치). 과목별 실측 아님', '4:WRITTEN:13:ALL', NOW()),
 (4, 'WRITTEN', 8.74, NULL, NULL, 0, '2026-11-20', 14, NULL, 'PROVISIONAL', NULL, '공식 문항 수 비율 10/50. 과목별 실측 아님', '4:WRITTEN:14:ALL', NOW()),
 (4, 'WRITTEN', 26.22, NULL, NULL, 0, '2026-11-20', 15, NULL, 'PROVISIONAL', NULL, '공식 문항 수 비율 30/50. 과목별 실측 아님', '4:WRITTEN:15:ALL', NOW());

-- ---------------------------------------------------------------------
-- 4. 지원 자격증 정보 메뉴 (확인일 2026-11-26 ~ 11-29)
--    출처: 정처기 inflearn·linkareer 2026 정리 / SQLD glasswallet·DataQ 안내 / ADsP linkareer·tilnote(DataQ 인용)
--          컴활 foxcg·thewiki·yugacrew(대한상의 인용) / 산안기 glasswallet(Q-Net 인용)·machuda·kric
--          빅분기 linkareer·DataQ 수수료 / 전산회계 winspec·wowpass·yugacrew(한국세무사회 인용)
--    작업형·실무형(컴활 실기, 빅분기 실기, 산안기 실기, 전산회계)은 문항 수를 정할 수 없어 NULL → 앱은 "시험 방식 참고"
--    정처기·산안기 시험 정보는 관리자 "자격증 정보 수집"(큐넷 API)이 수집한 칸만 덮어쓴다
-- ---------------------------------------------------------------------
INSERT INTO CERTIFICATION_INFO (certification_id, grade, category, summary, eligibility, eligibility_check_url, always_open_yn, written_exemption, required_items, validity, refund_note, refund_url, result_notice, related_certs, official_url, apply_url, info_verified_at) VALUES
 (1, '기사', 'IT', '소프트웨어 개발·데이터베이스·정보시스템 기초를 다루는 IT 대표 국가기술자격', '학력·경력 요건 있음 (4년제 대학 졸업(예정)자는 학과 무관 등)\n필기 합격 후 응시자격 서류를 기간 안에 내야 함', 'https://www.q-net.or.kr', 'N', '필기 합격 발표일부터 2년간 필기 면제', NULL, '없음 (갱신 불필요)', NULL, NULL, NULL, 'SQLD, 정보처리산업기사', 'https://www.q-net.or.kr', 'https://www.q-net.or.kr', '2026-11-26'),
 (2, NULL, '데이터', 'SQL 활용 능력을 검정하는 데이터 분야 입문 자격', '제한 없음', NULL, 'N', NULL, NULL, '합격 후 2년 지나면 효력 정지, 무료 온라인 보수교육 1회 이수 시 영구', NULL, NULL, NULL, 'SQLP, ADsP', 'https://www.dataq.or.kr', 'https://www.dataq.or.kr', '2026-11-26'),
 (3, '1급', '사무·회계', '스프레드시트·데이터베이스 활용 능력을 검정하는 사무 자격', '제한 없음', NULL, 'Y', '필기 합격일부터 2년 안에 실기 응시', NULL, '없음 (평생 유효)', NULL, NULL, '필기: 다음 날 오전 10시 / 실기: 응시 주(수~화) 기준 2주 뒤 화요일 오전 10시', '컴퓨터활용능력 2급', 'https://license.korcham.net', 'https://license.korcham.net', '2026-11-26'),
 (4, NULL, '데이터', '데이터 분석 기획·통계 기초를 검정하는 데이터 분야 입문 자격', '제한 없음', NULL, 'N', NULL, NULL, '없음 (평생 유효)', NULL, NULL, NULL, '빅데이터분석기사, SQLD', 'https://www.dataq.or.kr', 'https://www.dataq.or.kr', '2026-11-26'),
 (5, '기사', '안전', '사업장의 산업재해 예방 계획을 세우고 안전 관리 업무를 맡는 기사 등급 자격', '학력·경력 요건 있음 (관련 학과 졸업(예정), 실무 경력 등)\n큐넷 응시자격 자가진단으로 확인', 'https://www.q-net.or.kr', 'N', '필기 합격 발표일부터 2년간 필기 면제', NULL, '없음 (갱신 불필요)', NULL, NULL, NULL, '산업안전산업기사, 건설안전기사', 'https://www.q-net.or.kr', 'https://www.q-net.or.kr', '2026-11-26'),
 (6, '2급', '사무·회계', '스프레드시트 활용 능력을 검정하는 사무 자격 (컴활 1급의 아래 단계)', '제한 없음', NULL, 'Y', '필기 합격일부터 2년 안에 실기 응시', NULL, '없음 (평생 유효)', NULL, NULL, '필기: 다음 날 오전 10시 / 실기: 응시 주(수~화) 기준 2주 뒤 화요일 오전 10시', '컴퓨터활용능력 1급', 'https://license.korcham.net', 'https://license.korcham.net', '2026-11-26'),
 (7, '기사', '데이터', '빅데이터 분석 기획·수집·처리·분석·시각화를 다루는 데이터 분야 국가기술자격', '학력·경력 요건 있음 (기사 등급 기준)\n필기 합격 후 응시자격 서류를 기간 안에 내야 함', 'https://www.dataq.or.kr', 'N', '필기 합격자 발표일부터 2년간 필기 면제', NULL, '없음 (갱신 불필요)', NULL, NULL, NULL, 'ADsP, SQLD, ADP', 'https://www.dataq.or.kr', 'https://www.dataq.or.kr', '2026-11-26'),
 (8, '1급', '사무·회계', '재무회계·원가회계·부가가치세 기초와 회계 프로그램 실무를 검정하는 회계 자격', '제한 없음', NULL, 'N', NULL, NULL, NULL, NULL, NULL, '한국세무사회 홈페이지와 ARS(060-700-1921)', '전산회계 2급, 전산세무 2급', 'https://license.kacpta.or.kr', 'https://license.kacpta.or.kr', '2026-11-26'),
 (9, '2급', '사무·회계', '회계원리와 회계 프로그램(KcLep) 기초 실무를 검정하는 회계 입문 자격', '제한 없음', NULL, 'N', NULL, NULL, NULL, NULL, NULL, '한국세무사회 홈페이지와 ARS(060-700-1921)', '전산회계 1급', 'https://license.kacpta.or.kr', 'https://license.kacpta.or.kr', '2026-11-26');

INSERT INTO CERTIFICATION_EXAM_INFO (certification_id, exam_type, exam_fee, question_count, duration_minutes, exam_method, pass_criteria, scope_year) VALUES
 (1, 'WRITTEN', 19400, 100, 150, 'CBT · 객관식 4지 택일 (5과목)', '과목당 40점 이상 + 전 과목 평균 60점 이상', NULL),
 (1, 'PRACTICAL', 22600, 20, 150, '필답형 (정보처리 실무)', '100점 만점에 60점 이상', NULL),
 (2, 'WRITTEN', 50000, 50, 90, '객관식 필기 (실기 없음)', '총점 60점 이상 + 과목별 40% 미만 과락', NULL),
 (3, 'WRITTEN', 20500, 60, 60, 'CBT · 객관식 (상시시험)', '과목당 40점 이상 + 평균 60점 이상', NULL),
 (3, 'PRACTICAL', 25000, NULL, 90, '컴퓨터 작업형 (엑셀 45분 + 액세스 45분)', '두 과목 모두 70점 이상', NULL),
 (4, 'WRITTEN', 50000, 50, 90, 'PBT(지필) · 객관식 (실기 없음)', '총점 60점 이상 + 과목별 40% 미만 과락 (데이터 이해 8점·기획 8점·분석 24점 미만)', NULL),
 (5, 'WRITTEN', 19400, 120, 180, 'CBT · 객관식 4지 택일 (6과목)', '과목당 40점 이상 + 전 과목 평균 60점 이상', NULL),
 (5, 'PRACTICAL', 34600, NULL, 120, '복합형: 필답형(1시간, 55점) + 작업형(1시간 정도, 45점)', '100점 만점에 60점 이상', NULL),
 (6, 'WRITTEN', 20500, 40, 40, 'CBT · 객관식 (상시시험)', '과목당 40점 이상 + 평균 60점 이상', NULL),
 (6, 'PRACTICAL', 25000, NULL, 40, '컴퓨터 작업형 (엑셀)', '100점 만점에 70점 이상', NULL),
 (7, 'WRITTEN', 17800, 80, 120, '객관식 필기 (4과목)', '과목당 40점 이상 + 전 과목 평균 60점 이상', NULL),
 (7, 'PRACTICAL', 40800, NULL, 180, '작업형 (코드로 데이터 수집·전처리·모형 구축·평가)', '100점 만점에 60점 이상', NULL),
 (8, 'WRITTEN', 30000, NULL, 60, '이론 30% (객관식 4지 선다) + 실무 70% (KcLep 프로그램)', '100점 만점에 70점 이상 (과락 없음)', NULL),
 (9, 'WRITTEN', 30000, NULL, 60, '이론 30% (객관식 4지 선다) + 실무 70% (KcLep 프로그램)', '100점 만점에 70점 이상 (과락 없음)', NULL);

-- ---------------------------------------------------------------------
-- 5. 시험 회차 고정값
--   (1) 남은 2026 일정 (출처 NULL): 전산회계 제129회 — 한국세무사회 원문 인용(yugacrew) / 빅분기 제13회 실기 — wowpass
--       빅분기 일정은 관리자 "자격증 정보 수집"이 공공 API 에서 다시 가져온다
--   (2) 합격률 고정값 (출처 9, 자동 수집이 없는 자격증. 확인일 2026-11-29)
--       SQLD 2021~2023, ADsP 2021~2023 — 데이터자격검정 공개치 인용(와우패스 등)
--       컴활 1·2급 2024~2025 — 국가기술자격 통계연보 인용 / 빅분기 11·12회 — 회차별 합격자 발표 정리
--       전산회계 122·123회 — 한국세무사회 발표 인용
--       연도 단위 통계는 회차 NULL, 시험일 = 그해 12월 31일 (비우면 '다가오는 시험'으로 잘못 잡힘)
--   정처기·SQLD 실제 일정과 정처기·산안기 합격률은 관리자 화면 수집 버튼으로 채운다
-- ---------------------------------------------------------------------
INSERT INTO EXAM_ROUNDS (certification_id, source_id, source_exam_code, exam_year, round_no, exam_type, reg_start_at, reg_end_at, add_reg_start_at, add_reg_end_at, exam_date, exam_start_date, exam_end_date, result_date, last_synced_at, applicant_count, pass_count, pass_rate) VALUES
 (7, NULL, 'BIGDATA', 2026, 13, 'PRACTICAL', '2026-10-26 10:00:00', '2026-10-30 18:00:00', NULL, NULL, '2026-11-28', '2026-11-28', '2026-11-28', '2026-12-18', NOW(), NULL, NULL, NULL),
 (8, NULL, 'ACC1', 2026, 129, 'WRITTEN', '2026-11-05 10:00:00', '2026-11-11 18:00:00', NULL, NULL, '2026-12-05', '2026-12-05', '2026-12-05', '2026-12-24', NOW(), NULL, NULL, NULL),
 (9, NULL, 'ACC2', 2026, 129, 'WRITTEN', '2026-11-05 10:00:00', '2026-11-11 18:00:00', NULL, NULL, '2026-12-05', '2026-12-05', '2026-12-05', '2026-12-24', NOW(), NULL, NULL, NULL),
 (2, 9, 'SQLD', 2021, NULL, 'WRITTEN', NULL, NULL, NULL, NULL, '2021-12-31', '2021-12-31', '2021-12-31', NULL, NOW(), NULL, NULL, 56.54),
 (2, 9, 'SQLD', 2022, NULL, 'WRITTEN', NULL, NULL, NULL, NULL, '2022-12-31', '2022-12-31', '2022-12-31', NULL, NOW(), 32474, 15845, 48.79),
 (2, 9, 'SQLD', 2023, NULL, 'WRITTEN', NULL, NULL, NULL, NULL, '2023-12-31', '2023-12-31', '2023-12-31', NULL, NOW(), NULL, NULL, 47.81),
 (3, 9, 'CA1', 2024, NULL, 'WRITTEN', NULL, NULL, NULL, NULL, '2024-12-31', '2024-12-31', '2024-12-31', NULL, NOW(), 171271, 39396, 23.00),
 (3, 9, 'CA1', 2024, NULL, 'PRACTICAL', NULL, NULL, NULL, NULL, '2024-12-31', '2024-12-31', '2024-12-31', NULL, NOW(), NULL, 11713, 6.90),
 (3, 9, 'CA1', 2025, NULL, 'WRITTEN', NULL, NULL, NULL, NULL, '2025-12-31', '2025-12-31', '2025-12-31', NULL, NOW(), NULL, NULL, 26.90),
 (3, 9, 'CA1', 2025, NULL, 'PRACTICAL', NULL, NULL, NULL, NULL, '2025-12-31', '2025-12-31', '2025-12-31', NULL, NOW(), NULL, NULL, 8.80),
 (4, 9, 'ADSP', 2021, NULL, 'WRITTEN', NULL, NULL, NULL, NULL, '2021-12-31', '2021-12-31', '2021-12-31', NULL, NOW(), 23346, 12340, 52.86),
 (4, 9, 'ADSP', 2022, NULL, 'WRITTEN', NULL, NULL, NULL, NULL, '2022-12-31', '2022-12-31', '2022-12-31', NULL, NOW(), 30517, 19310, 63.28),
 (4, 9, 'ADSP', 2023, NULL, 'WRITTEN', NULL, NULL, NULL, NULL, '2023-12-31', '2023-12-31', '2023-12-31', NULL, NOW(), 44202, 28350, 64.14),
 (6, 9, 'CA2', 2024, NULL, 'WRITTEN', NULL, NULL, NULL, NULL, '2024-12-31', '2024-12-31', '2024-12-31', NULL, NOW(), 226313, 72126, 31.87),
 (6, 9, 'CA2', 2024, NULL, 'PRACTICAL', NULL, NULL, NULL, NULL, '2024-12-31', '2024-12-31', '2024-12-31', NULL, NOW(), 139854, 60857, 43.51),
 (6, 9, 'CA2', 2025, NULL, 'WRITTEN', NULL, NULL, NULL, NULL, '2025-12-31', '2025-12-31', '2025-12-31', NULL, NOW(), NULL, NULL, 34.80),
 (6, 9, 'CA2', 2025, NULL, 'PRACTICAL', NULL, NULL, NULL, NULL, '2025-12-31', '2025-12-31', '2025-12-31', NULL, NOW(), NULL, NULL, 44.10),
 (7, 9, 'BIGDATA', 2025, 11, 'PRACTICAL', NULL, NULL, NULL, NULL, '2025-11-29', '2025-11-29', '2025-11-29', NULL, NOW(), 4076, 2232, 54.76),
 (7, 9, 'BIGDATA', 2026, 12, 'WRITTEN', NULL, NULL, NULL, NULL, '2026-04-04', '2026-04-04', '2026-04-04', NULL, NOW(), 10067, 2914, 28.95),
 (7, 9, 'BIGDATA', 2026, 12, 'PRACTICAL', NULL, NULL, NULL, NULL, '2026-06-20', '2026-06-20', '2026-06-20', NULL, NOW(), 3783, 1749, 46.23),
 (8, 9, 'ACC1', 2025, 122, 'WRITTEN', NULL, NULL, NULL, NULL, '2025-09-28', '2025-09-28', '2025-09-28', NULL, NOW(), NULL, NULL, 57.45),
 (8, 9, 'ACC1', 2025, 123, 'WRITTEN', NULL, NULL, NULL, NULL, '2025-12-06', '2025-12-06', '2025-12-06', NULL, NOW(), NULL, NULL, 49.28),
 (9, 9, 'ACC2', 2025, 122, 'WRITTEN', NULL, NULL, NULL, NULL, '2025-09-28', '2025-09-28', '2025-09-28', NULL, NOW(), NULL, NULL, 47.87),
 (9, 9, 'ACC2', 2025, 123, 'WRITTEN', NULL, NULL, NULL, NULL, '2025-12-06', '2025-12-06', '2025-12-06', NULL, NOW(), NULL, NULL, 49.23);

-- ---------------------------------------------------------------------
-- 6. 관리자 지정 (회원가입은 항상 USER). 가입한 뒤 아이디를 넣고 이 한 줄만 따로 실행 → 그 계정으로 다시 로그인
-- ---------------------------------------------------------------------
-- UPDATE USERS SET role = 'ADMIN' WHERE login_id = '관리자로_쓸_아이디';

-- 확인: 9 / 34 / 18 / 9 / 14 / 24 가 나오면 성공
SELECT (SELECT COUNT(*) FROM CERTIFICATIONS) AS certs, (SELECT COUNT(*) FROM CERTIFICATION_SUBJECTS) AS subjects,
       (SELECT COUNT(*) FROM STUDY_REFERENCE_STATS) AS ref_stats, (SELECT COUNT(*) FROM CERTIFICATION_INFO) AS cert_info,
       (SELECT COUNT(*) FROM CERTIFICATION_EXAM_INFO) AS exam_info, (SELECT COUNT(*) FROM EXAM_ROUNDS) AS exam_rounds;
