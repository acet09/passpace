-- =====================================================================
-- 01_schema.sql : PASS PACE 데이터베이스와 표 21개를 만든다
--   팀 공용 DB(2026-12-05)의 실제 구조를 그대로 뽑은 파일이다.
--   [12-06] REVIEW_LLM_EXTRACTIONS(후기 LLM 정제 기록) 추가 = db/03_llm_extraction.sql 과 같은 구조.
--   보통은 실행할 필요가 없다: 서버를 켜면 DB 가 비어 있을 때 이 파일과 02_data.sql 을 자동으로 넣는다.
--   자동으로 안 될 때만 직접 실행한다: 01_schema.sql → 02_data.sql 순서.
--   주의: 다시 실행하면 표를 모두 지우고 새로 만든다 (데이터도 지워진다).
-- =====================================================================
CREATE DATABASE IF NOT EXISTS passpace_merged CHARACTER SET utf8mb4 COLLATE utf8mb4_general_ci;
USE passpace_merged;


/*!40101 SET @OLD_CHARACTER_SET_CLIENT=@@CHARACTER_SET_CLIENT */;
/*!40101 SET @OLD_CHARACTER_SET_RESULTS=@@CHARACTER_SET_RESULTS */;
/*!40101 SET @OLD_COLLATION_CONNECTION=@@COLLATION_CONNECTION */;
/*!40101 SET NAMES utf8mb4 */;
/*!40103 SET @OLD_TIME_ZONE=@@TIME_ZONE */;
/*!40103 SET TIME_ZONE='+00:00' */;
/*!40014 SET @OLD_UNIQUE_CHECKS=@@UNIQUE_CHECKS, UNIQUE_CHECKS=0 */;
/*!40014 SET @OLD_FOREIGN_KEY_CHECKS=@@FOREIGN_KEY_CHECKS, FOREIGN_KEY_CHECKS=0 */;
/*!40101 SET @OLD_SQL_MODE=@@SQL_MODE, SQL_MODE='NO_AUTO_VALUE_ON_ZERO' */;
/*!40111 SET @OLD_SQL_NOTES=@@SQL_NOTES, SQL_NOTES=0 */;
DROP TABLE IF EXISTS `AI_PLAN_PROPOSALS`;
/*!40101 SET @saved_cs_client     = @@character_set_client */;
/*!40101 SET character_set_client = utf8mb4 */;
CREATE TABLE `AI_PLAN_PROPOSALS` (
  `proposal_id` bigint(20) NOT NULL AUTO_INCREMENT,
  `user_id` bigint(20) NOT NULL,
  `current_plan_id` bigint(20) DEFAULT NULL,
  `proposed_plan_id` bigint(20) DEFAULT NULL,
  `delay_reason_type` varchar(50) DEFAULT NULL,
  `delay_note` varchar(500) DEFAULT NULL,
  `model_name` varchar(100) DEFAULT NULL,
  `proposal_result` text DEFAULT NULL,
  `acceptance_status` varchar(30) DEFAULT NULL,
  `created_at` datetime NOT NULL DEFAULT current_timestamp(),
  `accepted_at` datetime DEFAULT NULL,
  PRIMARY KEY (`proposal_id`),
  KEY `fk_proposals_user` (`user_id`),
  KEY `fk_proposals_current` (`current_plan_id`),
  KEY `fk_proposals_proposed` (`proposed_plan_id`),
  CONSTRAINT `fk_proposals_current` FOREIGN KEY (`current_plan_id`) REFERENCES `STUDY_PLANS` (`plan_id`),
  CONSTRAINT `fk_proposals_proposed` FOREIGN KEY (`proposed_plan_id`) REFERENCES `STUDY_PLANS` (`plan_id`),
  CONSTRAINT `fk_proposals_user` FOREIGN KEY (`user_id`) REFERENCES `USERS` (`user_id`)
) ENGINE=InnoDB AUTO_INCREMENT=3 DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_general_ci;
/*!40101 SET character_set_client = @saved_cs_client */;
DROP TABLE IF EXISTS `CERTIFICATIONS`;
/*!40101 SET @saved_cs_client     = @@character_set_client */;
/*!40101 SET character_set_client = utf8mb4 */;
CREATE TABLE `CERTIFICATIONS` (
  `certification_id` bigint(20) NOT NULL AUTO_INCREMENT,
  `cert_name` varchar(150) NOT NULL,
  `cert_type` varchar(50) DEFAULT NULL,
  `issuing_org` varchar(100) DEFAULT NULL,
  `source_exam_code` varchar(80) DEFAULT NULL,
  `active_yn` char(1) NOT NULL DEFAULT 'Y',
  `pass_criteria` varchar(200) DEFAULT NULL COMMENT '합격 기준 (확장)',
  PRIMARY KEY (`certification_id`)
) ENGINE=InnoDB AUTO_INCREMENT=21 DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_general_ci;
/*!40101 SET character_set_client = @saved_cs_client */;
DROP TABLE IF EXISTS `CERTIFICATION_EXAM_INFO`;
/*!40101 SET @saved_cs_client     = @@character_set_client */;
/*!40101 SET character_set_client = utf8mb4 */;
CREATE TABLE `CERTIFICATION_EXAM_INFO` (
  `certification_exam_info_id` bigint(20) NOT NULL AUTO_INCREMENT,
  `certification_id` bigint(20) NOT NULL,
  `exam_type` varchar(30) NOT NULL COMMENT 'WRITTEN / PRACTICAL',
  `exam_fee` int(11) DEFAULT NULL COMMENT '응시료 (원)',
  `question_count` int(11) DEFAULT NULL,
  `duration_minutes` int(11) DEFAULT NULL,
  `exam_method` varchar(200) DEFAULT NULL COMMENT '예: CBT · 객관식 4지 택일',
  `pass_criteria` varchar(200) DEFAULT NULL COMMENT '과목별 과락 포함',
  `scope_year` smallint(6) DEFAULT NULL COMMENT '출제기준 적용 연도',
  PRIMARY KEY (`certification_exam_info_id`),
  UNIQUE KEY `UK_CERT_EXAM_INFO` (`certification_id`,`exam_type`),
  CONSTRAINT `fk_cert_exam_info_cert` FOREIGN KEY (`certification_id`) REFERENCES `CERTIFICATIONS` (`certification_id`)
) ENGINE=InnoDB AUTO_INCREMENT=43 DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_general_ci;
/*!40101 SET character_set_client = @saved_cs_client */;
DROP TABLE IF EXISTS `CERTIFICATION_INFO`;
/*!40101 SET @saved_cs_client     = @@character_set_client */;
/*!40101 SET character_set_client = utf8mb4 */;
CREATE TABLE `CERTIFICATION_INFO` (
  `certification_id` bigint(20) NOT NULL,
  `grade` varchar(30) DEFAULT NULL COMMENT '등급 (기사, 1급, 2급 ...)',
  `category` varchar(20) DEFAULT NULL COMMENT '분야: IT / 데이터 / 사무·회계 / 안전',
  `summary` varchar(300) DEFAULT NULL COMMENT '한 줄 소개',
  `eligibility` varchar(500) DEFAULT NULL COMMENT '응시자격 (줄바꿈으로 항목 구분, 없으면 제한 없음)',
  `eligibility_check_url` varchar(500) DEFAULT NULL COMMENT '응시자격 자가진단 링크',
  `always_open_yn` char(1) NOT NULL DEFAULT 'N' COMMENT '상시 시험 여부 (회차 없음)',
  `written_exemption` varchar(200) DEFAULT NULL COMMENT '필기 면제 규정',
  `required_items` varchar(300) DEFAULT NULL COMMENT '준비물',
  `validity` varchar(100) DEFAULT NULL COMMENT '자격 유효기간',
  `refund_note` varchar(300) DEFAULT NULL COMMENT '접수 취소·환불 요약',
  `refund_url` varchar(500) DEFAULT NULL,
  `result_notice` varchar(200) DEFAULT NULL COMMENT '합격 발표 방법',
  `related_certs` varchar(200) DEFAULT NULL COMMENT '관련 자격 (표시용 문장)',
  `official_url` varchar(500) DEFAULT NULL COMMENT '공식 안내',
  `apply_url` varchar(500) DEFAULT NULL COMMENT '원서 접수',
  `info_verified_at` date DEFAULT NULL COMMENT '공식 사이트에서 값을 확인한 날',
  PRIMARY KEY (`certification_id`),
  CONSTRAINT `fk_cert_info_cert` FOREIGN KEY (`certification_id`) REFERENCES `CERTIFICATIONS` (`certification_id`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_general_ci;
/*!40101 SET character_set_client = @saved_cs_client */;
DROP TABLE IF EXISTS `CERTIFICATION_SUBJECTS`;
/*!40101 SET @saved_cs_client     = @@character_set_client */;
/*!40101 SET character_set_client = utf8mb4 */;
CREATE TABLE `CERTIFICATION_SUBJECTS` (
  `certification_subject_id` bigint(20) NOT NULL AUTO_INCREMENT,
  `certification_id` bigint(20) NOT NULL,
  `subject_name` varchar(150) NOT NULL,
  `exam_type` varchar(30) DEFAULT NULL,
  `display_order` int(11) DEFAULT NULL,
  `source_id` bigint(20) DEFAULT NULL,
  PRIMARY KEY (`certification_subject_id`),
  KEY `fk_cert_subjects_cert` (`certification_id`),
  KEY `fk_cert_subjects_source` (`source_id`),
  CONSTRAINT `fk_cert_subjects_cert` FOREIGN KEY (`certification_id`) REFERENCES `CERTIFICATIONS` (`certification_id`),
  CONSTRAINT `fk_cert_subjects_source` FOREIGN KEY (`source_id`) REFERENCES `DATA_SOURCES` (`source_id`)
) ENGINE=InnoDB AUTO_INCREMENT=85 DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_general_ci;
/*!40101 SET character_set_client = @saved_cs_client */;
DROP TABLE IF EXISTS `CHAT_CONVERSATIONS`;
/*!40101 SET @saved_cs_client     = @@character_set_client */;
/*!40101 SET character_set_client = utf8mb4 */;
CREATE TABLE `CHAT_CONVERSATIONS` (
  `con_id` bigint(20) NOT NULL AUTO_INCREMENT,
  `user_id` bigint(20) NOT NULL,
  `title` varchar(200) DEFAULT NULL,
  `status` varchar(30) DEFAULT NULL,
  `created_at` datetime NOT NULL DEFAULT current_timestamp(),
  `updated_at` datetime DEFAULT NULL ON UPDATE current_timestamp(),
  PRIMARY KEY (`con_id`),
  KEY `fk_chat_conv_user` (`user_id`),
  CONSTRAINT `fk_chat_conv_user` FOREIGN KEY (`user_id`) REFERENCES `USERS` (`user_id`)
) ENGINE=InnoDB AUTO_INCREMENT=63 DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_general_ci;
/*!40101 SET character_set_client = @saved_cs_client */;
DROP TABLE IF EXISTS `CHAT_MESSAGES`;
/*!40101 SET @saved_cs_client     = @@character_set_client */;
/*!40101 SET character_set_client = utf8mb4 */;
CREATE TABLE `CHAT_MESSAGES` (
  `message_id` bigint(20) NOT NULL AUTO_INCREMENT,
  `con_id` bigint(20) NOT NULL,
  `role` varchar(20) NOT NULL,
  `content` mediumtext DEFAULT NULL,
  `created_at` datetime NOT NULL DEFAULT current_timestamp(),
  PRIMARY KEY (`message_id`),
  KEY `fk_chat_msg_conv` (`con_id`),
  CONSTRAINT `fk_chat_msg_conv` FOREIGN KEY (`con_id`) REFERENCES `CHAT_CONVERSATIONS` (`con_id`)
) ENGINE=InnoDB AUTO_INCREMENT=363 DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_general_ci;
/*!40101 SET character_set_client = @saved_cs_client */;
DROP TABLE IF EXISTS `DATA_SOURCES`;
/*!40101 SET @saved_cs_client     = @@character_set_client */;
/*!40101 SET character_set_client = utf8mb4 */;
CREATE TABLE `DATA_SOURCES` (
  `source_id` bigint(20) NOT NULL AUTO_INCREMENT,
  `source_name` varchar(100) NOT NULL,
  `source_type` varchar(30) DEFAULT NULL,
  `provider_name` varchar(100) DEFAULT NULL,
  `base_url` varchar(500) DEFAULT NULL,
  `active_yn` char(1) NOT NULL DEFAULT 'Y',
  `created_at` datetime NOT NULL DEFAULT current_timestamp(),
  `permission_checked_at` datetime DEFAULT NULL COMMENT '수집 허용 여부 확인 일시 (확장)',
  PRIMARY KEY (`source_id`)
) ENGINE=InnoDB AUTO_INCREMENT=10 DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_general_ci;
/*!40101 SET character_set_client = @saved_cs_client */;
DROP TABLE IF EXISTS `DATA_SYNC_JOBS`;
/*!40101 SET @saved_cs_client     = @@character_set_client */;
/*!40101 SET character_set_client = utf8mb4 */;
CREATE TABLE `DATA_SYNC_JOBS` (
  `sync_log_id` bigint(20) NOT NULL AUTO_INCREMENT,
  `source_id` bigint(20) NOT NULL,
  `sync_target` varchar(100) DEFAULT NULL,
  `started_at` datetime DEFAULT NULL,
  `ended_at` datetime DEFAULT NULL,
  `success_count` int(11) DEFAULT NULL,
  `failed_count` int(11) DEFAULT NULL,
  `skipped_count` int(11) DEFAULT NULL,
  `status` varchar(30) DEFAULT NULL,
  `fail_type` varchar(100) DEFAULT NULL,
  `error_message` text DEFAULT NULL,
  PRIMARY KEY (`sync_log_id`),
  KEY `fk_sync_jobs_source` (`source_id`),
  CONSTRAINT `fk_sync_jobs_source` FOREIGN KEY (`source_id`) REFERENCES `DATA_SOURCES` (`source_id`)
) ENGINE=InnoDB AUTO_INCREMENT=134 DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_general_ci;
/*!40101 SET character_set_client = @saved_cs_client */;
DROP TABLE IF EXISTS `EXAM_ROUNDS`;
/*!40101 SET @saved_cs_client     = @@character_set_client */;
/*!40101 SET character_set_client = utf8mb4 */;
CREATE TABLE `EXAM_ROUNDS` (
  `exam_round_id` bigint(20) NOT NULL AUTO_INCREMENT,
  `certification_id` bigint(20) NOT NULL,
  `source_id` bigint(20) DEFAULT NULL,
  `source_exam_code` varchar(80) DEFAULT NULL,
  `exam_year` int(11) DEFAULT NULL,
  `round_no` int(11) DEFAULT NULL,
  `exam_type` varchar(30) DEFAULT NULL,
  `reg_start_at` datetime DEFAULT NULL,
  `reg_end_at` datetime DEFAULT NULL,
  `add_reg_start_at` datetime DEFAULT NULL,
  `add_reg_end_at` datetime DEFAULT NULL,
  `exam_date` date DEFAULT NULL,
  `exam_start_date` date DEFAULT NULL,
  `exam_end_date` date DEFAULT NULL,
  `result_date` date DEFAULT NULL,
  `last_synced_at` datetime DEFAULT NULL,
  `applicant_count` int(11) DEFAULT NULL COMMENT '응시자 수 (확장)',
  `pass_count` int(11) DEFAULT NULL COMMENT '합격자 수 (확장)',
  `pass_rate` decimal(5,2) DEFAULT NULL COMMENT '합격률 % (확장)',
  PRIMARY KEY (`exam_round_id`),
  UNIQUE KEY `UK_EXAM_ROUNDS_ROUND` (`certification_id`,`exam_year`,`round_no`,`exam_type`),
  KEY `fk_exam_rounds_source` (`source_id`),
  CONSTRAINT `fk_exam_rounds_cert` FOREIGN KEY (`certification_id`) REFERENCES `CERTIFICATIONS` (`certification_id`),
  CONSTRAINT `fk_exam_rounds_source` FOREIGN KEY (`source_id`) REFERENCES `DATA_SOURCES` (`source_id`)
) ENGINE=InnoDB AUTO_INCREMENT=366 DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_general_ci;
/*!40101 SET character_set_client = @saved_cs_client */;
DROP TABLE IF EXISTS `EXAM_SCHEDULE_CHANGE_LOGS`;
/*!40101 SET @saved_cs_client     = @@character_set_client */;
/*!40101 SET character_set_client = utf8mb4 */;
CREATE TABLE `EXAM_SCHEDULE_CHANGE_LOGS` (
  `change_id` bigint(20) NOT NULL AUTO_INCREMENT,
  `exam_round_id` bigint(20) NOT NULL,
  `sync_log_id` bigint(20) DEFAULT NULL,
  `old_exam_start_date` date DEFAULT NULL,
  `old_exam_end_date` date DEFAULT NULL,
  `new_exam_start_date` date DEFAULT NULL,
  `new_exam_end_date` date DEFAULT NULL,
  `changed_fields` longtext CHARACTER SET utf8mb4 COLLATE utf8mb4_bin DEFAULT NULL CHECK (json_valid(`changed_fields`)),
  `change_reason` varchar(500) DEFAULT NULL,
  `detected_at` datetime NOT NULL DEFAULT current_timestamp(),
  PRIMARY KEY (`change_id`),
  KEY `fk_change_logs_round` (`exam_round_id`),
  KEY `fk_change_logs_sync` (`sync_log_id`),
  CONSTRAINT `fk_change_logs_round` FOREIGN KEY (`exam_round_id`) REFERENCES `EXAM_ROUNDS` (`exam_round_id`),
  CONSTRAINT `fk_change_logs_sync` FOREIGN KEY (`sync_log_id`) REFERENCES `DATA_SYNC_JOBS` (`sync_log_id`)
) ENGINE=InnoDB AUTO_INCREMENT=225 DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_general_ci;
/*!40101 SET character_set_client = @saved_cs_client */;
DROP TABLE IF EXISTS `GOAL_SUBJECTS`;
/*!40101 SET @saved_cs_client     = @@character_set_client */;
/*!40101 SET character_set_client = utf8mb4 */;
CREATE TABLE `GOAL_SUBJECTS` (
  `goal_subject_id` bigint(20) NOT NULL AUTO_INCREMENT,
  `goal_id` bigint(20) NOT NULL,
  `certification_subject_id` bigint(20) NOT NULL,
  `familiarity_level` int(11) DEFAULT NULL,
  PRIMARY KEY (`goal_subject_id`),
  KEY `fk_goal_subjects_goal` (`goal_id`),
  KEY `fk_goal_subjects_subject` (`certification_subject_id`),
  CONSTRAINT `fk_goal_subjects_goal` FOREIGN KEY (`goal_id`) REFERENCES `USER_GOALS` (`goal_id`),
  CONSTRAINT `fk_goal_subjects_subject` FOREIGN KEY (`certification_subject_id`) REFERENCES `CERTIFICATION_SUBJECTS` (`certification_subject_id`)
) ENGINE=InnoDB AUTO_INCREMENT=13 DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_general_ci;
/*!40101 SET character_set_client = @saved_cs_client */;
DROP TABLE IF EXISTS `PASS_REVIEWS`;
/*!40101 SET @saved_cs_client     = @@character_set_client */;
/*!40101 SET character_set_client = utf8mb4 */;
CREATE TABLE `PASS_REVIEWS` (
  `review_id` bigint(20) NOT NULL AUTO_INCREMENT,
  `source_id` bigint(20) DEFAULT NULL,
  `certification_id` bigint(20) NOT NULL,
  `exam_type` varchar(30) DEFAULT NULL,
  `major_type` varchar(30) DEFAULT NULL,
  `source_url` varchar(500) DEFAULT NULL,
  `posted_at` date DEFAULT NULL,
  `proof_yn` char(1) DEFAULT NULL,
  `prep_days` int(11) DEFAULT NULL,
  `total_hours` decimal(8,2) DEFAULT NULL,
  `daily_hours` varchar(10) DEFAULT NULL,
  `study_subjects` varchar(500) DEFAULT NULL,
  `evidence_text` text DEFAULT NULL,
  `review_status` varchar(30) DEFAULT NULL,
  `exclude_reason` varchar(500) DEFAULT NULL,
  `pass_yn` char(1) DEFAULT NULL COMMENT '합격 여부 Y/N (확장)',
  `daily_minutes` int(11) DEFAULT NULL COMMENT '하루 공부시간(분) (확장)',
  `exam_year` int(11) DEFAULT NULL COMMENT '응시 연도 (확장)',
  `round_no` int(11) DEFAULT NULL COMMENT '응시 회차 (확장)',
  `study_method` varchar(30) DEFAULT NULL COMMENT '학습 방식 THEORY/PAST_EXAM/BALANCED (확장)',
  `collected_at` datetime DEFAULT current_timestamp() COMMENT '수집 일시 (확장)',
  `author_hash` char(64) DEFAULT NULL COMMENT '작성자 해시 SHA-256 (아이디 원본 저장 안 함, 같은 작성자 1표본) (확장)',
  PRIMARY KEY (`review_id`),
  UNIQUE KEY `UK_PASS_REVIEWS_URL` (`source_url`),
  KEY `fk_pass_reviews_source` (`source_id`),
  KEY `fk_pass_reviews_cert` (`certification_id`),
  KEY `IX_PASS_REVIEWS_AUTHOR` (`author_hash`),
  CONSTRAINT `fk_pass_reviews_cert` FOREIGN KEY (`certification_id`) REFERENCES `CERTIFICATIONS` (`certification_id`),
  CONSTRAINT `fk_pass_reviews_source` FOREIGN KEY (`source_id`) REFERENCES `DATA_SOURCES` (`source_id`)
) ENGINE=InnoDB AUTO_INCREMENT=120985 DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_general_ci;
/*!40101 SET character_set_client = @saved_cs_client */;
DROP TABLE IF EXISTS `REVIEW_LLM_EXTRACTIONS`;
/*!40101 SET @saved_cs_client     = @@character_set_client */;
/*!40101 SET character_set_client = utf8mb4 */;
CREATE TABLE `REVIEW_LLM_EXTRACTIONS` (
  `review_id` bigint(20) NOT NULL COMMENT '후기 (PASS_REVIEWS)',
  `result` varchar(20) NOT NULL COMMENT 'APPLIED 반영 / NOT_REVIEW 개인 후기 아님(제외) / FALLBACK 규칙 값 유지 / NO_BODY 본문 없음',
  `model` varchar(60) DEFAULT NULL COMMENT '최종으로 쓴 모델',
  `rechecked_yn` char(1) NOT NULL DEFAULT 'N' COMMENT 'Y = 상위 모델로 다시 봄',
  `personal_review_yn` char(1) DEFAULT NULL COMMENT 'LLM 이 본 개인 응시 후기 여부',
  `input_tokens` int(11) NOT NULL DEFAULT 0 COMMENT '입력 토큰 (재처리 포함 합)',
  `output_tokens` int(11) NOT NULL DEFAULT 0 COMMENT '출력 토큰 (재처리 포함 합)',
  `issue_count` int(11) NOT NULL DEFAULT 0 COMMENT 'Java 검증에서 버린 값 수',
  `note` varchar(500) DEFAULT NULL COMMENT '버린 값 이유 또는 실패 이유 (원문 아님)',
  `extra_json` longtext DEFAULT NULL COMMENT '학습 방식·과목별 공부법 (JSON, LLM 요약·본문 대조 통과분)',
  `processed_at` datetime NOT NULL DEFAULT current_timestamp() COMMENT '처리 시각',
  PRIMARY KEY (`review_id`),
  KEY `IX_RLE_RESULT` (`result`),
  CONSTRAINT `fk_rle_review` FOREIGN KEY (`review_id`) REFERENCES `PASS_REVIEWS` (`review_id`) ON DELETE CASCADE,
  CONSTRAINT `ck_rle_result` CHECK (`result` in ('APPLIED','NOT_REVIEW','FALLBACK','NO_BODY')),
  CONSTRAINT `ck_rle_rechecked` CHECK (`rechecked_yn` in ('Y','N')),
  CONSTRAINT `ck_rle_personal` CHECK (`personal_review_yn` is null or `personal_review_yn` in ('Y','N'))
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_general_ci COMMENT='후기 LLM 보정 처리 기록';
/*!40101 SET character_set_client = @saved_cs_client */;

DROP TABLE IF EXISTS `REVIEW_SUBJECT_MENTIONS`;
/*!40101 SET @saved_cs_client     = @@character_set_client */;
/*!40101 SET character_set_client = utf8mb4 */;
CREATE TABLE `REVIEW_SUBJECT_MENTIONS` (
  `mention_id` bigint(20) NOT NULL AUTO_INCREMENT COMMENT '줄 번호',
  `review_id` bigint(20) NOT NULL COMMENT '후기 (PASS_REVIEWS)',
  `certification_subject_id` bigint(20) DEFAULT NULL COMMENT '과목 번호. 2027 출제기준에 없는 옛 과목(소프트웨어 설계)은 NULL',
  `subject_name` varchar(100) NOT NULL COMMENT '과목명 (CERTIFICATION_SUBJECTS.subject_name 표기, 옛 과목은 이름 그대로)',
  `mention_type` varchar(20) NOT NULL COMMENT 'HOURS 시간 / RATIO 비율 / SKIPPED 건너뜀 / DIFFICULT 어려움 / EASY 쉬움',
  `study_hours` decimal(6,2) DEFAULT NULL COMMENT '과목 공부시간(시간). HOURS·SKIPPED(0) 일 때만',
  `hours_ratio` decimal(5,2) DEFAULT NULL COMMENT '전체 공부시간 중 비율(%). RATIO 일 때만',
  `estimated_yn` char(1) NOT NULL DEFAULT 'N' COMMENT 'Y = 일수 × 하루 공부시간처럼 환산한 값',
  `evidence_text` varchar(500) DEFAULT NULL COMMENT '근거 요약문 (원문 아님)',
  `created_at` datetime NOT NULL DEFAULT current_timestamp() COMMENT '저장 시각',
  PRIMARY KEY (`mention_id`),
  UNIQUE KEY `UK_REVIEW_SUBJECT_MENTION` (`review_id`,`subject_name`,`mention_type`),
  KEY `IX_RSM_SUBJECT` (`certification_subject_id`,`mention_type`),
  CONSTRAINT `fk_rsm_review` FOREIGN KEY (`review_id`) REFERENCES `PASS_REVIEWS` (`review_id`) ON DELETE CASCADE,
  CONSTRAINT `fk_rsm_subject` FOREIGN KEY (`certification_subject_id`) REFERENCES `CERTIFICATION_SUBJECTS` (`certification_subject_id`),
  CONSTRAINT `ck_rsm_type` CHECK (`mention_type` in ('HOURS','RATIO','SKIPPED','DIFFICULT','EASY')),
  CONSTRAINT `ck_rsm_hours` CHECK (`study_hours` is null or `study_hours` between 0 and 999),
  CONSTRAINT `ck_rsm_ratio` CHECK (`hours_ratio` is null or `hours_ratio` between 0 and 100),
  CONSTRAINT `ck_rsm_est` CHECK (`estimated_yn` in ('Y','N'))
) ENGINE=InnoDB AUTO_INCREMENT=1275 DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_general_ci COMMENT='후기별 과목 언급 (후기 1편 × 과목 1개 × 언급 종류 1개)';
/*!40101 SET character_set_client = @saved_cs_client */;
DROP TABLE IF EXISTS `STUDY_PLANS`;
/*!40101 SET @saved_cs_client     = @@character_set_client */;
/*!40101 SET character_set_client = utf8mb4 */;
CREATE TABLE `STUDY_PLANS` (
  `plan_id` bigint(20) NOT NULL AUTO_INCREMENT,
  `user_id` bigint(20) NOT NULL,
  `plan_name` varchar(200) DEFAULT NULL,
  `plan_type` varchar(30) DEFAULT NULL,
  `version_no` int(11) DEFAULT NULL,
  `start_date` date DEFAULT NULL,
  `end_date` date DEFAULT NULL,
  `weekday_minutes` longtext CHARACTER SET utf8mb4 COLLATE utf8mb4_bin DEFAULT NULL CHECK (json_valid(`weekday_minutes`)),
  `status` varchar(30) DEFAULT NULL,
  PRIMARY KEY (`plan_id`),
  KEY `fk_study_plans_user` (`user_id`),
  CONSTRAINT `fk_study_plans_user` FOREIGN KEY (`user_id`) REFERENCES `USERS` (`user_id`)
) ENGINE=InnoDB AUTO_INCREMENT=23 DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_general_ci;
/*!40101 SET character_set_client = @saved_cs_client */;
DROP TABLE IF EXISTS `STUDY_PLAN_DETAILS`;
/*!40101 SET @saved_cs_client     = @@character_set_client */;
/*!40101 SET character_set_client = utf8mb4 */;
CREATE TABLE `STUDY_PLAN_DETAILS` (
  `task_id` bigint(20) NOT NULL AUTO_INCREMENT,
  `user_id` bigint(20) NOT NULL,
  `plan_id` bigint(20) NOT NULL,
  `goal_id` bigint(20) DEFAULT NULL,
  `certification_subject_id` bigint(20) DEFAULT NULL,
  `task_title` varchar(200) DEFAULT NULL,
  `study_category` varchar(50) DEFAULT NULL,
  `subject_name` varchar(150) DEFAULT NULL,
  `scheduled_date` date DEFAULT NULL,
  `carried_from_date` date DEFAULT NULL,
  `estimated_minutes` int(11) DEFAULT NULL,
  `created_by` varchar(30) DEFAULT NULL,
  PRIMARY KEY (`task_id`),
  KEY `fk_plan_details_user` (`user_id`),
  KEY `fk_plan_details_plan` (`plan_id`),
  KEY `fk_plan_details_goal` (`goal_id`),
  KEY `fk_plan_details_subject` (`certification_subject_id`),
  CONSTRAINT `fk_plan_details_goal` FOREIGN KEY (`goal_id`) REFERENCES `USER_GOALS` (`goal_id`),
  CONSTRAINT `fk_plan_details_plan` FOREIGN KEY (`plan_id`) REFERENCES `STUDY_PLANS` (`plan_id`),
  CONSTRAINT `fk_plan_details_subject` FOREIGN KEY (`certification_subject_id`) REFERENCES `CERTIFICATION_SUBJECTS` (`certification_subject_id`),
  CONSTRAINT `fk_plan_details_user` FOREIGN KEY (`user_id`) REFERENCES `USERS` (`user_id`)
) ENGINE=InnoDB AUTO_INCREMENT=1301 DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_general_ci;
/*!40101 SET character_set_client = @saved_cs_client */;
DROP TABLE IF EXISTS `STUDY_REFERENCE_STATS`;
/*!40101 SET @saved_cs_client     = @@character_set_client */;
/*!40101 SET character_set_client = utf8mb4 */;
CREATE TABLE `STUDY_REFERENCE_STATS` (
  `stat_id` bigint(20) NOT NULL AUTO_INCREMENT,
  `certification_id` bigint(20) NOT NULL,
  `exam_type` varchar(30) DEFAULT NULL,
  `mean_hours` decimal(8,2) DEFAULT NULL,
  `min_hours` decimal(8,2) DEFAULT NULL,
  `max_hours` decimal(8,2) DEFAULT NULL,
  `sample_count` int(11) DEFAULT NULL,
  `base_date` date DEFAULT NULL,
  `certification_subject_id` bigint(20) DEFAULT NULL COMMENT '과목 (NULL=자격증 전체) (확장)',
  `major_type` varchar(30) DEFAULT NULL COMMENT '전공 구분 (NULL=전체) (확장)',
  `stat_status` varchar(30) NOT NULL DEFAULT 'PROVISIONAL' COMMENT 'PROVISIONAL/VERIFIED (확장)',
  `source_id` bigint(20) DEFAULT NULL COMMENT '근거 출처 (확장)',
  `source_note` varchar(500) DEFAULT NULL COMMENT '산출 근거·한계 (확장)',
  `stat_key` varchar(120) DEFAULT NULL COMMENT '중복 방지 키 (확장)',
  `updated_at` datetime DEFAULT NULL COMMENT '갱신 일시 (확장)',
  PRIMARY KEY (`stat_id`),
  UNIQUE KEY `UK_REF_STATS_KEY` (`stat_key`),
  KEY `fk_ref_stats_cert` (`certification_id`),
  CONSTRAINT `fk_ref_stats_cert` FOREIGN KEY (`certification_id`) REFERENCES `CERTIFICATIONS` (`certification_id`)
) ENGINE=InnoDB AUTO_INCREMENT=1180 DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_general_ci;
/*!40101 SET character_set_client = @saved_cs_client */;
DROP TABLE IF EXISTS `STUDY_SESSIONS`;
/*!40101 SET @saved_cs_client     = @@character_set_client */;
/*!40101 SET character_set_client = utf8mb4 */;
CREATE TABLE `STUDY_SESSIONS` (
  `session_id` bigint(20) NOT NULL AUTO_INCREMENT,
  `user_id` bigint(20) NOT NULL,
  `task_id` bigint(20) DEFAULT NULL,
  `study_date` date DEFAULT NULL,
  `actual_minutes` int(11) DEFAULT NULL,
  `input_method` varchar(30) DEFAULT NULL,
  `digestion_level` int(11) DEFAULT NULL,
  PRIMARY KEY (`session_id`),
  KEY `fk_sessions_user` (`user_id`),
  KEY `fk_sessions_task` (`task_id`),
  CONSTRAINT `fk_sessions_task` FOREIGN KEY (`task_id`) REFERENCES `STUDY_PLAN_DETAILS` (`task_id`),
  CONSTRAINT `fk_sessions_user` FOREIGN KEY (`user_id`) REFERENCES `USERS` (`user_id`)
) ENGINE=InnoDB AUTO_INCREMENT=27 DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_general_ci;
/*!40101 SET character_set_client = @saved_cs_client */;
DROP TABLE IF EXISTS `USERS`;
/*!40101 SET @saved_cs_client     = @@character_set_client */;
/*!40101 SET character_set_client = utf8mb4 */;
CREATE TABLE `USERS` (
  `user_id` bigint(20) NOT NULL AUTO_INCREMENT,
  `login_id` varchar(30) DEFAULT NULL COMMENT '로그인 아이디 (확장)',
  `email` varchar(255) NOT NULL,
  `password_hash` varchar(255) NOT NULL,
  `nickname` varchar(50) DEFAULT NULL,
  `created_at` datetime NOT NULL DEFAULT current_timestamp(),
  `updated_at` datetime DEFAULT NULL ON UPDATE current_timestamp(),
  `major_type` varchar(50) DEFAULT NULL,
  `role` varchar(20) NOT NULL DEFAULT 'USER' COMMENT '권한: ADMIN 또는 USER (회원가입하면 항상 USER)',
  PRIMARY KEY (`user_id`),
  UNIQUE KEY `uk_users_email` (`email`),
  UNIQUE KEY `UK_USERS_LOGIN_ID` (`login_id`)
) ENGINE=InnoDB AUTO_INCREMENT=12 DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_general_ci;
/*!40101 SET character_set_client = @saved_cs_client */;
DROP TABLE IF EXISTS `USER_GOALS`;
/*!40101 SET @saved_cs_client     = @@character_set_client */;
/*!40101 SET character_set_client = utf8mb4 */;
CREATE TABLE `USER_GOALS` (
  `goal_id` bigint(20) NOT NULL AUTO_INCREMENT,
  `user_id` bigint(20) NOT NULL,
  `certification_id` bigint(20) NOT NULL,
  `target_exam_round_id` bigint(20) DEFAULT NULL,
  `target_exam_date` date DEFAULT NULL,
  `goal_title` varchar(200) DEFAULT NULL,
  `status` varchar(30) DEFAULT NULL,
  `created_at` datetime NOT NULL DEFAULT current_timestamp(),
  `daily_minutes` int(11) DEFAULT NULL COMMENT '하루 가용 학습시간(분) (확장)',
  PRIMARY KEY (`goal_id`),
  KEY `fk_user_goals_user` (`user_id`),
  KEY `fk_user_goals_cert` (`certification_id`),
  KEY `fk_user_goals_round` (`target_exam_round_id`),
  CONSTRAINT `fk_user_goals_cert` FOREIGN KEY (`certification_id`) REFERENCES `CERTIFICATIONS` (`certification_id`),
  CONSTRAINT `fk_user_goals_round` FOREIGN KEY (`target_exam_round_id`) REFERENCES `EXAM_ROUNDS` (`exam_round_id`),
  CONSTRAINT `fk_user_goals_user` FOREIGN KEY (`user_id`) REFERENCES `USERS` (`user_id`)
) ENGINE=InnoDB AUTO_INCREMENT=4 DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_general_ci;
/*!40101 SET character_set_client = @saved_cs_client */;
/*!40103 SET TIME_ZONE=@OLD_TIME_ZONE */;

/*!40101 SET SQL_MODE=@OLD_SQL_MODE */;
/*!40014 SET FOREIGN_KEY_CHECKS=@OLD_FOREIGN_KEY_CHECKS */;
/*!40014 SET UNIQUE_CHECKS=@OLD_UNIQUE_CHECKS */;
/*!40101 SET CHARACTER_SET_CLIENT=@OLD_CHARACTER_SET_CLIENT */;
/*!40101 SET CHARACTER_SET_RESULTS=@OLD_CHARACTER_SET_RESULTS */;
/*!40101 SET COLLATION_CONNECTION=@OLD_COLLATION_CONNECTION */;
/*!40111 SET SQL_NOTES=@OLD_SQL_NOTES */;

