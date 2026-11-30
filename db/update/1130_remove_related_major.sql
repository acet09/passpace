-- =====================================================================
-- [기존 DB 갱신용 · 11-30] 유사전공(RELATED) 집단 삭제
--   11-30 이전에 만든 DB(팀원 로컬·도커 서버)에만 한 번 실행. 01·02 로 새로 만든 DB 는 필요 없음
--   — 전공 / 비전공 / 구분 없음(전체) 세 가지로 정리
--   이유: 유사전공은 모든 자격증에서 표본 10건 미만이라 실제 계산은 늘 "전체" 값으로 대체됐다
--   - 회원·후기의 RELATED 는 NULL(구분 없음 = 전체 기준)로 바꾼다
--   - 참고 학습시간의 유사전공 행이 있으면 지운다 (전체 행은 그대로)
--   - 코드값 MajorType.RELATED 는 세 영역 공통 계약이라 남겨 두고, 화면·판정·집계에서만 쓰지 않는다
--   여러 번 실행해도 안전하다. 되돌릴 수 없으니 실행 전 맨 위 확인 결과를 기록해 둘 것
-- =====================================================================

-- 0) 실행 전 확인
SELECT 'USERS' AS t, COUNT(*) AS related_rows FROM USERS WHERE major_type = 'RELATED'
UNION ALL SELECT 'PASS_REVIEWS', COUNT(*) FROM PASS_REVIEWS WHERE major_type = 'RELATED'
UNION ALL SELECT 'STUDY_REFERENCE_STATS', COUNT(*) FROM STUDY_REFERENCE_STATS WHERE major_type = 'RELATED';

UPDATE USERS SET major_type = NULL WHERE major_type = 'RELATED';
UPDATE PASS_REVIEWS SET major_type = NULL WHERE major_type = 'RELATED';
DELETE FROM STUDY_REFERENCE_STATS WHERE major_type = 'RELATED';
