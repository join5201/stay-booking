#!/bin/sh
# gen-data.mjs가 만든 CSV를 로컬 MySQL 컨테이너에 넣는다
# 백엔드를 한 번 띄워 표가 만들어진 뒤에 돌린다. 넣을 표 가운데 하나라도 데이터가 있으면 넣지 않는다
# 중간에 실패하면 앞서 넣은 표는 남는다. 빈 DB를 새로 만들어 처음부터 넣는다
#
# 실행 예시 (저장소 루트에서. 컨테이너 이름과 DB 이름은 docker ps와 백엔드 설정을 본다)
#   sh backend/perf/load-data.sh tmp/perf-data o2o-mysql-1 o2o
#
# 실패 시 출력 예시
#   o2o 에 이미 데이터가 있다. 빈 DB에만 넣는다
#   ERROR 1146 (42S02): Table 'o2o.property' doesn't exist      백엔드를 먼저 띄워 표를 만든다
set -e
CSV="$1"; C="$2"; DB="$3"; export MSYS_NO_PATHCONV=1
[ -n "$DB" ] || { echo "인자: <CSV 폴더> <컨테이너> <DB>"; exit 1; }
# 비밀번호는 컨테이너 안의 값을 쓴다. 환경 변수나 파일 둘 중 있는 쪽이다
q() { docker exec -i "$C" sh -c 'MYSQL_PWD="${MYSQL_ROOT_PASSWORD:-$(cat "$MYSQL_ROOT_PASSWORD_FILE")}" mysql -uroot --default-character-set=utf8mb4 -N "$0"' "$DB"; }
TABLES="property room_type promotion promotion_region_code booking booking_price_day payment payment_attempt daily_inventory daily_rate"
sql="select 0"
for t in $TABLES; do sql="$sql + exists(select 1 from $t)"; done
filled=$(echo "$sql" | q)
[ "$filled" = 0 ] || { echo "$DB 에 이미 데이터가 있다. 빈 DB에만 넣는다"; exit 1; }
D=/var/lib/mysql-files/perf-data
docker exec "$C" mkdir -p $D
for t in $TABLES; do
  docker cp -q "$CSV/$t.csv" "$C:$D/$t.csv"
  cols=""
  [ $t = promotion ] && cols="(id,campaign_end_date,campaign_start_date,min_nights,stay_end_date,stay_start_date,created_at,discount_rate,@e,name,updated_at,version) set enabled=cast(@e as unsigned)"
  [ $t = booking_price_day ] && cols="(booking_id,stay_date,base_amount,discount_amount)"
  echo "load data infile '$D/$t.csv' into table $t character set utf8mb4 $cols; select '$t', row_count(); show warnings limit 3;" | q
done
# 실행 계획이 새 데이터의 통계를 보게 한다
echo 'analyze table property, room_type, promotion, promotion_region_code, booking, booking_price_day, payment, payment_attempt, daily_inventory, daily_rate;' | q > /dev/null
docker exec "$C" rm -r $D
