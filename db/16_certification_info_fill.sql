-- =====================================================================
-- [용성·11-29] 자격증 정보 빈칸 채우기 (앱에서 "공식 사이트에서 확인" 으로 보이던 값)
--   db/12~15 다음에 실행. 여러 번 실행해도 안전하다 (UPDATE 만, 값이 NULL 인 칸만 채움)
--   근거(2026 기준 조사, 확인일 2026-11-29)
--     정보처리기사 실기 : 필답형 20문항(각 5점) — 큐넷 종목 상세 인용 자료
--     SQLD             : 객관식 50문항, 90분 — 데이터자격검정(DataQ) 안내
--     빅데이터분석기사 : 필기 80문항·120분, 검정수수료 필기 17,800원 / 실기 40,800원 — DataQ 수수료
--     산업안전기사 실기: 복합형(필답형 1시간 + 작업형 1시간 정도), 실기 시간 120분
--   작업형·실무형(컴활 실기, 빅분기 실기, 산안기 실기, 전산회계)은 문항 수를 공개 기준으로 정할 수 없어 NULL 로 둔다
--   → 앱은 문항 수가 없으면 "시험 방식 참고" 로 보여 준다 (앱 수정 함께)
-- =====================================================================

-- 정보처리기사 실기: 20문항
UPDATE CERTIFICATION_EXAM_INFO e JOIN CERTIFICATIONS c ON c.certification_id = e.certification_id
   SET e.question_count = COALESCE(e.question_count, 20)
 WHERE c.source_exam_code = '1320' AND e.exam_type = 'PRACTICAL';

-- SQLD: 50문항, 90분
UPDATE CERTIFICATION_EXAM_INFO e JOIN CERTIFICATIONS c ON c.certification_id = e.certification_id
   SET e.question_count = COALESCE(e.question_count, 50),
       e.duration_minutes = COALESCE(e.duration_minutes, 90)
 WHERE c.source_exam_code = 'SQLD' AND e.exam_type = 'WRITTEN';

-- 빅데이터분석기사 필기: 17,800원, 80문항, 120분
UPDATE CERTIFICATION_EXAM_INFO e JOIN CERTIFICATIONS c ON c.certification_id = e.certification_id
   SET e.exam_fee = COALESCE(e.exam_fee, 17800),
       e.question_count = COALESCE(e.question_count, 80),
       e.duration_minutes = COALESCE(e.duration_minutes, 120)
 WHERE c.source_exam_code = 'BIGDATA' AND e.exam_type = 'WRITTEN';

-- 빅데이터분석기사 실기: 40,800원
UPDATE CERTIFICATION_EXAM_INFO e JOIN CERTIFICATIONS c ON c.certification_id = e.certification_id
   SET e.exam_fee = COALESCE(e.exam_fee, 40800)
 WHERE c.source_exam_code = 'BIGDATA' AND e.exam_type = 'PRACTICAL';

-- 산업안전기사 실기: 120분 (필답형 1시간 + 작업형 1시간 정도)
UPDATE CERTIFICATION_EXAM_INFO e JOIN CERTIFICATIONS c ON c.certification_id = e.certification_id
   SET e.duration_minutes = COALESCE(e.duration_minutes, 120)
 WHERE c.source_exam_code = 'SAFETY' AND e.exam_type = 'PRACTICAL';

-- 확인: 아직 비어 있는 칸 (문항 수 NULL 은 작업형·실무형이라 정상)
SELECT c.cert_name, e.exam_type, e.exam_fee, e.question_count, e.duration_minutes,
       e.exam_method IS NULL AS no_method, e.pass_criteria IS NULL AS no_pass
FROM CERTIFICATION_EXAM_INFO e JOIN CERTIFICATIONS c ON c.certification_id = e.certification_id
ORDER BY c.certification_id, e.exam_type DESC;
