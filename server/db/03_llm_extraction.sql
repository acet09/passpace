-- [용성 · 12-06] 후기 LLM 보정 처리 기록 (관리자 재판정 mode=LLM_REFINE)
--  - 후기마다 LLM 으로 본 결과·모델·토큰 수를 남긴다 → 같은 후기를 다시 고르지 않고, 실제 비용을 셀 수 있다
--  - 기존 테이블은 바꾸지 않는다. 과목 난이도는 REVIEW_SUBJECT_MENTIONS 의 기존 mention_type(DIFFICULT/EASY)에 저장한다
--  - 이 테이블이 없으면 LLM_REFINE 은 시작하지 않고, 다른 기능은 그대로 동작한다
--  - 여러 번 실행해도 안전하다 (IF NOT EXISTS)

CREATE TABLE IF NOT EXISTS `REVIEW_LLM_EXTRACTIONS` (
  `review_id` bigint(20) NOT NULL COMMENT '후기 (PASS_REVIEWS)',
  `result` varchar(20) NOT NULL COMMENT 'APPLIED 반영 / NOT_REVIEW 개인 후기 아님(제외) / FALLBACK 규칙 값 유지 / NO_BODY 본문 없음',
  `model` varchar(60) DEFAULT NULL COMMENT '최종으로 쓴 모델',
  `rechecked_yn` char(1) NOT NULL DEFAULT 'N' COMMENT 'Y = 상위 모델로 다시 봄',
  `personal_review_yn` char(1) DEFAULT NULL COMMENT 'LLM 이 본 개인 응시 후기 여부',
  `input_tokens` int(11) NOT NULL DEFAULT 0 COMMENT '입력 토큰 (재처리 포함 합)',
  `output_tokens` int(11) NOT NULL DEFAULT 0 COMMENT '출력 토큰 (재처리 포함 합)',
  `issue_count` int(11) NOT NULL DEFAULT 0 COMMENT 'Java 검증에서 버린 값 수',
  `note` varchar(500) DEFAULT NULL COMMENT '버린 값 이유 또는 실패 이유 (원문 아님)',
  `processed_at` datetime NOT NULL DEFAULT current_timestamp() COMMENT '처리 시각',
  PRIMARY KEY (`review_id`),
  KEY `IX_RLE_RESULT` (`result`),
  CONSTRAINT `fk_rle_review` FOREIGN KEY (`review_id`) REFERENCES `PASS_REVIEWS` (`review_id`) ON DELETE CASCADE,
  CONSTRAINT `ck_rle_result` CHECK (`result` in ('APPLIED','NOT_REVIEW','FALLBACK','NO_BODY')),
  CONSTRAINT `ck_rle_rechecked` CHECK (`rechecked_yn` in ('Y','N')),
  CONSTRAINT `ck_rle_personal` CHECK (`personal_review_yn` is null or `personal_review_yn` in ('Y','N'))
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_general_ci COMMENT='후기 LLM 보정 처리 기록';

-- 비용 확인용 (실행 후 참고)
-- SELECT result, model, COUNT(*) n, SUM(input_tokens) input_tokens, SUM(output_tokens) output_tokens,
--        SUM(rechecked_yn = 'Y') rechecked
-- FROM REVIEW_LLM_EXTRACTIONS GROUP BY result, model;

-- [12-06 3차] 기존 표에 칸이 없는 추가 정보(학습 방식·과목별 공부법, JSON). 여러 번 실행해도 안전
ALTER TABLE `REVIEW_LLM_EXTRACTIONS`
  ADD COLUMN IF NOT EXISTS `extra_json` longtext DEFAULT NULL COMMENT '학습 방식·과목별 공부법 (JSON, LLM 요약·본문 대조 통과분)' AFTER `note`;
