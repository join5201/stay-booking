# stay-booking

호스트가 객실과 날짜별 재고를 올리고 게스트가 검색, 예약, 결제하는 숙박 예약 서비스입니다. 도메인 주도 설계(DDD)로 설계 문서를 쓰고 Spring Boot 백엔드와 Next.js 화면으로 구현했습니다. 핵심 문제는 아래 다섯 가지입니다.

- [동시 예약](#동시-예약): 마지막 객실 하나에 두 명이 동시에 예약해도 한 명만 성공합니다
- [같은 요청 재전송](#같은-요청-재전송): 응답을 못 받아 같은 요청을 다시 보내도 한 번만 처리합니다
- [결제 승인과 만료](#결제-승인과-만료): 결제 승인과 예약 만료가 겹쳐도 결과는 하나입니다
- [결제 이벤트 중복 수신](#결제-이벤트-중복-수신): 같은 결제 결과가 두 번 와도 승인은 한 번만 처리합니다
- [배포 중 끊김](#배포-중-끊김): 새 버전을 배포하는 동안에도 사이트가 끊기지 않습니다

검색은 캐시를 넣기 전에 느린 원인부터 찾았습니다. 검색 한 건의 쿼리를 5,201개에서 5개로, 동시 사용자 50명의 검색 p95를 9.97초에서 0.97초로 줄였습니다([PR 235](https://github.com/join5201/stay-booking/pull/235)).

## 기능

| 사용자 | 할 수 있는 일 |
|---|---|
| 누구나 | 숙소 검색, 빈 객실과 예상 금액과 할인 조회 |
| 게스트 | 예약과 조회, Mock 결제, 취소와 전액 환불 |
| 호스트 | 숙소와 객실 등록, 날짜별 재고와 요금 관리 |
| 운영자 | 자동 적용 할인(프로모션) 등록과 수정 |
| 시스템 | 결제 승인 시 확정, 시한 초과나 결제 3회 실패 시 만료 |

범위는 로컬 개발과 검증, EC2 한 대 배포까지입니다. 무중단 배포, 로그와 지표, 장애 알림은 운영 연습으로 붙였고 실서비스 운영은 하지 않습니다. 배포 구성은 [구조](#구조)에 있습니다.

로그인 대신 개발용 요청 헤더 `X-Dev-Actor-Id`로 사용자를 정하고, 결제는 실제 대행사 대신 모의(Mock) 결제를 씁니다.

아래는 예시 데이터를 넣고 찍은 게스트 결제 화면으로, 오션뷰 더블 객실을 10월 9일부터 2박 예약한 직후입니다. 예약하면 객실을 기본 10분 동안 잡아 두고(선점), 그 안에 결제가 승인돼야 확정됩니다. 할인은 운영자가 등록한 프로모션이 자동으로 붙은 것입니다.

![게스트 결제 화면](.github/readme/guest-pay.png)

오션뷰 더블의 호스트 재고 달력입니다. 10월 9일과 10일은 3실 중 1실이 위 예약으로 선점되고 1실이 판매되어 1실이 남았습니다.

![호스트 재고 달력](.github/readme/host-inventory.png)

## 구조

![배포 구성도](.github/readme/architecture.png)

배포 구성입니다. 메모리 2GB인 EC2 한 대(t4g.small)에 Nginx, Next.js, Spring Boot, MySQL과 로그와 지표 수집(Alloy, Loki, Prometheus, Grafana)을 Docker Compose로 올립니다. Next.js와 Spring Boot는 blue와 green 두 칸으로 두고, 배포 때 Nginx가 새 칸으로 넘깁니다. 장애는 서버 안 확인 스크립트와 CloudWatch가 메일로 알립니다. 모두 AWS의 같은 서버에서 돌고, 앱은 https로 공개해 main에 병합하면 자동으로 배포됩니다. Grafana는 밖에 열지 않고 SSM 터널로 봅니다. 아래는 PC에서 실행할 때의 구성입니다.

브라우저는 3000번 포트의 Next.js만 부르고, /api/v1 아래 요청은 Next.js가 8080번 포트의 백엔드로 넘깁니다. 백엔드는 Spring Boot 애플리케이션 하나이고 MySQL은 Docker 컨테이너로 3307번 포트에 띄웁니다.

설계에서 나눈 업무 영역(바운디드 컨텍스트)마다 패키지 하나를 둡니다. 숙소와 객실(catalog), 재고와 요금(inventory), 프로모션(promotion), 예약(booking), 결제(payment), 검색(search)이고 검색은 다른 영역의 데이터를 읽기만 합니다. 층 규칙은 [backend/README.md](backend/README.md)에 있습니다.

| 구분 | 기술 |
|---|---|
| 백엔드 | Java 21, Spring Boot 4.1, Gradle 9.7 |
| DB | MySQL 8.4 (Docker 컨테이너) |
| 프론트 | Next.js 16.3, React 19.2, TypeScript 5.9 |
| 화면과 데이터 | Tailwind CSS 4.3, TanStack Query 5 |
| 백엔드 테스트 | JUnit 6, 실제 MySQL 컨테이너 |
| 프론트 테스트 | Vitest, Testing Library, MSW, Playwright |
| 배포 | Docker Compose, Nginx, GitHub Actions, AWS(EC2, ECR, Systems Manager) |
| 관측과 알림 | Prometheus, Loki, Alloy, Grafana, CloudWatch, SNS |

## 핵심 문제를 푼 방법

### 동시 예약

- 문제: 마지막 객실 하나에 두 명이 동시에 예약하면 둘 다 남은 수량 1을 읽고 둘 다 성공할 수 있습니다.
- 방법: 예약할 날짜의 재고 행을 날짜 순서로 잠근 뒤(비관적 락, SELECT ... FOR UPDATE) 수량을 줄입니다. 늦게 온 요청은 남은 수량 0을 읽고 409 INVENTORY_UNAVAILABLE을 받습니다. 연박 중 하루라도 모자라면 어느 날짜도 잡지 않습니다.
- 확인: [BookingApiTest](backend/src/test/java/com/o2o/booking/api/BookingApiTest.java)의 K19로 시작하는 테스트에서 두 요청을 동시에 보내면 하나만 201을 받습니다. 잠금을 뺀 채 동시 요청을 60회 시험하면 60회 모두 초과 판매가 났고, 지금 방식은 60회 모두 1건만 성공했습니다([PR 253](https://github.com/join5201/stay-booking/pull/253)).

### 같은 요청 재전송

- 문제: 응답을 못 받은 클라이언트가 같은 예약 요청을 다시 보내면 예약이 두 번 생길 수 있습니다.
- 방법: 예약, 결제 요청, 취소는 요청마다 고유 키를 담는 Idempotency-Key 헤더를 필수로 받습니다. 같은 키로 같은 내용이 다시 오면 처리하지 않고 첫 응답을 돌려주고, 다른 내용이면 409 IDEMPOTENCY_KEY_REUSED로 거절합니다. 처리 중인 키도 내용을 먼저 비교해, 내용이 다르면 재시도를 안내하지 않고 바로 거절합니다.
- 확인: [BookingApiTest](backend/src/test/java/com/o2o/booking/api/BookingApiTest.java)의 K15로 시작하는 테스트에서 같은 키로 다시 보내면 같은 응답이 오고 재고 선점 수가 늘지 않습니다. K27로 시작하는 테스트에서 처리 중인 키에 다른 내용을 보내면 바로 거절됩니다.

### 결제 승인과 만료

- 문제: 예약은 재고를 잡은 뒤 정해진 시한 안에 결제가 승인돼야 확정됩니다. 승인 처리와 만료 처리가 같은 순간에 돌면 먼저 잠근 쪽에 따라 결과가 갈릴 수 있습니다.
- 방법: 승인 기록의 서버 시각이 만료 시각보다 앞이면 확정하고, 같거나 뒤면 승인액을 환불하고 만료합니다. 두 처리가 이 판정 하나를 같이 불러 순서와 관계없이 결과가 하나입니다.
- 확인: [BookingLockContentionTest](backend/src/test/java/com/o2o/booking/application/BookingLockContentionTest.java)에서 두 처리를 동시에 보내고 순서를 바꿔도 결과가 하나인지 봅니다.

### 결제 이벤트 중복 수신

- 문제: 같은 결제 결과 이벤트가 동시에 두 번 오면 승인 처리와 알림이 두 번 일어날 수 있습니다.
- 방법: 결제 행을 잠그고, 늦게 온 요청이 앞선 커밋을 읽도록 격리 수준을 READ COMMITTED로 맞췄습니다. 늦게 온 요청은 중복으로 응답합니다.
- 확인: [MockPaymentEventApiTest](backend/src/test/java/com/o2o/payment/api/MockPaymentEventApiTest.java)의 Y22로 시작하는 테스트에서 같은 이벤트 둘을 동시에 보내면 정상 처리 1건, 중복 응답 1건이고 승인 알림은 1회입니다.

### 배포 중 끊김

- 문제: 서버의 컨테이너를 그 자리에서 새 버전으로 바꾸면 앱이 다시 뜰 때까지 30초 가까이 502가 납니다. 새 버전이 뜨지 못하면 이전 버전으로 되돌릴 때까지 몇 분 동안 끊깁니다.
- 방법: 백엔드와 프론트를 blue와 green 두 칸으로 나눕니다. 비어 있는 칸에 새 버전을 띄워 정상인지 확인한 뒤 Nginx가 보내는 곳을 한 번에 넘깁니다. 옛 칸은 받던 요청이 끝나기를 최대 60초 기다렸다가 내립니다. 새 버전이 뜨지 못하면 넘기지 않고 지웁니다. 서버 메모리가 2GB라 두 칸은 배포하는 동안에만 함께 띄웁니다.
- 확인: 서버에서 칸을 두 번 넘기는 동안 브라우저로 계속 보낸 요청 414건과 585건이 모두 성공했습니다. PC에서 바로 죽는 이미지를 배포하면 넘기지 않고 되돌렸고 실패한 요청은 없었습니다([PR 263](https://github.com/join5201/stay-booking/pull/263)). HTTP/1.1 연결을 다시 쓰는 스크립트로는 468건 중 한 건이 실패했고, [장애 대응서](infra/runbook.md)에 원인과 대처를 적었습니다.

## 개발 방식

![개발 방식: 만든다, 기능 평가와 품질 평가, 정한다, 고친다](.github/readme/dev-flow.png)

Claude Code가 만들면, 만든 대화를 모르는 Codex 새 작업 둘이 기능과 품질을 따로 평가합니다. 사람이 반영할 것을 정하면 Claude Code가 고칩니다. 두 도구는 API로 이어져 있지 않아 파일 전달과 완료 확정도 사람이 합니다.

스크립트가 평가 전에는 산출물 형식을, 결정 뒤에는 지적마다 결정이 있고 거부한 지적에 이유가 있는지를 검사합니다. 백엔드는 기능 하나를 코드, 테스트, 검증까지 끝낸 뒤 다음 기능으로 넘어갔습니다.

예약 기능 평가에서는 처리 중인 멱등 키에 다른 내용이 오면 내용을 비교하기 전에 처리 중이라고 답하는 결함이 지적됐습니다. 내용을 먼저 비교해 바로 거절하도록 고치고 [BookingApiTest](backend/src/test/java/com/o2o/booking/api/BookingApiTest.java)의 K27로 시작하는 테스트로 고정했습니다.

양식, 평가 기준, 검사 스크립트, 작업 기록은 [harness/](harness/README.md)에 있습니다.

## 실행

준비물은 JDK 21, Docker(Compose 포함), Node.js 20.9 이상입니다.

```
# 백엔드. 저장소 루트에서
cp backend/env.example backend/.env
# backend/.env의 O2O_MYSQL_ROOT_PASSWORD, O2O_MYSQL_USER, O2O_MYSQL_PASSWORD를 원하는 값으로 채운 뒤
docker compose -f backend/docker-compose.yml up -d
cd backend
JAVA_HOME=<JDK 21 경로> ./gradlew bootRun

# 프론트. 다른 터미널에서 저장소 루트부터
cd frontend
npm install
npm run dev
```

`http://localhost:3000`을 엽니다. 새 DB에는 예시 데이터가 없으므로 화면 위 개발용 바에서 host_001을 골라 숙소, 객실 타입, 날짜별 재고와 요금을 등록한 뒤 guest_001로 바꿔 예약합니다.

Mock 결제의 기본값은 승인입니다. 실행이 실패할 때의 출력과 원인은 [backend/README.md](backend/README.md)의 실행 절에 있습니다.

## 테스트

| 대상과 명령 | 결과 |
|---|---|
| 백엔드<br>`./gradlew test` | 489건, 실패 0 |
| 프론트 단위<br>`npm run test` | 230건 통과 |
| 프론트 검사<br>`npm run typecheck`<br>`npm run lint`<br>`npm run build` | 오류 0 |
| E2E<br>`npm run test:e2e` | 6건 통과 |

모두 2026-12-14에 [fe89abb](https://github.com/join5201/stay-booking/commit/fe89abb)에서 측정한 값입니다. 백엔드 테스트는 bootRun과 같은 DB의 스키마를 지우고 다시 만들기 때문에 띄워 둔 앱의 데이터도 지워집니다. E2E 조건은 [frontend/README.md](frontend/README.md#2-실행)에 있습니다.

## 단계별 문서

| 단계와 문서 | 내용 |
|---|---|
| 기획<br>[DDD 설계 진행 계획](document/01-o2o-ddd-plan.md) | 설계 전제와 9단계 진행 계획 |
| 기획<br>[기능 목록](document/02-o2o-feature-list.md) | 기능 목록과 시스템이 보장할 요구사항 |
| 설계<br>[설계 요약](document/06-6-o2o-design-digest.md) | 영역 경계, 애그리거트, 책임, 계약의 요약 |
| 설계<br>[API 명세](document/11-o2o-api-spec.md) | 서비스 API 32개와 Mock 결제 결과를 넣는 로컬 API 1개 |
| 설계<br>[애그리거트 검토](document/06-3-o2o-aggregates-blind-review.md), [계약 검토](document/06-5-o2o-contracts-blind-review.md) | 작성 대화를 모르는 서브에이전트가 애그리거트와 계약을 검토한 기록 |
| 설계<br>[document/](document/README.md) | 설계 문서 전체와 검토 기록. [이벤트 스토밍](document/03-o2o-event-storming.md), [용어 사전](document/05-3-o2o-glossary.md) 포함 |
| 구현<br>[backend/](backend/README.md) | 백엔드 실행, 패키지 구조, 기능별 진행 |
| 구현<br>[frontend/](frontend/README.md) | 화면 구성, 실행, E2E 조건 |
| 검증<br>[테스트](#테스트), [CI](.github/workflows/ci.yml) | 테스트 명령과 결과. CI는 PR과 main에서 백엔드 테스트와 하네스 검사를 돌립니다 |
| 검증<br>[harness/](harness/README.md) | AI 개발 절차와 Codex 블라인드 평가의 양식, 평가 기준, 검사 스크립트 |
| 검증<br>[PR 235](https://github.com/join5201/stay-booking/pull/235) | 검색 한 건의 쿼리 5,201개를 5개로, 로컬 50명 부하의 검색 p95 9.97초를 0.97초로 |
| 검증<br>[PR 253](https://github.com/join5201/stay-booking/pull/253) | 마지막 객실 동시 선점. 잠금이 없으면 60회 모두 초과 판매, 지금 방식은 60회 모두 1건만 성공 |
| 배포<br>[서버 구성](compose.server.yaml), [infra](infra/), [PR 256](https://github.com/join5201/stay-booking/pull/256) | EC2 한 대에 https 첫 배포. Nginx, 인증서 자동 갱신 |
| 배포<br>[데모 데이터](infra/demo/) | 숙소 셋, 할인, 확정 예약 둘을 앱 API로 넣고 매일 새벽 4시에 처음 상태로 되돌립니다 |
| 배포<br>[자동 배포](.github/workflows/deploy.yml), [deploy.sh](infra/deploy.sh) | main의 CI가 통과하면 GitHub Actions가 이미지를 굽고 서버를 그 커밋의 판으로 바꿉니다. 백엔드와 프론트를 blue와 green 두 칸으로 두고, 꺼진 칸에 새 판을 띄워 healthy가 되면 Nginx를 한 번에 넘깁니다. 새 판이 healthy가 아니면 넘기지 않아 사이트는 끊기지 않습니다. AWS 키 없이 OIDC로 들어갑니다 |
| 배포<br>[관측 설정](infra/observability/), [서버 덮개](infra/observability/compose.server.yaml) | 지표, 대시보드, 경보 규칙 6개. 서버에서도 앱 옆에 띄워 로그와 지표를 7일 보관합니다. 로그 수집은 도커 소켓 대신 읽기 전용 프록시로 컨테이너를 찾습니다 |
| 배포<br>[알림](infra/alert/check.sh), [장애 대응서](infra/runbook.md) | 서버 안을 1분마다 보고 장애와 회복을 메일로 알립니다. 서버가 죽거나 확인 스크립트가 멈추면 CloudWatch 경보가, 비용은 월 예산 경보가 알립니다 |

최초 작성: 2026-09-08

최종 갱신: 2026-12-15
