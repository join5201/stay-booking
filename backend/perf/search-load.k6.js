// 숙소가 가장 많은 제주(400개)의 검색에 부하를 건다. 날짜(1박에서 3박)와 인원은 매번 무작위로 고른다
// 기본은 응답을 기다리지 않고 1초에 정해진 수만큼 보낸다. 서버가 느려져도 보내는 양이 같아 전후를 비교할 수 있다
//
// 실행 예시 (저장소 루트에서. gen-data.mjs와 load-data.sh로 데이터를 먼저 넣는다)
//   docker run --rm --add-host=host.docker.internal:host-gateway -v "${PWD}/backend/perf:/work" -w /work grafana/k6 run search-load.k6.js
//   리눅스에서 연결이 안 되면 --add-host 자리에 --network host -e BASE_URL=http://localhost:8080 을 쓴다
//   grafana/k6 앞에 더할 수 있는 값
//     -e RATE=10                                           1초에 보낼 검색 수. 기본 5
//     -e VUS=1                                             RATE 대신 정해진 사람 수가 응답을 받으며 이어서 검색한다
//     -e MIXED=1                                           검색 뒤에 숙소, 객실, 가용 여부, 가격도 차례로 부른다
//     -e BASE_URL=http://host.docker.internal:8090         다른 포트
// 문서의 값은 MySQL 버퍼 풀 512MB(set global innodb_buffer_pool_size=536870912)에서 한 번 돌려 예열한 뒤 쟀다. 기본값 128MB에서는 느리다
// 볼 줄: http_req_duration { api:search }의 p(95), dropped_iterations(밀려서 보내지 못한 요청. 없으면 줄이 안 나온다)
//
// 실패 시 출력 예시
//   로컬 주소에만 부하를 건다: https://example.com       로컬이 아니면 멈춘다
//   제주 검색 결과가 없다. 데이터를 오늘 날짜로 다시 넣는다
//   http_req_failed ... ✗ 'rate<0.01'                   실패가 1%를 넘었다. 종료 코드 99
import http from "k6/http";
import { check } from "k6";

const origin = __ENV.BASE_URL || "http://host.docker.internal:8080";
if (!/^http:\/\/(localhost|127\.0\.0\.1|host\.docker\.internal)(:\d+)?$/.test(origin)) {
  throw new Error(`로컬 주소에만 부하를 건다: ${origin}`);
}
const BASE = `${origin}/api/v1`;
const duration = __ENV.DURATION || "60s";
const APIS = __ENV.MIXED ? ["search", "property", "roomTypes", "availability", "priceQuote"] : ["search"];

const thresholds = { http_req_failed: ["rate<0.01"], checks: ["rate>0.99"] }; // checks는 200이 아닌 응답도 실패로 센다
// k6는 기준이 걸린 태그만 요약에 따로 보여 준다. 값은 합격선이 아니라 API별 줄을 띄우려고 넉넉히 둔다
for (const api of APIS) thresholds[`http_req_duration{api:${api}}`] = ["p(95)<100000"];

export const options = {
  scenarios: {
    load: __ENV.VUS
      ? { executor: "constant-vus", vus: Number(__ENV.VUS), duration }
      : { executor: "constant-arrival-rate", rate: Number(__ENV.RATE || 5), timeUnit: "1s", duration, preAllocatedVUs: 100, maxVUs: 100 },
  },
  summaryTrendStats: ["avg", "med", "p(95)", "p(99)", "max", "count"],
  thresholds,
  maxRedirects: 0, // 로컬 서버가 다른 주소로 넘겨도 따라가지 않는다
};

const DAY = 86400000;
const random = (n) => Math.floor(Math.random() * n);
const isoDate = (ms) => new Date(ms).toISOString().slice(0, 10);
const tomorrow = (Math.floor((Date.now() + 9 * 3600000) / DAY) + 1) * DAY; // 서울 날짜 기준

function stay(guestCount) {
  const checkIn = tomorrow + random(80) * DAY; // 데이터는 앞으로 90일치다
  return `checkIn=${isoDate(checkIn)}&checkOut=${isoDate(checkIn + (1 + random(3)) * DAY)}&guestCount=${guestCount}`;
}

export function setup() {
  // 데이터가 없거나 날짜가 지나도 검색은 빈 목록으로 200을 준다. 빈 검색을 재지 않게 먼저 본다
  const res = http.get(`${BASE}/search/properties?regionCode=JEJU&checkIn=${isoDate(tomorrow + 80 * DAY)}&checkOut=${isoDate(tomorrow + 81 * DAY)}&guestCount=2`);
  if (res.status !== 200 || res.json("items").length === 0) throw new Error("제주 검색 결과가 없다. 데이터를 오늘 날짜로 다시 넣는다");
  if (!__ENV.MIXED) return [];
  return res.json("items").flatMap((p) => http.get(`${BASE}/properties/${p.property.id}/room-types`).json("items"));
}

export default function (rooms) {
  const get = (api, path) => check(http.get(BASE + path, { tags: { api } }), { [`${api} 200`]: (r) => r.status === 200 });
  get("search", `/search/properties?regionCode=JEJU&${stay(2 + random(3))}`);
  if (!__ENV.MIXED) return;
  const room = rooms[random(rooms.length)];
  const query = stay(room.maxOccupancy);
  get("property", `/properties/${room.propertyId}`);
  get("roomTypes", `/properties/${room.propertyId}/room-types`);
  get("availability", `/room-types/${room.id}/availability?${query}`);
  get("priceQuote", `/room-types/${room.id}/price-quote?${query}`);
}
