-- =====================================================================
-- [12-03 동건] 쓰지 않는 테이블 3개와 칸 16개를 없앤다 (이미 만들어 둔 DB 에 한 번만 실행).
--   db/01_schema.sql 은 이미 같은 모양으로 고쳐져 있어, 새로 만드는 DB 에는 이 파일이 필요 없다.
--
-- ※ 실행 순서 (꼭 지킬 것)
--   1) 이 변경이 들어간 서버 코드가 먼저 배포되어 있어야 한다.
--      예전 코드는 회원탈퇴 때 PLAN_GOALS 를 지우려고 해서, 테이블이 없으면 탈퇴가 실패한다.
--   2) 실행 전에 DB 를 백업한다 (지운 테이블·칸은 되돌릴 수 없다).
--   3) 팀 공용 DB(도커)에는 DB 담당자가 한 번만 실행한다.
--
-- 12-03 팀 DB 조회 결과: 아래 테이블 3개는 0건, 아래 칸들은 scope_version(과목 34건의 적용 기간 메모)만 값이 있고
--   나머지는 모두 비어 있었다. 서버 코드는 이 테이블·칸을 읽지도 쓰지도 않는다.
-- =====================================================================
USE passpace_merged;

-- 1. 테이블 3개 (값을 넣는 코드가 없어 항상 비어 있었다)
DROP TABLE IF EXISTS PLAN_GOALS;       -- 계획 ↔ 목표 연결. 계획의 목표는 STUDY_PLAN_DETAILS.goal_id 로 안다
DROP TABLE IF EXISTS SUBJECT_LINKS;    -- 과목 ↔ 과목 연결. 쓰는 기능 없음
DROP TABLE IF EXISTS CERT_RELATIONS;   -- 자격증 ↔ 자격증 연결. 연관 자격증은 CERTIFICATION_INFO.related_certs 글로 보여 준다

-- 2. AI_PLAN_PROPOSALS: 목표·메시지 연결 칸 (넣는 코드 없음). 외래키를 먼저 지운다
ALTER TABLE AI_PLAN_PROPOSALS DROP FOREIGN KEY IF EXISTS fk_proposals_goal;
ALTER TABLE AI_PLAN_PROPOSALS DROP FOREIGN KEY IF EXISTS fk_proposals_message;
ALTER TABLE AI_PLAN_PROPOSALS
  DROP COLUMN IF EXISTS goal_id,
  DROP COLUMN IF EXISTS message_id;

-- 3. CERTIFICATION_SUBJECTS: 기준 시간·출처 메모 칸
--    (참고 공부시간은 STUDY_REFERENCE_STATS, 자격증 안내는 CERTIFICATION_INFO 가 맡는다)
ALTER TABLE CERTIFICATION_SUBJECTS
  DROP COLUMN IF EXISTS base_hours,
  DROP COLUMN IF EXISTS no_base_hours,
  DROP COLUMN IF EXISTS scope_version,
  DROP COLUMN IF EXISTS official_reference_url,
  DROP COLUMN IF EXISTS verified_at;

-- 4. GOAL_SUBJECTS: 우선순위·목표 시간·진도율 칸 (과목 이해도 familiarity_level 만 쓴다)
ALTER TABLE GOAL_SUBJECTS
  DROP COLUMN IF EXISTS priority,
  DROP COLUMN IF EXISTS target_hours,
  DROP COLUMN IF EXISTS progress_rate;

-- 5. STUDY_SESSIONS: 시작·종료 시각 칸 (공부 시간은 study_date + actual_minutes 로만 기록한다)
ALTER TABLE STUDY_SESSIONS
  DROP COLUMN IF EXISTS start_time,
  DROP COLUMN IF EXISTS end_time;

-- 6. EXAM_SCHEDULE_CHANGE_LOGS: 일정 전체를 담는 JSON 칸 (바뀐 날짜는 old_/new_exam_*_date, 바뀐 칸 이름은 changed_fields 에 남는다)
ALTER TABLE EXAM_SCHEDULE_CHANGE_LOGS
  DROP COLUMN IF EXISTS old_schedule,
  DROP COLUMN IF EXISTS new_schedule;
