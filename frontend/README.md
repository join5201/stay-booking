# frontend

최초 작성: 2026-09-15
최종 갱신: 2026-12-22 (화면 목록 추가, 폴더 표를 지금 파일로. 앞의 이력은 git log)

O2O 숙박 예약 서비스의 화면이다. 게스트, 호스트, 운영자 화면이 한 앱에 있고, 로그인 대신 화면 위 개발용 바에서 역할을 바꾼다. 화면마다 부르는 API는 [작업 계약](../harness/tasks/task-S9-frontend.md) 2절에 있다.

## 1. 구성

| 항목 | 값 |
|---|---|
| 틀 | Next.js App Router, TypeScript, Tailwind 4(토큰은 app/globals.css의 @theme), TanStack Query |
| 역할 경로 | proxy.ts(Next 16의 middleware 이름)가 쿠키 dev_actor의 역할과 /host, /operator, /bookings 앞부분이 어긋나면 역할 첫 화면으로 보낸다 |
| 개발용 쿠키 | dev_actor와 dev_mock_mode. layout이 요청 쿠키를 읽어 첫 그림부터 맞고, 개발용 바가 바꾸면 쿠키를 다시 쓴다 |
| 백엔드 연결 | next.config.ts의 rewrites가 /api/v1 아래 요청을 BACKEND_URL로 넘긴다. 백엔드에 CORS 설정이 없어 같은 출처로 부른다 |
| 환경변수 | BACKEND_URL 하나. env.example을 .env.local로 복사한다. 비어 있으면 http://localhost:8080 |
| 테스트 | 컴포넌트와 훅은 Vitest와 MSW, E2E는 Playwright(백엔드와 DB가 떠 있을 때만) |

## 2. 실행

| 명령 | 하는 일 |
|---|---|
| npm install | 의존성 설치. 판은 package-lock.json이 고정한다 |
| npm run dev | 개발 서버. 백엔드는 backend/README.md 3절대로 먼저 띄운다 |
| npm run typecheck | 라우트 타입 생성 뒤 tsc. 오류 0이어야 한다 |
| npm run lint | eslint. 오류 0이어야 한다 |
| npm run build | 프로덕션 빌드. 실패 0이어야 한다 |
| npm run test | Vitest(jsdom) 단위와 컴포넌트와 훅 테스트. 설정은 vitest.config.mts |
| npm run test:e2e | Playwright E2E 여섯(예약 성공, 결제 실패로 만료, 늦게 온 결제 결과, 시간 만료, 취소와 환불, 동시 수정 충돌). 백엔드가 o2o_web_test DB와 hold-ttl 20초로, 프론트가 next start 3000으로 떠 있어야 한다. 주소는 E2E_BASE_URL(기본 3000)과 E2E_BACKEND_URL(기본 8080). 시험 코드는 rewrites를 지나 백엔드를 부르고 INTERNAL-01만 백엔드 주소로 직접 부른다(e2e/support.ts 머리) |

## 3. 화면 (2026-12-22)

| 역할 | 경로 | 화면 |
|---|---|---|
| 게스트 | / | 숙소 검색 |
| 게스트 | /properties/[propertyId], /room-types/[roomTypeId] | 숙소와 객실 상세 |
| 게스트 | /room-types/[roomTypeId]/book | 예약하기 |
| 게스트 | /bookings, /bookings/[bookingId] | 내 예약 목록과 상세 |
| 게스트 | /bookings/[bookingId]/pay | 결제 |
| 호스트 | /host/properties, /host/properties/new | 내 숙소 목록과 등록 |
| 호스트 | /host/properties/[propertyId]/edit | 숙소 수정 |
| 호스트 | /host/properties/[propertyId]/room-types | 객실 타입 관리 |
| 호스트 | /host/room-types/[roomTypeId]/inventories | 날짜별 재고 |
| 호스트 | /host/room-types/[roomTypeId]/rates | 날짜별 요금 |
| 운영자 | /operator/promotions, /operator/promotions/new | 할인 목록과 등록 |
| 운영자 | /operator/promotions/[promotionId]/edit | 할인 수정 |

## 4. 폴더 (2026-12-22)

| 경로 | 무엇 |
|---|---|
| app/ | 화면 경로와 layout. providers.tsx가 QueryClient를 준다 |
| components/ | 공통 컴포넌트. AppShell이 개발용 바, 역할 탭, 본문 틀을 그린다. 역할별 컴포넌트는 guest/, host/, operator/에 둔다 |
| lib/api/ | client.ts(요청 함수), hooks/(TanStack Query 훅), types.ts(응답 타입), server-clock.ts(서버 시각 맞춤) |
| lib/ | 날짜와 서울 시각, 지역 코드, 쿠키, 역할별 경로, 오류 문구, 폼 검사 |
| e2e/ | Playwright 시험 여섯 |
| proxy.ts | 역할에 맞지 않는 경로를 역할 첫 화면으로 보낸다 |
