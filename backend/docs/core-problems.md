# 핵심 문제 상세

최초 작성: 2026-12-15
최종 갱신: 2026-12-16

루트 [README](../../README.md)의 핵심 문제를 어떻게 풀고 무엇으로 확인했는지, 문제를 마주친 순서대로 적습니다.

| 문제 | 만든 PR | 다시 확인하는 테스트 |
|---|---|---|
| [초과 판매](#1-마지막-객실의-초과-판매) | [127](https://github.com/join5201/stay-booking/pull/127), [253](https://github.com/join5201/stay-booking/pull/253) | BookingApiTest, LastRoomHoldRaceMeasurementTest |
| [같은 요청 재전송](#2-같은-요청-재전송) | [127](https://github.com/join5201/stay-booking/pull/127), [156](https://github.com/join5201/stay-booking/pull/156) | BookingApiTest |
| [결제 이벤트 중복 수신](#3-결제-이벤트-중복-수신) | [133](https://github.com/join5201/stay-booking/pull/133) | MockPaymentEventApiTest |
| [결제 승인과 만료](#4-결제-승인과-만료) | [138](https://github.com/join5201/stay-booking/pull/138) | BookingLockContentionTest |
| [느린 검색](#5-느린-검색) | [235](https://github.com/join5201/stay-booking/pull/235) | SearchApiTest |
| [배포 중 끊김](#6-배포-중-끊김) | [263](https://github.com/join5201/stay-booking/pull/263) | 서버에서 직접 확인 |

테스트는 MySQL 컨테이너를 띄우고 backend 폴더에서 돌립니다. 로컬 DB의 데이터가 지워집니다.

```
./gradlew test --tests com.o2o.inventory.infrastructure.LastRoomHoldRaceMeasurementTest
./gradlew test --tests com.o2o.search.api.SearchApiTest
```

## 1. 마지막 객실의 초과 판매

- 문제: 마지막 객실 하나에 두 명이 동시에 예약하면 둘 다 남은 수량 1을 읽고 둘 다 성공할 수 있습니다.
- 방법: 예약할 날짜의 재고 행을 날짜 순서로 잠근 뒤(비관적 락, SELECT ... FOR UPDATE) 수량을 줄입니다. 늦게 온 요청은 남은 수량 0을 읽고 409 INVENTORY_UNAVAILABLE을 받습니다. 연박 중 하루라도 모자라면 어느 날짜도 잡지 않습니다.
- 확인: [BookingApiTest](../src/test/java/com/o2o/booking/api/BookingApiTest.java)의 K19로 시작하는 테스트에서 두 요청을 동시에 보내면 하나만 201을 받습니다.

잠금이 없으면 무엇이 깨지는지는 [측정 테스트](../src/test/java/com/o2o/inventory/infrastructure/LastRoomHoldRaceMeasurementTest.java)로 쟀습니다. 예약 API 전체가 아니라 재고를 선점하는 부분만 잰 값입니다.

| 방식 | 동시 요청 | 30번 중 초과 판매 | 한 번에 성공한 요청 |
|---|---|---|---|
| 잠금 없음 | 2 | 30 | 2 |
| 지금 방식 | 2 | 0 | 1 |
| 잠금 없음 | 10 | 30 | 10 |
| 지금 방식 | 10 | 0 | 1 |

## 2. 같은 요청 재전송

- 문제: 응답을 못 받은 클라이언트가 같은 예약 요청을 다시 보내면 예약이 두 번 생길 수 있습니다.
- 방법: 예약, 결제 요청, 취소는 요청마다 고유 키를 담는 Idempotency-Key 헤더를 필수로 받습니다. 같은 키로 같은 내용이 다시 오면 다시 처리하지 않습니다. 첫 요청이 끝났으면 첫 응답을 돌려주고, 아직 처리 중이면 409 REQUEST_IN_PROGRESS를 보냅니다. 다른 내용이면 409 IDEMPOTENCY_KEY_REUSED로 거절합니다.
- 확인: [BookingApiTest](../src/test/java/com/o2o/booking/api/BookingApiTest.java)의 K15로 시작하는 테스트에서 같은 키로 다시 보내면 같은 응답이 오고 재고 선점 수가 늘지 않습니다.

처리 중인 키에 다른 내용이 오면 내용을 비교하기 전에 처리 중이라고 답하는 결함이 있었습니다. 예약 기능을 블라인드 평가할 때 나온 지적입니다. 내용을 먼저 비교해 바로 거절하도록 고치고 K27로 시작하는 테스트로 고정했습니다.

## 3. 결제 이벤트 중복 수신

- 문제: 같은 결제 결과 이벤트가 동시에 두 번 오면 승인 처리와 알림이 두 번 일어날 수 있습니다.
- 방법: 결제 행을 잠그고, 늦게 온 요청이 앞선 커밋을 읽도록 격리 수준을 READ COMMITTED로 맞췄습니다. 늦게 온 요청은 중복으로 응답합니다.
- 확인: [MockPaymentEventApiTest](../src/test/java/com/o2o/payment/api/MockPaymentEventApiTest.java)의 Y22로 시작하는 테스트에서 같은 이벤트 둘을 동시에 보내면 정상 처리 1건, 중복 응답 1건이고 승인 알림은 1회입니다.

## 4. 결제 승인과 만료

- 문제: 예약은 재고를 잡은 뒤 정해진 시한 안에 결제가 승인돼야 확정됩니다. 승인 처리와 만료 처리가 같은 순간에 돌면 먼저 잠근 쪽에 따라 결과가 갈릴 수 있습니다.
- 방법: 승인 기록의 서버 시각이 만료 시각보다 앞이면 확정하고, 같거나 뒤면 승인액을 환불하고 만료합니다. 승인 기록이 커밋돼 있으면 두 처리가 같은 시각으로 판정하므로 어느 쪽이 먼저 잠가도 결과가 같습니다.
- 확인: [BookingLockContentionTest](../src/test/java/com/o2o/booking/application/BookingLockContentionTest.java)에서 승인 기록을 먼저 커밋해 둔 뒤 두 처리를 동시에 보내고, 순서를 바꿔도 결과가 하나인지 봅니다.
- 한계: 만료 처리가 아직 커밋되지 않은 승인 기록은 보지 못합니다. 이때는 승인 시각이 시한 안이어도 예약이 만료되고, 뒤이어 온 승인은 환불합니다. 만료가 먼저 커밋되면 만료로 끝낸다는 [요구사항](../../document/02-o2o-feature-list.md)과 같은 동작입니다.

## 5. 느린 검색

- 문제: 숙소마다 쿼리를 13개씩 보내, 숙소가 400개인 지역의 검색 한 건에 쿼리 5,201개가 나갔습니다.
- 방법: 캐시를 넣기 전에 원인부터 찾았습니다. 숙소, 객실 타입, 재고, 요금, 프로모션을 표마다 한 번씩만 읽게 바꿨습니다.
- 확인: [SearchApiTest](../src/test/java/com/o2o/search/api/SearchApiTest.java)가 숙소가 1개인 지역과 3개인 지역에서 쿼리가 똑같이 5개인지 봅니다.

검색이 일정한 간격으로 계속 들어올 때를 k6로 쟀습니다.

| 1초에 보낸 검색 | 코드 | p95 | 실패 |
|---|---|---|---|
| 5건 | 수정 전 | 36.08초 | 230건 중 49건 |
| 5건 | 지금 | 0.30초 | 없음 |
| 20건 | 지금 | 0.25초, 0.30초 | 없음 |

- 데이터: 숙소 1,000개, 객실 타입 3,000개, 예약 9만 건을 넣었습니다. 검색하는 지역의 숙소는 400개입니다.
- 조건: 로컬 PC에서 MySQL 버퍼 풀과 백엔드 힙을 512MB씩 주었습니다. 예열한 뒤 60초씩, 5건은 한 번, 20건은 두 번 쟀습니다.
- 수정 전 코드는 요청이 밀려 61건을 보내지도 못했습니다. 그래서 20건은 재지 않았습니다.
- 버퍼 풀이 기본값 128MB이면 지금 코드도 한 명이 검색할 때 p95가 1초를 넘습니다. 필요한 데이터를 매번 디스크에서 다시 읽기 때문입니다.
- 지금 코드에는 쿼리를 줄인 뒤 추가한 검색 인덱스([PR 245](https://github.com/join5201/stay-booking/pull/245))도 들어 있습니다.
- PR 235에 적힌 9.97초와 0.97초는 조회 다섯 가지를 섞어 동시에 50개씩 보낸 이전 측정입니다.

다시 재는 방법은 [search-load.k6.js](../perf/search-load.k6.js) 맨 위에 있습니다.

## 6. 배포 중 끊김

- 문제: 서버의 컨테이너를 그 자리에서 새 버전으로 바꾸면 앱이 다시 뜰 때까지 30초 가까이 502가 납니다. 새 버전이 뜨지 못하면 이전 버전으로 되돌릴 때까지 몇 분 동안 끊깁니다.
- 방법: 백엔드와 프론트를 blue와 green 두 칸으로 나눕니다. 비어 있는 칸에 새 버전을 띄워 정상인지 확인한 뒤 Nginx가 보내는 곳을 한 번에 넘깁니다. 옛 칸은 받던 요청이 끝나기를 최대 60초 기다렸다가 내립니다. 새 버전이 뜨지 못하면 넘기지 않고 지웁니다. 서버 메모리가 2GB라 두 칸은 배포하는 동안에만 함께 띄웁니다.
- 확인: 서버에서 칸을 두 번 넘기는 동안 브라우저로 계속 보낸 요청 414건과 585건이 모두 성공했습니다. PC에서 바로 죽는 이미지를 배포하면 넘기지 않고 되돌렸고 실패한 요청은 없었습니다.
- 한계: HTTP/1.1 연결을 다시 쓰는 스크립트로는 468건 중 한 건이 실패했습니다. 원인과 대처는 [장애 대응서](../../infra/runbook.md)에 있습니다.
