-- =====================================================================
-- 01_schema.sql : PASS PACE 전체 테이블 (23개) — 새로 설치할 때 이 파일 하나로 구조를 만든다
--   = 팀 ERD(passpace_erd.sql, 20개) + 확장 컬럼(옛 02·08) + 새 테이블 3개(옛 10·12)
--   실행 순서: 01_schema(이 파일) → 02_seed
--   DBeaver: 파일을 열고 "스크립트 실행"(Alt+X). 다시 실행하면 모든 테이블을 지우고 새로 만든다 (데이터도 삭제됨)
--
--   ※ 칸 순서를 바꾸지 말 것: 배포 DB 는 칸 이름 없이 값만 넣는 덤프(90_passpace_data.sql)로 채운다
--     → 확장 칸은 옛 ALTER 로 붙던 자리(표 맨 뒤, login_id 만 user_id 다음) 그대로 두었다
--   ※ (확장) 표시 = 팀 ERD 에 없던 칸. 누가 왜 넣었는지는 칸 COMMENT 와 아래 주석 참고
--   ※ 11-30 정리 전 파일 목록(01~17)은 git 기록에 남아 있다
-- =====================================================================
CREATE DATABASE IF NOT EXISTS passpace_merged CHARACTER SET utf8mb4 COLLATE utf8mb4_general_ci;
USE passpace_merged;

SET FOREIGN_KEY_CHECKS = 0;
DROP TABLE IF EXISTS REVIEW_SUBJECT_MENTIONS, CERTIFICATION_EXAM_INFO, CERTIFICATION_INFO, AI_PLAN_PROPOSALS, CHAT_MESSAGES, CHAT_CONVERSATIONS, STUDY_SESSIONS,
  STUDY_PLAN_DETAILS, PLAN_GOALS, STUDY_PLANS, GOAL_SUBJECTS, USER_GOALS, USERS, PASS_REVIEWS,
  STUDY_REFERENCE_STATS, EXAM_SCHEDULE_CHANGE_LOGS, EXAM_ROUNDS, CERT_RELATIONS, SUBJECT_LINKS,
  CERTIFICATION_SUBJECTS, CERTIFICATIONS, DATA_SYNC_JOBS, DATA_SOURCES;
SET FOREIGN_KEY_CHECKS = 1;

-- ---------------------------------------------------------------------
-- 1. 수집 출처
-- ---------------------------------------------------------------------
CREATE TABLE DATA_SOURCES (
  source_id      BIGINT        NOT NULL AUTO_INCREMENT,
  source_name    VARCHAR(100)  NOT NULL,
  source_type    VARCHAR(30)   NULL,
  provider_name  VARCHAR(100)  NULL,
  base_url       VARCHAR(500)  NULL,
  active_yn      CHAR(1)       NOT NULL DEFAULT 'Y',
  created_at     DATETIME      NOT NULL DEFAULT CURRENT_TIMESTAMP,
  -- [용성] 수집 정책: 약관·robots.txt·AI 활용 허용 여부를 사람이 확인한 날짜 (비어 있는 CRAWL 출처는 수집 안 함)
  permission_checked_at  DATETIME  NULL COMMENT '수집 허용 여부 확인 일시 (확장)',
  PRIMARY KEY (source_id)
) ENGINE=InnoDB;

CREATE TABLE DATA_SYNC_JOBS (
  sync_log_id    BIGINT        NOT NULL AUTO_INCREMENT,
  source_id      BIGINT        NOT NULL,
  sync_target    VARCHAR(100)  NULL,
  started_at     DATETIME      NULL,
  ended_at       DATETIME      NULL,
  success_count  INT           NULL,
  failed_count   INT           NULL,
  skipped_count  INT           NULL,
  status         VARCHAR(30)   NULL,
  fail_type      VARCHAR(100)  NULL,
  error_message  TEXT          NULL,
  PRIMARY KEY (sync_log_id),
  CONSTRAINT fk_sync_jobs_source FOREIGN KEY (source_id) REFERENCES DATA_SOURCES (source_id)
) ENGINE=InnoDB;

-- ---------------------------------------------------------------------
-- 2. 자격증 · 과목
-- ---------------------------------------------------------------------
CREATE TABLE CERTIFICATIONS (
  certification_id  BIGINT        NOT NULL AUTO_INCREMENT,
  cert_name         VARCHAR(150)  NOT NULL,
  cert_type         VARCHAR(50)   NULL,
  issuing_org       VARCHAR(100)  NULL,
  source_exam_code  VARCHAR(80)   NULL,
  active_yn         CHAR(1)       NOT NULL DEFAULT 'Y',
  pass_criteria     VARCHAR(200)  NULL COMMENT '합격 기준 (확장)',
  PRIMARY KEY (certification_id)
) ENGINE=InnoDB;

CREATE TABLE CERTIFICATION_SUBJECTS (
  certification_subject_id  BIGINT        NOT NULL AUTO_INCREMENT,
  certification_id          BIGINT        NOT NULL,
  subject_name              VARCHAR(150)  NOT NULL,
  exam_type                 VARCHAR(30)   NULL,
  base_hours                DECIMAL(8,2)  NULL,
  no_base_hours             DECIMAL(8,2)  NULL,
  display_order             INT           NULL,
  scope_version             VARCHAR(80)   NULL,
  official_reference_url    VARCHAR(500)  NULL,
  source_id                 BIGINT        NULL,
  verified_at               DATETIME      NULL,
  PRIMARY KEY (certification_subject_id),
  CONSTRAINT fk_cert_subjects_cert   FOREIGN KEY (certification_id) REFERENCES CERTIFICATIONS (certification_id),
  CONSTRAINT fk_cert_subjects_source FOREIGN KEY (source_id)        REFERENCES DATA_SOURCES (source_id)
) ENGINE=InnoDB;

CREATE TABLE SUBJECT_LINKS (
  link_id            BIGINT        NOT NULL AUTO_INCREMENT,
  subject_id         BIGINT        NOT NULL,
  linked_subject_id  BIGINT        NOT NULL,
  link_note          VARCHAR(200)  NULL,
  created_at         DATETIME      NOT NULL DEFAULT CURRENT_TIMESTAMP,
  PRIMARY KEY (link_id),
  CONSTRAINT fk_subject_links_subject FOREIGN KEY (subject_id)        REFERENCES CERTIFICATION_SUBJECTS (certification_subject_id),
  CONSTRAINT fk_subject_links_linked  FOREIGN KEY (linked_subject_id) REFERENCES CERTIFICATION_SUBJECTS (certification_subject_id)
) ENGINE=InnoDB;

CREATE TABLE CERT_RELATIONS (
  relation_id       BIGINT       NOT NULL AUTO_INCREMENT,
  certification_id  BIGINT       NOT NULL,
  related_cert_id   BIGINT       NOT NULL,
  relation_type     VARCHAR(30)  NULL,
  rank_no           INT          NULL,
  source_id         BIGINT       NULL,
  sample_count      INT          NULL,
  created_at        DATETIME     NOT NULL DEFAULT CURRENT_TIMESTAMP,
  PRIMARY KEY (relation_id),
  CONSTRAINT fk_cert_rel_cert    FOREIGN KEY (certification_id) REFERENCES CERTIFICATIONS (certification_id),
  CONSTRAINT fk_cert_rel_related FOREIGN KEY (related_cert_id)  REFERENCES CERTIFICATIONS (certification_id),
  CONSTRAINT fk_cert_rel_source  FOREIGN KEY (source_id)        REFERENCES DATA_SOURCES (source_id)
) ENGINE=InnoDB;

-- ---------------------------------------------------------------------
-- 3. 시험 회차
-- ---------------------------------------------------------------------
CREATE TABLE EXAM_ROUNDS (
  exam_round_id     BIGINT       NOT NULL AUTO_INCREMENT,
  certification_id  BIGINT       NOT NULL,
  source_id         BIGINT       NULL,
  source_exam_code  VARCHAR(80)  NULL,
  exam_year         INT          NULL,
  round_no          INT          NULL,
  exam_type         VARCHAR(30)  NULL,
  reg_start_at      DATETIME     NULL,
  reg_end_at        DATETIME     NULL,
  add_reg_start_at  DATETIME     NULL,
  add_reg_end_at    DATETIME     NULL,
  exam_date         DATE         NULL,
  exam_start_date   DATE         NULL,
  exam_end_date     DATE         NULL,
  result_date       DATE         NULL,
  last_synced_at    DATETIME     NULL,
  -- [용성] 합격률 API(15089380) 값 + 같은 회차 중복 저장 방지
  applicant_count   INT          NULL COMMENT '응시자 수 (확장)',
  pass_count        INT          NULL COMMENT '합격자 수 (확장)',
  pass_rate         DECIMAL(5,2) NULL COMMENT '합격률 % (확장)',
  PRIMARY KEY (exam_round_id),
  UNIQUE KEY UK_EXAM_ROUNDS_ROUND (certification_id, exam_year, round_no, exam_type),
  KEY fk_exam_rounds_source (source_id),
  CONSTRAINT fk_exam_rounds_cert   FOREIGN KEY (certification_id) REFERENCES CERTIFICATIONS (certification_id),
  CONSTRAINT fk_exam_rounds_source FOREIGN KEY (source_id)        REFERENCES DATA_SOURCES (source_id)
) ENGINE=InnoDB;

CREATE TABLE EXAM_SCHEDULE_CHANGE_LOGS (
  change_id            BIGINT        NOT NULL AUTO_INCREMENT,
  exam_round_id        BIGINT        NOT NULL,
  sync_log_id          BIGINT        NULL,
  old_exam_start_date  DATE          NULL,
  old_exam_end_date    DATE          NULL,
  new_exam_start_date  DATE          NULL,
  new_exam_end_date    DATE          NULL,
  old_schedule         JSON          NULL,
  new_schedule         JSON          NULL,
  changed_fields       JSON          NULL,
  change_reason        VARCHAR(500)  NULL,
  detected_at          DATETIME      NOT NULL DEFAULT CURRENT_TIMESTAMP,
  PRIMARY KEY (change_id),
  CONSTRAINT fk_change_logs_round FOREIGN KEY (exam_round_id) REFERENCES EXAM_ROUNDS (exam_round_id),
  CONSTRAINT fk_change_logs_sync  FOREIGN KEY (sync_log_id)   REFERENCES DATA_SYNC_JOBS (sync_log_id)
) ENGINE=InnoDB;

-- ---------------------------------------------------------------------
-- 4. 참고 자료 (후기 · 통계)
-- ---------------------------------------------------------------------
CREATE TABLE STUDY_REFERENCE_STATS (
  stat_id           BIGINT        NOT NULL AUTO_INCREMENT,
  certification_id  BIGINT        NOT NULL,
  exam_type         VARCHAR(30)   NULL,
  mean_hours        DECIMAL(8,2)  NULL,
  min_hours         DECIMAL(8,2)  NULL,
  max_hours         DECIMAL(8,2)  NULL,
  sample_count      INT           NULL,
  base_date         DATE          NULL,
  -- [공통] 한 행 = (자격증, 시험구분, 과목[NULL=전체], 전공[NULL=전체]) 의 참고 학습시간 (기획안 3.2③ · 7.1.4)
  --   stat_status: PROVISIONAL(소수 공개 사례·공식 비율 잠정값) / VERIFIED(합격 후기 유효 표본 10건 이상 실측)
  --   stat_key   : 위 4개 조합 문자열 (NULL 이 섞인 UNIQUE 대신 쓰는 중복 방지 키)
  certification_subject_id  BIGINT        NULL COMMENT '과목 (NULL=자격증 전체) (확장)',
  major_type                VARCHAR(30)   NULL COMMENT '전공 구분 (NULL=전체) (확장)',
  stat_status               VARCHAR(30)   NOT NULL DEFAULT 'PROVISIONAL' COMMENT 'PROVISIONAL/VERIFIED (확장)',
  source_id                 BIGINT        NULL COMMENT '근거 출처 (확장)',
  source_note               VARCHAR(500)  NULL COMMENT '산출 근거·한계 (확장)',
  stat_key                  VARCHAR(120)  NULL COMMENT '중복 방지 키 (확장)',
  updated_at                DATETIME      NULL COMMENT '갱신 일시 (확장)',
  PRIMARY KEY (stat_id),
  UNIQUE KEY UK_REF_STATS_KEY (stat_key),
  KEY fk_ref_stats_cert (certification_id),
  CONSTRAINT fk_ref_stats_cert FOREIGN KEY (certification_id) REFERENCES CERTIFICATIONS (certification_id)
) ENGINE=InnoDB;

CREATE TABLE PASS_REVIEWS (
  review_id         BIGINT        NOT NULL AUTO_INCREMENT,
  source_id         BIGINT        NULL,
  certification_id  BIGINT        NOT NULL,
  exam_type         VARCHAR(30)   NULL,
  major_type        VARCHAR(30)   NULL,
  source_url        VARCHAR(500)  NULL,
  posted_at         DATE          NULL,
  proof_yn          CHAR(1)       NULL,
  prep_days         INT           NULL,
  total_hours       DECIMAL(8,2)  NULL,
  daily_hours       VARCHAR(10)   NULL,
  study_subjects    VARCHAR(500)  NULL,
  evidence_text     TEXT          NULL,
  review_status     VARCHAR(30)   NULL,
  exclude_reason    VARCHAR(500)  NULL,
  -- [용성] 후기 통계용 (기획안 7.1.3 같은 작성자 1표본 · 7.1.4 작성자 ID 저장 금지). posted_at 으로 "최근 3년" 확인
  pass_yn           CHAR(1)       NULL COMMENT '합격 여부 Y/N (확장)',
  daily_minutes     INT           NULL COMMENT '하루 공부시간(분) (확장)',
  exam_year         INT           NULL COMMENT '응시 연도 (확장)',
  round_no          INT           NULL COMMENT '응시 회차 (확장)',
  study_method      VARCHAR(30)   NULL COMMENT '학습 방식 THEORY/PAST_EXAM/BALANCED (확장)',
  collected_at      DATETIME      NULL DEFAULT CURRENT_TIMESTAMP COMMENT '수집 일시 (확장)',
  author_hash       CHAR(64)      NULL COMMENT '작성자 해시 SHA-256 (아이디 원본 저장 안 함, 같은 작성자 1표본) (확장)',
  PRIMARY KEY (review_id),
  UNIQUE KEY UK_PASS_REVIEWS_URL (source_url),
  KEY fk_pass_reviews_source (source_id),
  KEY fk_pass_reviews_cert (certification_id),
  KEY IX_PASS_REVIEWS_AUTHOR (author_hash),
  CONSTRAINT fk_pass_reviews_source FOREIGN KEY (source_id)        REFERENCES DATA_SOURCES (source_id),
  CONSTRAINT fk_pass_reviews_cert   FOREIGN KEY (certification_id) REFERENCES CERTIFICATIONS (certification_id)
) ENGINE=InnoDB;

-- ---------------------------------------------------------------------
-- 5. 사용자 · 목표
-- ---------------------------------------------------------------------
CREATE TABLE USERS (
  user_id        BIGINT        NOT NULL AUTO_INCREMENT,
  login_id       VARCHAR(30)   NULL COMMENT '로그인 아이디 (확장)',   -- [한결] 아이디 로그인
  email          VARCHAR(255)  NOT NULL,
  password_hash  VARCHAR(255)  NOT NULL,
  nickname       VARCHAR(50)   NULL,
  created_at     DATETIME      NOT NULL DEFAULT CURRENT_TIMESTAMP,
  updated_at     DATETIME      NULL ON UPDATE CURRENT_TIMESTAMP,
  major_type     VARCHAR(50)   NULL,                -- MAJOR / NON_MAJOR / NULL(구분 없음)
  -- [JWT] 권한. 회원가입은 항상 USER (관리자 지정은 02_seed.sql 맨 아래)
  role           VARCHAR(20)   NOT NULL DEFAULT 'USER' COMMENT '권한: ADMIN 또는 USER (회원가입하면 항상 USER)',
  PRIMARY KEY (user_id),
  UNIQUE KEY uk_users_email (email),
  UNIQUE KEY UK_USERS_LOGIN_ID (login_id)
) ENGINE=InnoDB;

CREATE TABLE USER_GOALS (
  goal_id               BIGINT        NOT NULL AUTO_INCREMENT,
  user_id               BIGINT        NOT NULL,
  certification_id      BIGINT        NOT NULL,
  target_exam_round_id  BIGINT        NULL,
  target_exam_date      DATE          NULL,
  goal_title            VARCHAR(200)  NULL,
  status                VARCHAR(30)   NULL,
  created_at            DATETIME      NOT NULL DEFAULT CURRENT_TIMESTAMP,
  daily_minutes         INT           NULL COMMENT '하루 가용 학습시간(분) (확장)',   -- [한결]
  PRIMARY KEY (goal_id),
  CONSTRAINT fk_user_goals_user  FOREIGN KEY (user_id)              REFERENCES USERS (user_id),
  CONSTRAINT fk_user_goals_cert  FOREIGN KEY (certification_id)     REFERENCES CERTIFICATIONS (certification_id),
  CONSTRAINT fk_user_goals_round FOREIGN KEY (target_exam_round_id) REFERENCES EXAM_ROUNDS (exam_round_id)
) ENGINE=InnoDB;

CREATE TABLE GOAL_SUBJECTS (
  goal_subject_id           BIGINT        NOT NULL AUTO_INCREMENT,
  goal_id                   BIGINT        NOT NULL,
  certification_subject_id  BIGINT        NOT NULL,
  familiarity_level         INT           NULL,
  priority                  INT           NULL,
  target_hours              DECIMAL(8,2)  NULL,
  progress_rate             DECIMAL(5,2)  NULL,
  PRIMARY KEY (goal_subject_id),
  CONSTRAINT fk_goal_subjects_goal    FOREIGN KEY (goal_id)                  REFERENCES USER_GOALS (goal_id),
  CONSTRAINT fk_goal_subjects_subject FOREIGN KEY (certification_subject_id) REFERENCES CERTIFICATION_SUBJECTS (certification_subject_id)
) ENGINE=InnoDB;

-- ---------------------------------------------------------------------
-- 6. 학습 계획 · 기록
-- ---------------------------------------------------------------------
CREATE TABLE STUDY_PLANS (
  plan_id          BIGINT        NOT NULL AUTO_INCREMENT,
  user_id          BIGINT        NOT NULL,
  plan_name        VARCHAR(200)  NULL,
  plan_type        VARCHAR(30)   NULL,
  version_no       INT           NULL,
  start_date       DATE          NULL,
  end_date         DATE          NULL,
  weekday_minutes  JSON          NULL,
  status           VARCHAR(30)   NULL,
  PRIMARY KEY (plan_id),
  CONSTRAINT fk_study_plans_user FOREIGN KEY (user_id) REFERENCES USERS (user_id)
) ENGINE=InnoDB;

CREATE TABLE PLAN_GOALS (
  plan_id    BIGINT       NOT NULL,
  goal_id    BIGINT       NOT NULL,
  goal_role  VARCHAR(30)  NULL,
  priority   INT          NULL,
  PRIMARY KEY (plan_id, goal_id),
  CONSTRAINT fk_plan_goals_plan FOREIGN KEY (plan_id) REFERENCES STUDY_PLANS (plan_id),
  CONSTRAINT fk_plan_goals_goal FOREIGN KEY (goal_id) REFERENCES USER_GOALS (goal_id)
) ENGINE=InnoDB;

CREATE TABLE STUDY_PLAN_DETAILS (
  task_id                   BIGINT        NOT NULL AUTO_INCREMENT,
  user_id                   BIGINT        NOT NULL,
  plan_id                   BIGINT        NOT NULL,
  goal_id                   BIGINT        NULL,
  certification_subject_id  BIGINT        NULL,
  task_title                VARCHAR(200)  NULL,
  study_category            VARCHAR(50)   NULL,
  subject_name              VARCHAR(150)  NULL,
  scheduled_date            DATE          NULL,
  carried_from_date         DATE          NULL,
  estimated_minutes         INT           NULL,
  created_by                VARCHAR(30)   NULL,
  PRIMARY KEY (task_id),
  CONSTRAINT fk_plan_details_user    FOREIGN KEY (user_id)                  REFERENCES USERS (user_id),
  CONSTRAINT fk_plan_details_plan    FOREIGN KEY (plan_id)                  REFERENCES STUDY_PLANS (plan_id),
  CONSTRAINT fk_plan_details_goal    FOREIGN KEY (goal_id)                  REFERENCES USER_GOALS (goal_id),
  CONSTRAINT fk_plan_details_subject FOREIGN KEY (certification_subject_id) REFERENCES CERTIFICATION_SUBJECTS (certification_subject_id)
) ENGINE=InnoDB;

CREATE TABLE STUDY_SESSIONS (
  session_id       BIGINT       NOT NULL AUTO_INCREMENT,
  user_id          BIGINT       NOT NULL,
  task_id          BIGINT       NULL,
  study_date       DATE         NULL,
  start_time       TIME         NULL,
  end_time         TIME         NULL,
  actual_minutes   INT          NULL,
  input_method     VARCHAR(30)  NULL,
  digestion_level  INT          NULL,
  PRIMARY KEY (session_id),
  CONSTRAINT fk_sessions_user FOREIGN KEY (user_id) REFERENCES USERS (user_id),
  CONSTRAINT fk_sessions_task FOREIGN KEY (task_id) REFERENCES STUDY_PLAN_DETAILS (task_id)
) ENGINE=InnoDB;

-- ---------------------------------------------------------------------
-- 7. AI · 챗봇
-- ---------------------------------------------------------------------
CREATE TABLE CHAT_CONVERSATIONS (
  con_id      BIGINT        NOT NULL AUTO_INCREMENT,
  user_id     BIGINT        NOT NULL,
  title       VARCHAR(200)  NULL,
  status      VARCHAR(30)   NULL,
  created_at  DATETIME      NOT NULL DEFAULT CURRENT_TIMESTAMP,
  updated_at  DATETIME      NULL ON UPDATE CURRENT_TIMESTAMP,
  PRIMARY KEY (con_id),
  CONSTRAINT fk_chat_conv_user FOREIGN KEY (user_id) REFERENCES USERS (user_id)
) ENGINE=InnoDB;

CREATE TABLE CHAT_MESSAGES (
  message_id  BIGINT       NOT NULL AUTO_INCREMENT,
  con_id      BIGINT       NOT NULL,
  role        VARCHAR(20)  NOT NULL,
  content     MEDIUMTEXT   NULL,
  created_at  DATETIME     NOT NULL DEFAULT CURRENT_TIMESTAMP,
  PRIMARY KEY (message_id),
  CONSTRAINT fk_chat_msg_conv FOREIGN KEY (con_id) REFERENCES CHAT_CONVERSATIONS (con_id)
) ENGINE=InnoDB;

CREATE TABLE AI_PLAN_PROPOSALS (
  proposal_id        BIGINT        NOT NULL AUTO_INCREMENT,
  user_id            BIGINT        NOT NULL,
  goal_id            BIGINT        NULL,
  current_plan_id    BIGINT        NULL,
  proposed_plan_id   BIGINT        NULL,
  message_id         BIGINT        NULL,
  delay_reason_type  VARCHAR(50)   NULL,
  delay_note         VARCHAR(500)  NULL,
  model_name         VARCHAR(100)  NULL,
  proposal_result    TEXT          NULL,
  acceptance_status  VARCHAR(30)   NULL,
  created_at         DATETIME      NOT NULL DEFAULT CURRENT_TIMESTAMP,
  accepted_at        DATETIME      NULL,
  PRIMARY KEY (proposal_id),
  CONSTRAINT fk_proposals_user     FOREIGN KEY (user_id)          REFERENCES USERS (user_id),
  CONSTRAINT fk_proposals_goal     FOREIGN KEY (goal_id)          REFERENCES USER_GOALS (goal_id),
  CONSTRAINT fk_proposals_current  FOREIGN KEY (current_plan_id)  REFERENCES STUDY_PLANS (plan_id),
  CONSTRAINT fk_proposals_proposed FOREIGN KEY (proposed_plan_id) REFERENCES STUDY_PLANS (plan_id),
  CONSTRAINT fk_proposals_message  FOREIGN KEY (message_id)       REFERENCES CHAT_MESSAGES (message_id)
) ENGINE=InnoDB;

-- ---------------------------------------------------------------------
-- 8. 후기별 과목 언급 [용성] — 후기 1편 × 과목 1개 × 언급 종류 1개 = 1줄
--    원문은 저장하지 않는다 (evidence_text 는 뽑은 값으로 만든 요약문). 후기를 지우면 함께 지워진다 (CASCADE)
-- ---------------------------------------------------------------------
CREATE TABLE REVIEW_SUBJECT_MENTIONS (
  mention_id                BIGINT        NOT NULL AUTO_INCREMENT COMMENT '줄 번호',
  review_id                 BIGINT        NOT NULL COMMENT '후기 (PASS_REVIEWS)',
  certification_subject_id  BIGINT        NULL     COMMENT '과목 번호. 2027 출제기준에 없는 옛 과목(소프트웨어 설계)은 NULL',
  subject_name              VARCHAR(100)  NOT NULL COMMENT '과목명 (CERTIFICATION_SUBJECTS.subject_name 표기, 옛 과목은 이름 그대로)',
  mention_type              VARCHAR(20)   NOT NULL COMMENT 'HOURS 시간 / RATIO 비율 / SKIPPED 건너뜀 / DIFFICULT 어려움 / EASY 쉬움',
  study_hours               DECIMAL(6,2)  NULL     COMMENT '과목 공부시간(시간). HOURS·SKIPPED(0) 일 때만',
  hours_ratio               DECIMAL(5,2)  NULL     COMMENT '전체 공부시간 중 비율(%). RATIO 일 때만',
  estimated_yn              CHAR(1)       NOT NULL DEFAULT 'N' COMMENT 'Y = 일수 × 하루 공부시간처럼 환산한 값',
  evidence_text             VARCHAR(500)  NULL     COMMENT '근거 요약문 (원문 아님)',
  created_at                DATETIME      NOT NULL DEFAULT CURRENT_TIMESTAMP COMMENT '저장 시각',
  PRIMARY KEY (mention_id),
  UNIQUE KEY UK_REVIEW_SUBJECT_MENTION (review_id, subject_name, mention_type),
  KEY IX_RSM_SUBJECT (certification_subject_id, mention_type),
  CONSTRAINT fk_rsm_review  FOREIGN KEY (review_id)                REFERENCES PASS_REVIEWS (review_id) ON DELETE CASCADE,
  CONSTRAINT fk_rsm_subject FOREIGN KEY (certification_subject_id) REFERENCES CERTIFICATION_SUBJECTS (certification_subject_id),
  CONSTRAINT ck_rsm_type    CHECK (mention_type IN ('HOURS', 'RATIO', 'SKIPPED', 'DIFFICULT', 'EASY')),
  CONSTRAINT ck_rsm_hours   CHECK (study_hours IS NULL OR study_hours BETWEEN 0 AND 999),
  CONSTRAINT ck_rsm_ratio   CHECK (hours_ratio IS NULL OR hours_ratio BETWEEN 0 AND 100),
  CONSTRAINT ck_rsm_est     CHECK (estimated_yn IN ('Y', 'N'))
) ENGINE=InnoDB COMMENT='후기별 과목 언급 (후기 1편 × 과목 1개 × 언급 종류 1개)';

-- ---------------------------------------------------------------------
-- 9. 지원 자격증 정보 메뉴 (앱 홈 "지원 자격증" → 목록 → 상세)
--    값이 NULL 인 칸은 앱에 "공식 사이트에서 확인" 으로 보인다
-- ---------------------------------------------------------------------
CREATE TABLE CERTIFICATION_INFO (
  certification_id       BIGINT        NOT NULL,
  grade                  VARCHAR(30)   NULL COMMENT '등급 (기사, 1급, 2급 ...)',
  category               VARCHAR(20)   NULL COMMENT '분야: IT / 데이터 / 사무·회계 / 안전',
  summary                VARCHAR(300)  NULL COMMENT '한 줄 소개',
  eligibility            VARCHAR(500)  NULL COMMENT '응시자격 (줄바꿈으로 항목 구분, 없으면 제한 없음)',
  eligibility_check_url  VARCHAR(500)  NULL COMMENT '응시자격 자가진단 링크',
  always_open_yn         CHAR(1)       NOT NULL DEFAULT 'N' COMMENT '상시 시험 여부 (회차 없음)',
  written_exemption      VARCHAR(200)  NULL COMMENT '필기 면제 규정',
  required_items         VARCHAR(300)  NULL COMMENT '준비물',
  validity               VARCHAR(100)  NULL COMMENT '자격 유효기간',
  refund_note            VARCHAR(300)  NULL COMMENT '접수 취소·환불 요약',
  refund_url             VARCHAR(500)  NULL,
  result_notice          VARCHAR(200)  NULL COMMENT '합격 발표 방법',
  related_certs          VARCHAR(200)  NULL COMMENT '관련 자격 (표시용 문장)',
  official_url           VARCHAR(500)  NULL COMMENT '공식 안내',
  apply_url              VARCHAR(500)  NULL COMMENT '원서 접수',
  info_verified_at       DATE          NULL COMMENT '공식 사이트에서 값을 확인한 날',
  PRIMARY KEY (certification_id),
  CONSTRAINT fk_cert_info_cert FOREIGN KEY (certification_id) REFERENCES CERTIFICATIONS (certification_id)
) ENGINE=InnoDB;

CREATE TABLE CERTIFICATION_EXAM_INFO (
  certification_exam_info_id  BIGINT        NOT NULL AUTO_INCREMENT,
  certification_id            BIGINT        NOT NULL,
  exam_type                   VARCHAR(30)   NOT NULL COMMENT 'WRITTEN / PRACTICAL',
  exam_fee                    INT           NULL COMMENT '응시료 (원)',
  question_count              INT           NULL,
  duration_minutes            INT           NULL,
  exam_method                 VARCHAR(200)  NULL COMMENT '예: CBT · 객관식 4지 택일',
  pass_criteria               VARCHAR(200)  NULL COMMENT '과목별 과락 포함',
  scope_year                  SMALLINT      NULL COMMENT '출제기준 적용 연도',
  PRIMARY KEY (certification_exam_info_id),
  UNIQUE KEY UK_CERT_EXAM_INFO (certification_id, exam_type),
  CONSTRAINT fk_cert_exam_info_cert FOREIGN KEY (certification_id) REFERENCES CERTIFICATIONS (certification_id)
) ENGINE=InnoDB;

-- 확인: 23개가 나와야 함
SELECT COUNT(*) AS table_count FROM information_schema.TABLES WHERE TABLE_SCHEMA = 'passpace_merged';
