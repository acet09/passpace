-- [용성 · 12-07] IT 자격증이 아니라 대상에서 뺀 산업안전기사(SAFETY)·전산회계 1급(ACC1)·2급(ACC2) 자료 지우기
--  - 도커 DB 는 12-07 에 지웠다. 예전 db/02_data.sql 로 만든 로컬 DB 에 남은 자료를 지울 때 쓴다
--  - 자격증 번호가 아니라 source_exam_code 로 찾는다. 여러 번 실행해도 안전하다 (지울 것이 없으면 0건)
--  - 이 자격증으로 만든 목표(USER_GOALS)가 있으면 마지막 CERTIFICATIONS 삭제가 FK 오류로 멈춘다 → 앱에서 그 목표를 먼저 지운 뒤 다시 실행

CREATE TEMPORARY TABLE IF NOT EXISTS nonit_certs AS
  SELECT certification_id FROM CERTIFICATIONS WHERE source_exam_code IN ('SAFETY', 'ACC1', 'ACC2');
CREATE TEMPORARY TABLE IF NOT EXISTS nonit_subjects AS
  SELECT certification_subject_id FROM CERTIFICATION_SUBJECTS
   WHERE certification_id IN (SELECT certification_id FROM nonit_certs);

START TRANSACTION;
DELETE m FROM REVIEW_SUBJECT_MENTIONS m JOIN PASS_REVIEWS p ON p.review_id = m.review_id
 WHERE p.certification_id IN (SELECT certification_id FROM nonit_certs);
DELETE FROM REVIEW_SUBJECT_MENTIONS WHERE certification_subject_id IN (SELECT certification_subject_id FROM nonit_subjects);
DELETE l FROM REVIEW_LLM_EXTRACTIONS l JOIN PASS_REVIEWS p ON p.review_id = l.review_id
 WHERE p.certification_id IN (SELECT certification_id FROM nonit_certs);
DELETE FROM PASS_REVIEWS WHERE certification_id IN (SELECT certification_id FROM nonit_certs);
DELETE FROM STUDY_REFERENCE_STATS WHERE certification_id IN (SELECT certification_id FROM nonit_certs);
DELETE FROM STUDY_REFERENCE_STATS WHERE certification_subject_id IN (SELECT certification_subject_id FROM nonit_subjects);
DELETE l FROM EXAM_SCHEDULE_CHANGE_LOGS l JOIN EXAM_ROUNDS r ON r.exam_round_id = l.exam_round_id
 WHERE r.certification_id IN (SELECT certification_id FROM nonit_certs);
DELETE FROM EXAM_ROUNDS WHERE certification_id IN (SELECT certification_id FROM nonit_certs);
DELETE FROM CERTIFICATION_SUBJECTS WHERE certification_id IN (SELECT certification_id FROM nonit_certs);
DELETE FROM CERTIFICATION_EXAM_INFO WHERE certification_id IN (SELECT certification_id FROM nonit_certs);
DELETE FROM CERTIFICATION_INFO WHERE certification_id IN (SELECT certification_id FROM nonit_certs);
DELETE FROM CERTIFICATIONS WHERE certification_id IN (SELECT certification_id FROM nonit_certs);
COMMIT;

DROP TEMPORARY TABLE IF EXISTS nonit_subjects;
DROP TEMPORARY TABLE IF EXISTS nonit_certs;
