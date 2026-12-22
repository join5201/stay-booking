# backend

O2O 숙박 예약 백엔드. Spring Boot 모듈 하나에 예약, 결제, 재고 같은 컨텍스트별로 패키지를 나눈다. 실행은 2절과 3절, 구조는 5절, 구현한 기능은 6절에 있다.

최초 작성: 2026-09-08
최종 갱신: 2026-12-22 (6절을 기능 중심 표로 줄임. 3절 테스트 주의, 5절 층 설명. 앞의 이력은 git log와 progress.md)

이 파일은 사람이 읽는 설명서다. 에이전트용 규칙은 따로 있다.

| 파일 | 독자 | 무엇 |
|---|---|---|
| CLAUDE.md | Claude Code와 생성 에이전트 | 읽는 순서, 층 규칙, 테스트 규칙, 금지 |
| AGENTS.md | Codex와 평가 에이전트 | 허용 입력, 허용 명령, 코드 평가 제약 |

어려웠던 문제와 측정 결과는 [핵심 문제 상세](docs/core-problems.md)에, 요청과 응답은 [API 명세](../document/11-o2o-api-spec.md)에 있다.

## 1. 확정된 판 (2026-09-08 실측. 2026-10-26 MySQL 8.4)

| 항목 | 값 | 어떻게 확인했나 |
|---|---|---|
| Spring Boot | 4.1.1 | start.spring.io metadata의 기본값 |
| Gradle | 9.7.1 | 뼈대에 들어 있는 wrapper. gradlew --version |
| Java 툴체인 | 21 | build.gradle. 로컬 JDK는 Microsoft 21.0.11 |
| MySQL 이미지 | mysql:8.4 | 서버와 같은 8.4 LTS. 2026-10-26 SELECT VERSION()이 8.4.11 |

Java 17도 로컬에 있으나(Temurin 17.0.18) 툴체인은 21이다. PATH의 java가 17이므로 Gradle을 부를 때 JAVA_HOME을 21로 준다.

## 2. 처음 한 번 하는 준비

backend/env.example을 backend/.env로 복사하고 값을 채운다. .env는 추적하지 않는다. 값은 로컬 테스트용이고 저장소에 올리지 않는다.

```
cp backend/env.example backend/.env
```

| 이름 | 무엇 |
|---|---|
| O2O_MYSQL_ROOT_PASSWORD | 컨테이너 root 비밀번호 |
| O2O_MYSQL_USER | 애플리케이션이 붙을 계정 이름 |
| O2O_MYSQL_PASSWORD | 그 계정의 비밀번호 |

본보기 파일 이름에 앞 점이 없는 이유가 있다. .claude/settings.json의 deny가 Edit(**/.env.*)로 .env로 시작하는 모든 파일을 막는다. 그 규칙을 좁혀 예외를 만들면 나중에 생기는 새 접미사가 안 막힌다. 규칙은 넓게 두고 본보기 파일만 그 패턴 밖으로 뺐다. 이슈 39.

## 3. 실행 (2026-12-22 테스트 주의)

```
docker compose -f backend/docker-compose.yml up -d
cd backend && JAVA_HOME=<JDK 21 경로> ./gradlew test
cd backend && JAVA_HOME=<JDK 21 경로> ./gradlew bootRun
```

둘째 줄은 테스트, 셋째 줄은 프론트가 부를 서버다. bootRun은 끌 때까지 그 터미널을 쓰므로 저장소 루트에서 새 터미널로 친다.

테스트와 서버가 같은 DB(o2o_catalog_test)를 쓴다. 테스트를 돌리면 로컬 DB의 데이터가 지워진다. DB 표는 `src/main/resources/db/migration`의 SQL을 Flyway가 순서대로 실행해 만든다.

실패 시 출력 예시.

```
error during connect: ... dockerDesktopLinuxEngine: The system cannot find the file specified.
```
Docker Desktop이 꺼져 있다. 켜고 다시 실행한다.

```
Communications link failure ... Connection refused: connect
```
컨테이너가 아직 안 떴거나 포트가 다르다. docker compose ps로 상태를 본다.

```
Access denied for user
```
backend/.env의 계정 이름이나 비밀번호가 컨테이너를 처음 만들 때 쓴 값과 다르다. 컨테이너를 내렸다 다시 올린다.

## 4. 포트 (2026-09-23 백엔드 서버 행)

| 대상 | 포트 | 이유 |
|---|---|---|
| 테스트 MySQL 컨테이너 | 127.0.0.1:3307 | 3306은 이 기계의 다른 MySQL이 이미 쓰고 있다(2026-09-08 확인) |
| 백엔드 서버 | 8080 | Spring Boot 기본값이다. backend/src/main/resources/application.properties에 server.port가 없다(2026-09-23 확인) |

## 5. 패키지 구조 (2026-12-22)

com.o2o 아래를 컨텍스트로 나눈다.

| 패키지 | 하는 일 |
|---|---|
| catalog | 숙소와 객실 타입 |
| inventory | 날짜별 재고와 요금 |
| promotion | 자동 적용 할인과 가격 계산 |
| booking | 예약 생성, 확정, 취소, 만료, 멱등 처리 |
| payment | 모의 결제 요청, 결과 기록, 환불 |
| search | 검색과 가용성, 예상 금액 조회. 자기 애그리거트가 없는 읽기 모델이다 |
| shared | 금액, ID, 날짜 형식, 행위자 확인, 공통 오류 응답 |

컨텍스트 안은 네 층으로 나눈다. search는 api와 application 둘만 있다.

| 층 | 하는 일 | 여기서 하는 검증 |
|---|---|---|
| api | HTTP 요청과 응답 | 입력 형식 |
| application | 트랜잭션, 다른 컨텍스트 호출 | 다른 컨텍스트를 봐야 아는 조건. 예: 객실 최대 인원 |
| domain | 애그리거트와 값 객체 | 업무 규칙. 예: 총량은 판매와 선점의 합 이상 |
| infrastructure | JPA, 스케줄러, 이벤트 구독 | 유일성과 무결성은 DB 제약 |

층마다 `package-info.java`가 있고 거기에 그 층이 하는 일과 설계 근거가 적혀 있다.

## 6. 구현한 기능 (2026-12-22)

계획한 40개 기능을 모두 구현해 main에 병합했다. API 33개, 내부 처리 4개, 접근 범위 3개다. 검증 시나리오 T01~T30은 [API 명세의 검증 기준](../document/11-o2o-api-spec.md#verification)에 있다.

| 묶음 | 기능 | 개수 | 검증 시나리오 | 주요 PR |
|---|---|---|---|---|
| 숙소와 객실 | CAT-01~09 | 9 | T01, T02 | [145](https://github.com/join5201/stay-booking/pull/145) |
| 재고와 요금 | INV-01~05, RATE-01~04 | 9 | T03~T07 | [115](https://github.com/join5201/stay-booking/pull/115) |
| 프로모션과 검색 | PROMO-01~05, SEARCH-01~03 | 8 | T12, T13, T27, T28 | [98](https://github.com/join5201/stay-booking/pull/98) |
| 예약과 선점 | BOOK-01~03, HoldInventory | 4 | T06~T13 | [127](https://github.com/join5201/stay-booking/pull/127), [156](https://github.com/join5201/stay-booking/pull/156) |
| 결제와 확정 | PAY-01~02, INTERNAL-01, ConfirmBooking | 4 | T14~T23, T26 | [133](https://github.com/join5201/stay-booking/pull/133), [175](https://github.com/join5201/stay-booking/pull/175) |
| 취소와 만료 | BOOK-04, ExpireBooking, RefundPayment | 3 | T17~T20, T22~T25, T29 | [138](https://github.com/join5201/stay-booking/pull/138), [156](https://github.com/join5201/stay-booking/pull/156) |
| 접근 범위 | 로컬 행위자, 소유권, Mock 경로 | 3 | T02, T30 | [133](https://github.com/join5201/stay-booking/pull/133) |

이 표를 만든 뒤에 객실 이름을 묶어 조회하는 CAT-10을 더했다. 그래서 지금 명세의 서비스 API 33개에는 CAT-10이 들어 있고, INTERNAL-01은 로컬 Mock API로 따로 센다.

재고와 요금 묶음은 두 번째 평가를 보류했다. 나머지 진행 과정과 평가 기록은 [progress.md](../harness/state/progress.md)와 [평가 결정](../harness/decisions/README.md)에 있다. 묶음의 상태가 바뀌면 progress.md의 행과 이 표를 같은 커밋에서 고친다(`.claude/rules/record.md` B2).
