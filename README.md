# PASS PACE

자격증 학습 계획 서비스. main 에는 서버와 앱을 폴더로 나눠 담는다.

```
passpace/ (main)
├── server/   Spring Boot 서버 (Java 21, Gradle)  ← develop 브랜치 내용
├── app/      Flutter 앱 (Android)                ← passpace-app-full 브랜치 내용
└── README.md
```

## 실행
- 서버: `cd server` 후 `gradlew bootRun` (로컬 설정 `server/src/main/resources/application-local.yml`은 각자 PC에서 관리)
- 앱: `cd app` 후 `flutter pub get` → `flutter run`
- Windows에서 서버를 한 번에 켜려면 `app/서버 켜기.cmd` (같은 저장소의 `server/`를 자동으로 찾음)
- 챗봇은 Claude API 를 쓴다. 키는 환경변수 `ANTHROPIC_API_KEY` 또는 `application-local.yml` 의 `passpace.claude.api-key` (저장소·단체방에 올리지 않음). 키가 없어도 서버는 켜지고 챗봇만 기본 안내로 답한다
- 자세한 내용은 `server/README.md`, `app/README.md`

## 브랜치 규칙
| 브랜치 | 내용 | 작업 방식 |
|---|---|---|
| `develop` | 자바 서버 | 기능 브랜치 → `develop` 으로 PR |
| `passpace-app-full` | Flutter 앱 | 기능 브랜치 → `passpace-app-full` 로 PR |
| `main` | 두 브랜치를 `server/`, `app/` 폴더로 나눠 담은 최종본 | 관리자가 두 브랜치 최신 내용을 폴더에 넣어 갱신 |

- 흐름은 한 방향만: `develop` / `passpace-app-full` → `main`
- **하지 말 것**: `main` 을 `develop`·`passpace-app-full` 로 병합하기(PR 화면의 "Update branch" 포함), 깃허브 웹에서 `develop` → `main` PR 을 바로 만들기. 두 경우 모두 폴더 구조가 섞인다
- 기능 PR 을 만들 때 base 가 `main` 으로 잡혀 있지 않은지 확인

## main 에만 있는 설정
- `server/.gitignore` 의 `collect-data/`
- `app/scripts/Start-TeamServer.ps1` 의 `(Join-Path $appParent 'server')` 한 줄 (같은 저장소의 `server/` 자동 탐색)

## 변경 기록 (자세한 내용은 각 README)
| 날짜 | 담당 | 내용 | 위치 |
|---|---|---|---|
| 11-09~10 | 팀 | 3인 코드 통합(#1~#6), 팀 DB `passpace_merged` 확정 | - |
| 11-13 | 동건 | 세션 로그인 → JWT 인증(#7), USERS.role(db/08) | - |
| 11-14 | 용성 | 후기 수집 리빌딩(크롤링 + 네이버 검색 API), 컴활 1급·ADsP 추가(db/09) (#8) | - |
| 11-14 | 팀 | 웹 → 앱(Flutter) 플랫폼 전환 결정 | - |
| 11-15~17 | 팀 | 자격증 3개 묶음 계획·상담 채팅 계획(동건), 학습기록·통계 API·Flutter 앱 공유(한결), 과목 언급 수집 db/10(용성) (#9~#12) | - |
| 11-19 | 동건 | 계획 여러 개 관리, 상담 요일·요일별 시간, 단계별 계획 카드, 재편성 추천, API 8개 추가·변경 | server 6장, app README |
| 11-20 | 용성 | 총학습량 계산 수정, 일지형 후기 합산, 과목 언급 끝까지 자동, ADsP·컴활 과목 비율(db/11) | server 6-1장 |
| 11-21 | 용성 | 네이버 후기 보충·박스플롯, 관리자 수집자료정보 페이지 | - |
| 11-22 | 동건 | 과목 비율을 수집 데이터 기준으로, 챗봇 로컬 LLM(Ollama) → Claude API | server 7장 |
| 11-23 | - | main 을 develop(#22)·passpace-app-full(#23) 최신으로 갱신 | - |
| 11-24 | 용성 | 네이버 후기 본문 재판정(유효 후기 968 → 5,634건), 새 자격증 후기 양 시험 측정 | - |
| 11-25 | 용성 | Docker + Tailscale 모의 배포 서버, 앱에서 Tailscale 서버(100.x) http 허용 | - |
| 11-26 | 한결 | 앱 13건(홈 진행률, 계획 전체 수정, 타이머, 과목 색, 통계, 회원탈퇴), API 6건(일정·기간·전체 계획 수정, 회원탈퇴) (#25, #27) | server docs/api-contract.md |
| 11-26 | 동건 | 상담 계획에서 자격증별 하루 시간 읽기 수정 (#26) | - |
| 11-26 | 용성 | 자격증 4종 → 9종, 지원 자격증 정보 메뉴·API(`/api/certifications`), db/12~15 (#28, #29) | - |
| 11-27 | 용성 | 팀 공용 Docker DB(Tailscale), 릴리스 빌드 오류 수정(network_security_config) | - |
| 11-29~30 | 용성 | 자격증 정보 빈칸·합격률 고정값(수집값이 있으면 수집값 우선), 관리자 화면에 연결 서버·DB 종류 표시, 앱 서버 연결 버튼·홈 주간 일정·네이버 본문 재판정 화면, 유사전공 삭제(전공/비전공), DB 스크립트 `db/01~18` → `01_schema`·`02_seed`·`update/` 정리 (#32, #33) | server 3-2장 |
| 12-01 | 용성 | 새 5종 네이버 검색어 보강, 시나공 시험후기·맞추다 합격 수기 수집, 크롤링 수집 사이트 체크박스(#32, #33). 변경 기록 병합(#31), 네트워크 설정 PR #30 은 #33 에 포함되어 닫음. server·app 최신본을 main 에 반영(#34), 도커 서버 새 버전 반영(후기 69,670건 유지), 배포용 APK 빌드, 네이버 블로그 본문 재판정 1,000건(유효 약 32%, 카페는 남음) | - |
| 12-02 | 동건 | 상담 AI 확장(학습 현황·결과 해설·이해도), AI 학습전략·재편성 설명·지난 대화·자격증 추천, 전산회계 1·2급 포함 새 3종, 30분 단위 계산, 조기 학습 종료·밀린 학습·계획 이름 (#35), 앱 다크 모드·미리 하기·밀린 학습 카드·진도율 표시 (#36) | - |
| 12-02 | 용성 | server·app 최신본을 main 에 반영, #34 에 잘못 들어간 11-26 내용 바로잡음 (#37) | - |
| 12-03 | 동건 | 밀린 시간 계산을 앱 진행률 규칙과 통일, 조기 완료 표시 보완 (#40). 앱: UI 시안 반영, 집중 잠금·배정 시간 알림 (#41) | - |
| 12-03 | 동건 | 쓰지 않는 테이블 3개·칸 16개 정리, 테이블 23 → 20, `db/update/1203_drop_unused.sql` (#43). 이 코드로 서버를 올려야 회원탈퇴가 된다 | server 3-2장 |
| 12-03 | 용성 | server·app 최신본을 main 에 반영 (#42, #44), 제출용 API 문서(87개) 작성. 학습기록 연결 계획 삭제 PR(#38, #39)은 병합 없이 닫음 | - |
| 12-05 | 용성 | 자격증 11종 추가(응시료·합격률·일정 수집, 못 구하는 값은 `collect-data/manual/certs.json` 수기 파일), 서버 시작 시 빈 DB 자동 생성, `db/` 를 `01_schema.sql`·`02_data.sql` 2개로 정리 (`02_data.sql` 은 회원 정보가 있어 저장소 제외, `db/update/` 삭제). 앱: 관리자 "수기 자료 다시 읽기" (#45, #46) | server `db/` |
| 12-05 | 용성 | 서버 README DB 안내를 2개 파일 자동 생성 방식으로 갱신 (#48), 제출용 API 문서를 지금 코드 기준 53개로 갱신 (관리자 API 40 → 6). server·app 최신본을 main 에 반영 (#47, #49) | server 3-2장 |
| 12-06 | 용성 | LLM 후기 분석 도입: 후기 7,368건 재분석(후기 아닌 글 1,760건 제외, 전공 아는 후기 +46%, 과목 난이도 후기 2.9배, 과목별 공부 팁 6,218개), LLM 처리 기록 표 `REVIEW_LLM_EXTRACTIONS` 추가(표 20 → 21, `db/03_llm_extraction.sql`)·팀 도커 DB 반영. 관리자 앱 수집/정제/결과 3탭, 회원가입 닉네임 중복 확인·이메일 인증(기본 꺼짐), 웹 관리자 화면·후보 탐색 코드 삭제 (커밋 전). 이후 feature 브랜치에 커밋, 정제 탭에 LLM 누적·예상 비용 표시 추가 (병합 전) | server `db/` |
| 12-06 | 동건 | 계획 API를 컨트롤러 → 서비스 → 저장소로 분리, 자격증 3개 제한 제거, 시간이 모자란 계획 저장 거절, 하루 최대 16시간, 상담 AI 엉뚱한 질문 차단(ChatGuard). 앱 큰 파일 4개 기능별 분리 (feature 브랜치, 병합 전) | - |
| 12-06 | 한결 | 앱 UI/UX 개선: 라이트·다크 모드와 라임 강조색 통일, 홈·학습계획·타이머·학습기록·학습통계 화면 개편 (`app-UI` 브랜치 커밋, 병합 전) | - |

## git 밖 로컬 데이터
- `server/collect-data/`, `server/src/main/resources/application-local.yml`
