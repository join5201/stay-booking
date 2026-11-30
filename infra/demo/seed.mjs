// 데모 데이터를 앱 API로 넣는다 (이슈 250 다섯째 줄)
// 날짜는 실행한 날(서울 시각) 기준이라 매일 초기화해도 예약 가능한 날이 앞으로 열려 있다.
// 숙소 셋(제주, 서울, 부산), 프로모션 하나, 결제까지 끝난 예약 둘을 만든다.
// 빈 DB에서 돌린다. 두 번 돌리면 같은 숙소가 하나 더 생긴다. 처음 상태로는 reset.sh가 되돌린다.
//
// 실행 예시 (저장소 루트에서. 백엔드와 같은 docker 망의 node 컨테이너로 돌린다)
//   docker compose run --rm --no-deps -T -v ./infra/demo:/demo --entrypoint node frontend /demo/seed.mjs http://backend:8080
//   node infra/demo/seed.mjs http://localhost:8080      PC에서 백엔드 포트가 열려 있을 때
//
// 실패 시 출력 예시
//   POST /promotions 400 {"code":"INVALID_REQUEST",...}     요청 하나가 거절되면 그 줄을 찍고 종료 코드 1
//   fetch failed                                             백엔드가 아직 안 떴다. 주소와 healthy를 본다
import { randomUUID } from "node:crypto";

const BASE = (process.argv[2] ?? "http://localhost:8080") + "/api/v1";
const HOST = "host_001";
const OPERATOR = "operator_001";
const DAYS_OPEN = 60;

async function call(actor, method, path, body, { idem = false } = {}) {
  const headers = { "Content-Type": "application/json", "X-Dev-Actor-Id": actor };
  if (idem) headers["Idempotency-Key"] = "demo-" + randomUUID();
  const res = await fetch(BASE + path, { method, headers, body: body ? JSON.stringify(body) : undefined });
  const text = await res.text();
  if (!res.ok) {
    console.error(`${method} ${path} ${res.status} ${text}`);
    process.exit(1);
  }
  return text ? JSON.parse(text) : null;
}

// 서울 날짜 문자열. 서버 시계는 UTC라 9시간을 더해 날짜를 자른다
const seoulToday = new Date(Date.now() + 9 * 3600 * 1000).toISOString().slice(0, 10);
const plus = (date, n) => {
  const d = new Date(date + "T00:00:00Z");
  d.setUTCDate(d.getUTCDate() + n);
  return d.toISOString().slice(0, 10);
};
const today = seoulToday;
const until = plus(today, DAYS_OPEN);

const STAYS = [
  {
    property: { name: "제주 바다 스테이", regionCode: "JEJU", address: "제주특별자치도 제주시 예시로 1", description: "바다가 보이는 예시 숙소" },
    roomType: { name: "오션뷰 더블", maxOccupancy: 2, description: "2인 객실" },
    count: 3, weekday: 120000, weekend: 150000,
  },
  {
    property: { name: "서울 도심 스테이", regionCode: "SEOUL", address: "서울특별시 중구 예시로 2", description: "지하철역 가까운 예시 숙소" },
    roomType: { name: "스탠다드 트윈", maxOccupancy: 2, description: "2인 객실" },
    count: 5, weekday: 90000, weekend: 110000,
  },
  {
    property: { name: "부산 해운대 스테이", regionCode: "BUSAN", address: "부산광역시 해운대구 예시로 3", description: "해변 앞 예시 숙소" },
    roomType: { name: "패밀리 스위트", maxOccupancy: 4, description: "4인 객실" },
    count: 2, weekday: 140000, weekend: 170000,
  },
];

const promotion = await call(OPERATOR, "POST", "/promotions", {
  name: "제주 연박 할인",
  discountRate: 10,
  campaignStartDate: today,
  campaignEndDate: until,
  stayStartDate: today,
  stayEndDate: until,
  minNights: 2,
  regionCodes: ["JEJU"],
  enabled: true,
});

const made = [];
for (const s of STAYS) {
  const property = await call(HOST, "POST", "/properties", s.property);
  const roomType = await call(HOST, "POST", `/properties/${property.id}/room-types`, s.roomType);
  await call(HOST, "POST", `/room-types/${roomType.id}/inventories/bulk`, { from: today, to: until, totalCount: s.count });
  for (let i = 0; i < DAYS_OPEN; i++) {
    const date = plus(today, i);
    const dow = new Date(date + "T00:00:00Z").getUTCDay();
    const amount = dow === 5 || dow === 6 ? s.weekend : s.weekday;
    await call(HOST, "POST", `/room-types/${roomType.id}/rates`, { date, amount, currency: "KRW" });
  }
  made.push({ name: s.property.name, propertyId: property.id, roomTypeId: roomType.id });
}

// 예약 둘을 결제까지 끝내 확정으로 둔다. 결제 전 선점은 10분 뒤 만료돼 데모에 남지 않는다
async function bookAndPay(actor, roomTypeId, checkIn, nights) {
  const stay = { checkIn, checkOut: plus(checkIn, nights), guestCount: 2 };
  const qs = new URLSearchParams({ ...stay, guestCount: String(stay.guestCount) }).toString();
  const quote = await call(actor, "GET", `/room-types/${roomTypeId}/price-quote?${qs}`);
  const booking = await call(actor, "POST", "/bookings",
    { roomTypeId, ...stay, expectedTotalAmount: quote.price.totalAmount, currency: "KRW" }, { idem: true });
  await call(actor, "POST", `/bookings/${booking.id}/payment-attempts`, { mockMode: "APPROVE" }, { idem: true });
  let status = "";
  for (let i = 0; i < 20 && status !== "CONFIRMED"; i++) {
    status = (await call(actor, "GET", `/bookings/${booking.id}`)).status;
    if (status !== "CONFIRMED") await new Promise((r) => setTimeout(r, 500));
  }
  return { actor, bookingId: booking.id, ...stay, status };
}

const bookings = [
  await bookAndPay("guest_001", made[0].roomTypeId, plus(today, 7), 2),
  await bookAndPay("guest_002", made[1].roomTypeId, plus(today, 14), 1),
];

console.log(JSON.stringify({ today, until, promotionId: promotion.id, stays: made, bookings }, null, 2));
if (bookings.some((b) => b.status !== "CONFIRMED")) {
  console.error("예약이 확정까지 가지 않았다");
  process.exit(1);
}
