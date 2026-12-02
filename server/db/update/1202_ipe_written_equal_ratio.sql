-- =====================================================================
-- [기존 DB 갱신용 · 12-02 · 동건] 정보처리기사 필기(2027 4과목) 과목 비율을 균등 분배로
--   12-02 이전에 만든 DB(팀원 로컬·도커 서버)에만 한 번 실행. 01·02 로 새로 만든 DB 는 필요 없음
--   이유: 구 소프트웨어 설계+개발을 새 '소프트웨어 개발' 한 과목에 합쳐 그 과목만 47%(다른 과목의 약 두 배)였다.
--         과목이 합쳐졌다고 공부량이 두 배라는 근거가 없어 4과목 25%씩으로 바꾼다.
--   영향: 이 4줄은 과목 "비율"로만 쓰인다 (후기 실측 총 시간 × 비율 = 과목별 기준시간).
--         총 시간(1:WRITTEN:ALL:ALL, VERIFIED 행)은 바꾸지 않는다. 이미 저장한 학습계획도 바뀌지 않는다.
--   여러 번 실행해도 안전하다.
--   [되돌리기] mean_hours 를 11.13 / 5.71 / 2.78 / 4.31 (과목 1~4 순서)로 되돌린다.
-- =====================================================================

-- 0) 실행 전 확인
SELECT stat_key, mean_hours, source_note FROM STUDY_REFERENCE_STATS
WHERE stat_key IN ('1:WRITTEN:1:ALL', '1:WRITTEN:2:ALL', '1:WRITTEN:3:ALL', '1:WRITTEN:4:ALL') ORDER BY stat_key;

UPDATE STUDY_REFERENCE_STATS
   SET mean_hours = 5.98,
       base_date = '2026-12-02',
       source_note = '총 23.93시간을 2027 4과목에 균등 분배 (과목별 실측 아님)',
       updated_at = NOW()
 WHERE stat_key IN ('1:WRITTEN:1:ALL', '1:WRITTEN:2:ALL', '1:WRITTEN:3:ALL', '1:WRITTEN:4:ALL')
   AND stat_status = 'PROVISIONAL';

-- 확인: 4줄 모두 5.98
SELECT stat_key, mean_hours, source_note FROM STUDY_REFERENCE_STATS
WHERE stat_key IN ('1:WRITTEN:1:ALL', '1:WRITTEN:2:ALL', '1:WRITTEN:3:ALL', '1:WRITTEN:4:ALL') ORDER BY stat_key;
