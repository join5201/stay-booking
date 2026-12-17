// 부하 시험용 데이터를 CSV로 만든다. DB에는 load-data.sh가 넣는다
// large는 숙소 1,000개(제주 400개), 예약 90,000건, 프로모션 100개, 지난 90일과 앞으로 90일의 재고와 요금이다. small은 그 10분의 1이다
// 숫자는 실제 이용 기록이 아니라 가정이다. 같은 인자면 항상 같은 데이터가 나온다
//
// 실행 예시 (저장소 루트에서. 날짜는 시험하는 날)
//   node backend/perf/gen-data.mjs large tmp/perf-data 2026-12-16
//
// 실패 시 출력 예시
//   Error: 인자: <small|large> <출력 폴더> <YYYY-MM-DD>      인자가 빠졌거나 날짜 모양이 다르다
import { mkdirSync, openSync, writeSync, closeSync, writeFileSync } from "node:fs";
import { createHash } from "node:crypto";
import { join } from "node:path";

const [size, out, today] = process.argv.slice(2);
const SIZES = {
  small: { properties: 100, host2: 10, guest2: 10, guests: 3000, promotions: 10, activePromotions: 3 },
  large: { properties: 1000, host2: 100, guest2: 100, guests: 30000, promotions: 100, activePromotions: 30 },
};
const C = SIZES[size];
if (!C || !out || !/^\d{4}-\d{2}-\d{2}$/.test(today ?? "")) throw new Error("인자: <small|large> <출력 폴더> <YYYY-MM-DD>");
mkdirSync(out, { recursive: true });

const PAST = 90, FUTURE = 90, ROOMS = 5, HOST1 = 5, GUEST1 = 5;
const DAY = 86400000;
const t0 = Date.parse(today + "T00:00:00Z");
const dateOf = (offset) => new Date(t0 + offset * DAY).toISOString().slice(0, 10);
const dowOf = (offset) => new Date(t0 + offset * DAY).getUTCDay();

// mulberry32. 시드는 크기마다 다르다
let s = size === "small" ? 20261215 : 20261216;
const rnd = () => {
  s = (s + 0x6d2b79f5) | 0;
  let t = Math.imul(s ^ (s >>> 15), 1 | s);
  t = (t + Math.imul(t ^ (t >>> 7), 61 | t)) ^ t;
  return ((t ^ (t >>> 14)) >>> 0) / 4294967296;
};
const int = (n) => Math.floor(rnd() * n);
const id = (prefix, ...key) => prefix + createHash("md5").update([size, prefix, ...key].join(":")).digest("hex");
const shuffle = (a) => { for (let i = a.length - 1; i > 0; i--) { const j = int(i + 1); [a[i], a[j]] = [a[j], a[i]]; } return a; };
// DB는 UTC로 적는다
const ts = (ms) => new Date(ms).toISOString().replace("T", " ").replace("Z", "000");
const bookingTime = (offset) => t0 - 9 * 3600000 + offset * DAY + 9 * 3600000 + int(12 * 3600) * 1000; // 서울 9시~21시

class Csv {
  constructor(name) { this.name = name; this.fd = openSync(join(out, name + ".csv"), "w"); this.buf = []; this.rows = 0; }
  add(...v) {
    this.buf.push(v.map((x) => (x === null ? "\\N" : x)).join("\t"));
    if (++this.rows % 5000 === 0) this.flush();
  }
  flush() { if (this.buf.length) writeSync(this.fd, this.buf.join("\n") + "\n"); this.buf = []; }
  close() { this.flush(); closeSync(this.fd); counts[this.name] = this.rows; }
}
const counts = {};
const base = ts(t0 - (PAST + 1) * DAY);

// 지역 비율은 2026-10-01 측정과 같다. 제주 40, 서울 20, 부산 15, 강원 10, 나머지 13개 지역 15
const OTHERS = ["DAEGU", "INCHEON", "GWANGJU", "DAEJEON", "ULSAN", "SEJONG", "GYEONGGI", "CHUNGBUK",
  "CHUNGNAM", "JEONBUK", "JEONNAM", "GYEONGBUK", "GYEONGNAM"];
const regions = [];
for (const [r, p] of [["JEJU", 0.4], ["SEOUL", 0.2], ["BUSAN", 0.15], ["GANGWON", 0.1]])
  for (let i = 0; i < Math.round(C.properties * p); i++) regions.push(r);
for (let i = 0; regions.length < C.properties; i++) regions.push(OTHERS[i % OTHERS.length]);
shuffle(regions);

// 호스트. host_001과 host_002만 API를 부를 수 있다. 나머지는 DB에만 있고 한 사람이 5개씩 갖는다
const hosts = [];
for (let i = 0; i < HOST1; i++) hosts.push("host_001");
for (let i = 0; i < C.host2; i++) hosts.push("host_002");
for (let i = 0; hosts.length < C.properties; i++) hosts.push("seed_host_" + String(Math.floor(i / 5) + 1).padStart(5, "0"));
shuffle(hosts);

const property = new Csv("property"), roomType = new Csv("room_type");
const props = [];
for (let p = 0; p < C.properties; p++) {
  const pid = id("prop_", p), rooms = [];
  property.add(pid, `${regions[p]} 측정로 ${p + 1}`, base, "성능 측정용 숙소", hosts[p], `측정 숙소 ${p + 1}`, regions[p], base, 0);
  for (const occ of [2, 3, 4]) {
    const rid = id("room_", p, occ);
    roomType.add(rid, base, `${occ}인 객실`, occ, `${occ}인실`, pid, base, 0);
    rooms.push({ id: rid, occ, sold: new Int8Array(PAST + FUTURE), version: new Int16Array(PAST + FUTURE) });
  }
  props.push({ id: pid, rooms });
}
property.close(); roomType.close();

const amountOf = (occ, offset) => ([5, 6].includes(dowOf(offset)) ? 150000 : 120000) + occ * 10000;

// 프로모션. 켜져 있고 기간 안인 것은 오늘 시작한다. 그래서 지난 예약에는 할인이 없다
// 나머지는 절반은 꺼 두고 절반은 30일 뒤에 시작한다
const promotion = new Csv("promotion"), promoRegion = new Csv("promotion_region_code");
const ALL = ["JEJU", "SEOUL", "BUSAN", "GANGWON", ...OTHERS];
for (let i = 0; i < C.promotions; i++) {
  const pid = id("promo_", i), active = i < C.activePromotions, off = !active && i % 2 === 0;
  const start = active || off ? 0 : 30;
  promotion.add(pid, dateOf(start + 60), dateOf(start), 1 + (i % 2), null, null, base, 5 + (i % 4) * 5, off ? 0 : 1, `측정 프로모션 ${i + 1}`, base, 0);
  const codes = [ALL[i % ALL.length], ALL[(i + 1) % ALL.length]];
  codes.forEach((code, pos) => promoRegion.add(pid, code, pos));
}
promotion.close(); promoRegion.close();

// 예약. 숙소마다 지난 90일 동안 하루 한 건
const total = C.properties * PAST;
const users = [];
for (let i = 0; i < GUEST1; i++) users.push("guest_001");
for (let i = 0; i < C.guest2; i++) users.push("guest_002");
while (users.length < total) users.push("seed_guest_" + String(int(C.guests) + 1).padStart(6, "0"));
shuffle(users);
const statuses = shuffle(Array.from({ length: total }, (_, i) => (i < total * 0.7 ? "CONFIRMED" : i < total * 0.9 ? "EXPIRED" : "CANCELED")));

const booking = new Csv("booking"), priceDay = new Csv("booking_price_day"), payment = new Csv("payment"), attempt = new Csv("payment_attempt");
let n = 0;
for (let d = -PAST; d < 0; d++) {
  for (const prop of props) {
    const status = statuses[n], user = users[n], created = bookingTime(d);
    let room, checkIn, nights;
    for (let tries = 0; ; tries++) {
      if (tries > 1000) throw new Error("빈 방을 못 찾음");
      room = prop.rooms[int(3)];
      nights = 1 + int(3);
      checkIn = d + 1 + int(30); // 예약 다음 날부터 30일 안. 취소는 체크인 전에만 된다
      let ok = true;
      for (let k = 0; k < nights; k++) if (room.sold[checkIn + k + PAST] >= ROOMS) ok = false;
      if (ok) break;
    }
    const bid = id("booking_", n), expires = created + 600000, paid = created + 120000;
    let sum = 0;
    for (let k = 0; k < nights; k++) {
      const amount = amountOf(room.occ, checkIn + k), at = checkIn + k + PAST;
      sum += amount;
      priceDay.add(bid, dateOf(checkIn + k), amount, 0);
      if (status === "CONFIRMED") room.sold[at]++;
      room.version[at] += status === "CANCELED" ? 3 : 2; // 선점, 확정 또는 반환, 취소 반환
    }
    const canceled = status === "CANCELED" ? paid + 3600000 : null;
    const expired = status === "EXPIRED" ? expires + 1000 : null;
    const confirmed = status === "EXPIRED" ? null : paid;
    const updated = canceled ?? expired ?? confirmed;
    booking.add(bid, canceled && ts(canceled), canceled ? "측정용 취소" : null, confirmed && ts(confirmed), ts(created),
      expired ? "TTL_EXPIRED" : null, expired && ts(expired), ts(expires), `seed-${n}`, dateOf(checkIn), dateOf(checkIn + nights),
      sum, "KRW", 0, null, null, null, sum, prop.id, room.id, status, ts(updated), room.occ, user, canceled ? 2 : 1);
    if (confirmed) {
      const payId = id("pay_", n);
      payment.add(payId, sum, "KRW", bid, ts(paid - 2000), ts(updated));
      attempt.add(id("attempt_", n), sum, "KRW", 1, ts(paid), null, "NORMAL", "APPROVE", id("seedpg_", n),
        canceled ? "BOOKING_CANCELED" : null, canceled && ts(canceled), ts(paid - 2000), canceled ? "REFUNDED" : "APPROVED", payId);
    }
    n++;
  }
}
booking.close(); priceDay.close(); payment.close(); attempt.close();

const inventory = new Csv("daily_inventory"), rate = new Csv("daily_rate");
for (const prop of props) for (const room of prop.rooms) for (let i = 0; i < PAST + FUTURE; i++) {
  const date = dateOf(i - PAST);
  inventory.add(id("inv_", room.id, i), base, 0, room.id, room.sold[i], date, ROOMS, base, room.version[i]);
  rate.add(id("rate_", room.id, i), base, amountOf(room.occ, i - PAST), "KRW", room.id, date, base, 0);
}
inventory.close(); rate.close();

const sample = props.find((_, i) => hosts[i] === "host_001");
writeFileSync(join(out, "ids.json"), JSON.stringify({ size, today, counts, propertyId: sample.id, roomTypeId: sample.rooms[0].id,
  promotionId: id("promo_", 0) }, null, 1));
console.log(JSON.stringify(counts));
