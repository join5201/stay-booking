# stay-booking

호스트가 올린 객실을 게스트가 검색하고 예약하고 결제하는 숙박 예약 서비스입니다. Spring Boot 백엔드와 Next.js 화면으로 구현했습니다.

**요청이 동시에 몰리거나 두 번 와도 예약과 재고가 어긋나지 않게 하는 데 집중했습니다.**

| 게스트 결제 | 호스트 재고 달력 |
|---|---|
| ![게스트 결제 화면](.github/readme/guest-pay.png) | ![호스트 재고 달력](.github/readme/host-inventory.png) |

## 핵심 문제

### 마지막 객실의 초과 판매

- 문제: 두 명이 동시에 예약하면 둘 다 남은 1실을 보고 성공합니다.
- 해결: 예약할 날짜의 재고를 잠근 뒤 수량을 줄이고, 늦게 온 요청은 거절합니다.
- 결과: **초과 판매 60번 중 60번 → 0번** ([PR 253](https://github.com/join5201/stay-booking/pull/253), 재고를 잡는 코드만 잠금 유무로 비교)

### 겹치는 결제와 예약

| 상황 | 결과 |
|---|---|
| 같은 키로 예약 요청을 다시 보냄 | 한 번만 처리하고, 처리가 끝났으면 첫 응답을 돌려줍니다 |
| 같은 결제 결과가 두 번 옴 | 승인은 한 번만 처리합니다 |
| 결제 승인과 예약 만료가 겹침 | 예약을 확정하거나, 만료하고 환불합니다 |

### 느린 검색

- 문제: 숙소마다 쿼리를 따로 보내 검색 한 건에 5,201개가 나갔습니다.
- 해결: 캐시를 넣기 전에 원인부터 찾아, 표마다 한 번씩만 읽게 했습니다.
- 결과: **쿼리 5,201개 → 5개, p95 36.1초 → 0.3초** ([PR 235](https://github.com/join5201/stay-booking/pull/235), 로컬에서 1초에 검색 5건, [측정 조건과 결과](backend/docs/core-problems.md#5-느린-검색))

### 배포 중 끊김

- 문제: 배포할 때마다 30초 가까이 502가 났습니다.
- 해결: 새 버전을 옆에 띄워 정상인지 확인한 뒤 Nginx를 한 번에 넘깁니다(블루 그린).
- 결과: **배포 두 번 동안 브라우저 요청 999건 중 실패 0건** ([PR 263](https://github.com/join5201/stay-booking/pull/263))

푼 방법과 확인한 테스트는 [핵심 문제 상세](backend/docs/core-problems.md)에 있습니다.

## 기능

| 사용자 | 할 수 있는 일 |
|---|---|
| 게스트 | 숙소 검색, 예약, 결제, 취소와 환불 |
| 호스트 | 숙소와 객실 등록, 날짜별 재고와 요금 관리 |
| 운영자 | 자동 적용 할인 등록 |

로그인은 개발용 헤더로, 결제는 모의 결제로 대신합니다.

## 구조

![배포 구성도](.github/readme/architecture.png)

EC2 한 대에 모두 띄우고, main에 병합하면 자동으로 배포합니다.

| 구분 | 기술 |
|---|---|
| 백엔드 | Java 21, Spring Boot 4.1, MySQL 8.4 |
| 프론트 | Next.js 16.3, React 19.2, TypeScript 5.9 |
| 배포 | Docker Compose, Nginx, GitHub Actions, AWS |
| 관측 | Prometheus, Loki, Grafana, CloudWatch |

## 개발 방식

Claude Code가 만들고, 만든 대화를 모르는 Codex가 기능과 품질을 따로 평가합니다. **무엇을 고칠지와 언제 끝낼지는 사람이 정합니다.** 평가 기준과 기록은 [harness/](harness/README.md)에 있습니다.

## 실행

JDK 21, Docker, Node.js 20.9 이상이 필요합니다.

```
# 백엔드
cp backend/env.example backend/.env   # DB 계정 이름 한 칸과 비밀번호 두 칸을 채웁니다
docker compose -f backend/docker-compose.yml up -d
cd backend && JAVA_HOME=<JDK 21 경로> ./gradlew bootRun

# 프론트. 다른 터미널에서
cd frontend && npm install && npm run dev
```

`http://localhost:3000`을 열고, 화면 위 개발용 바에서 호스트로 바꿔 숙소부터 등록합니다. 실행이 안 될 때는 [backend/README.md](backend/README.md)를 봅니다.

테스트는 백엔드 489건, 프론트 230건, E2E 6건이 모두 통과합니다(2026-12-14). `./gradlew test`는 로컬 DB의 데이터를 지웁니다.

## 문서

- 기획: [기획서](document/00-o2o-product-plan.md), [기능 목록](document/02-o2o-feature-list.md)
- 설계: [진행 계획](document/01-o2o-ddd-plan.md), [설계 요약](document/06-6-o2o-design-digest.md), [이벤트 스토밍](document/03-o2o-event-storming.md), [API 명세](document/11-o2o-api-spec.md), [전체 목록](document/README.md)
- 구현: [backend/](backend/README.md), [frontend/](frontend/README.md)
- 검증: [핵심 문제 상세](backend/docs/core-problems.md), [CI](.github/workflows/ci.yml), [harness/](harness/README.md)
- 배포: [서버 구성](compose.server.yaml), [배포 워크플로](.github/workflows/deploy.yml), [배포 스크립트](infra/deploy.sh)
- 운영: [관측 설정](infra/observability/), [알림 스크립트](infra/alert/check.sh), [장애 대응서](infra/runbook.md)

최초 작성: 2026-09-08

최종 갱신: 2026-12-16
