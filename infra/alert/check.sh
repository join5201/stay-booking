#!/bin/sh
# 서버 안 상태를 1분마다 보고 나빠지면 SNS 주제 o2o-alerts로 메일을 보낸다 (이슈 250 여덟째 줄)
# 서버가 통째로 죽는 것은 CloudWatch 경보 o2o-server-down이 바깥에서 본다. 이 스크립트는 서버가 살아 있을 때
# 앱, DB, 메모리, Prometheus 경보를 본다. 보는 것(키의 앞부분이 범주):
#   docker       도커 데몬이 응답하지 않음. 이때는 도커에 기대는 container와 prom을 건너뛴다(메일 폭탄 방지)
#   compose      서비스 목록을 못 읽음. 이때는 container를 건너뛴다
#   container-*  서비스마다 running이 아니거나 unhealthy (백엔드 healthy에는 DB 연결이 들어 있다).
#                container-nginx-temp는 앞문 교체(infra/replace-nginx.sh)가 중간에 끊겨 임시 Nginx가 남은 것
#   memory-*     available이 O2O_ALERT_MIN_AVAIL_MIB 미만, 스왑 사용이 O2O_ALERT_MAX_SWAP_MIB 초과
#   prom-*       Prometheus에서 firing인 경보 이름마다. 라벨이 달라 여럿이어도 한 줄
#   job-*        새벽 데모 초기화 로그의 마지막 줄이 "<시각> 끝"이 아니거나 그 시각이 O2O_ALERT_RESET_MAX_HOURS보다 오래됨.
#                실패와 cron이 아예 안 돈 것을 같이 잡는다. infra/demo/reset.sh의 마지막 출력 줄을 바꾸면 여기도 고친다
#   cert-*       Nginx가 지금 내주는 인증서의 남은 날이 O2O_ALERT_CERT_MIN_DAYS 미만. 갱신 실패와 reload 누락을 같이 잡는다.
#                인증서를 못 받으면 건너뛴다. Nginx가 죽은 것은 container-nginx가 본다
#   site-*       공개 DNS로 자기 주소를 풀어 인터넷 쪽으로 나갔다 들어와도 HTTP 응답이 없음(DNS, 보안 그룹, 인증서 검증).
#                길만 본다. 502처럼 응답이 오면 정상이고 앱은 container가 본다. Nginx가 죽었거나 도커가 응답하지 않으면 건너뛴다.
#                Route 53 상태 확인은 알림이 us-east-1에서만 되는데 그 지역 쓰기가 조직 정책에 막혀 이것으로 대신했다
# 같은 문제가 O2O_ALERT_NEED번 연속이면 장애를, 그 뒤 정상이면 회복을 한 번씩 보낸다. 보내기가 실패하면 다음 분에 다시 보낸다.
# 이번에 읽지 못한 범주는 회복으로 보지 않는다. 새벽 초기화의 25~30초 끊김은 보통 1분 주기에 한 번만 걸려 메일이 가지 않는다.
# 백엔드와 프론트는 켜진 칸(.env의 COMPOSE_PROFILES)만 본다. 키에 칸 이름이 붙는다(container-backend-green).
# 앞 실행이 도커 호출로 25초 넘게 늦게 읽으면 두 번 잡혀 장애와 회복 메일이 짝으로 갈 수 있다(infra/runbook.md 3절).
# 끝까지 돌고 보내기도 실패하지 않았으면 CloudWatch O2O/Alert Heartbeat에 1을 남긴다. 이 신호가 4분 연속 비면
# CloudWatch 경보 o2o-alert-heartbeat가 메일을 보낸다. 이 스크립트가 멈추거나 메일을 못 보내는 것을 바깥에서 잡는다.
#
# 실행 예시 (서버 /opt/o2o)
#   sh infra/alert/check.sh                           한 번 돈다. 상태가 바뀔 때만 출력
#   O2O_ALERT_DRY=1 sh infra/alert/check.sh           보내지 않고 보낼 내용을 찍는다. 상태 파일은 바꾸지 않는다
#   cron: /etc/cron.d/o2o-alert 에
#     * * * * * root cd /opt/o2o && sh infra/alert/check.sh >> /var/log/o2o-alert.log 2>&1
#
# 실패 시 출력 예시
#   2026-12-02T06:01:00Z 보내기 실패 [o2o] 장애 container-backend: An error occurred (AuthorizationError) ...
#     서버 역할에 o2o-alerts Publish 권한이 없다. 인라인 정책 o2o-publish-alerts를 본다. 다음 분에 다시 보낸다
#   2026-12-02T06:01:00Z 주제 주소를 못 구함
#     aws sts가 실패했다. 서버 역할이나 네트워크를 본다. O2O_ALERT_TOPIC_ARN으로 직접 줄 수도 있다
#   2026-12-02T06:01:00Z 신호 보내기 실패 (cloudwatch put-metric-data, 권한 o2o-put-heartbeat)
#     서버 역할 인라인 정책 o2o-put-heartbeat를 본다. 약 5분 반 뒤 o2o-alert-heartbeat 경보 메일이 온다
set -u

cd "$(dirname "$0")/../.."
STATE=${O2O_ALERT_STATE:-/var/lib/o2o-alert}
NEED=${O2O_ALERT_NEED:-2}
MIN_AVAIL=${O2O_ALERT_MIN_AVAIL_MIB:-150}
MAX_SWAP=${O2O_ALERT_MAX_SWAP_MIB:-1024}
RESET_LOG=${O2O_ALERT_RESET_LOG:-/var/log/o2o-demo-reset.log}
RESET_MAX_H=${O2O_ALERT_RESET_MAX_HOURS:-26}
CERT_MIN_DAYS=${O2O_ALERT_CERT_MIN_DAYS:-20}
CERT_ADDR=${O2O_ALERT_CERT_ADDR:-127.0.0.1:443}
REGION=${AWS_REGION:-ap-southeast-2}
DRY=${O2O_ALERT_DRY:-0}
DRYSTATE=
SEND_FAIL=0
now() { date -u +%FT%TZ; }

# 보내지 않는 모드는 상태를 읽기만 한다. 사본에서 돌려 실제 연속 횟수와 보냄 표시를 바꾸지 않는다
if [ "$DRY" = 1 ]; then
  DRYSTATE=$(mktemp -d)
  cp "$STATE"/* "$DRYSTATE"/ 2>/dev/null
  STATE=$DRYSTATE
  trap 'rm -rf "$DRYSTATE"' EXIT
fi
mkdir -p "$STATE"
# 앞 실행이 아직 돌고 있으면 이번 차례는 건너뛴다
exec 8>"$STATE/.lock"
flock -n 8 || exit 0

# 주제 주소는 저장소에 계정 번호를 두지 않으려고 서버 역할로 구해 한 번 적어 둔다
TOPIC=${O2O_ALERT_TOPIC_ARN:-$(cat "$STATE/.topic" 2>/dev/null || true)}
if [ -z "$TOPIC" ] && [ "$DRY" != 1 ]; then
  ACCOUNT=$(aws sts get-caller-identity --region "$REGION" --query Account --output text 2>/dev/null) \
    || { echo "$(now) 주제 주소를 못 구함"; exit 1; }
  TOPIC="arn:aws:sns:$REGION:$ACCOUNT:o2o-alerts"
  echo "$TOPIC" > "$STATE/.topic"
fi

send() { # $1 제목, $2 본문. 성공해야 0
  if [ "$DRY" = 1 ]; then printf '%s 보낼 것: %s\n%s\n' "$(now)" "$1" "$2"; return 0; fi
  # 실패 목록을 읽는 반복문 안에서 불리므로 표준 입력을 막는다
  out=$(aws sns publish --region "$REGION" --topic-arn "$TOPIC" --subject "$1" --message "$2" 2>&1 < /dev/null) \
    || { echo "$(now) 보내기 실패 $1: $out"; SEND_FAIL=1; return 1; }
}

body() { # $1 설명
  printf '%s\n\n시각: %s (KST %s)\n서버: %s\n판: %s\n확인 순서: infra/runbook.md\n' \
    "$1" "$(now)" "$(date -u -d '+9 hours' '+%H:%M')" "$(uname -n)" "$(git rev-parse --short HEAD 2>/dev/null)"
}

# 이번 실행에서 나쁜 것(한 줄에 키와 설명)과, 이번에 제대로 읽은 범주
FAILS=$(mktemp)
trap 'rm -f "$FAILS" "$FAILS.curl"; [ -z "$DRYSTATE" ] || rm -rf "$DRYSTATE"' EXIT
CHECKED="docker memory"
HOLD=

if docker info > /dev/null 2>&1; then
  SERVICES=$(docker compose config --services 2>/dev/null)
  CHECKED="$CHECKED compose"
  if [ -z "$SERVICES" ]; then
    echo "compose 서비스 목록을 못 읽음 (.env의 COMPOSE_FILE, docker compose config --quiet)" >> "$FAILS"
  else
    CHECKED="$CHECKED container"
    for svc in $SERVICES; do
      # ps -a에는 앞문을 바꾸는 동안의 임시 Nginx도 nginx로 나온다. 빼지 않으면 진짜가 꺼져도 정상으로 읽는다
      line=$(docker compose ps -a --format '{{.Name}} {{.State}} {{.Health}}' "$svc" 2>/dev/null \
        | awk '$1 != "o2o-nginx-temp" { print $2, $3; exit }')
      case "$line" in
        "") echo "container-$svc 컨테이너가 없음" >> "$FAILS" ;;
        *unhealthy*) echo "container-$svc unhealthy (docker compose logs $svc)" >> "$FAILS" ;;
        "running "*|running) ;;
        *) echo "container-$svc 상태 ${line%% *}" >> "$FAILS" ;;
      esac
    done
    # 교체는 배포 잠금 안에서만 돈다. 잠금이 비었는데 임시 Nginx가 있으면 교체가 끊긴 것이다.
    # 잠금이 잡혀 있으면 교체 중인지 끊긴 것인지 아직 모른다. 이미 보낸 장애를 회복으로 바꾸지 않고 판정을 미룬다
    # 임시 Nginx가 있는지 읽지 못했을 때도 미룬다
    if ! temp=$(docker ps -aq --filter 'name=^o2o-nginx-temp$'); then
      HOLD=container-nginx-temp
    elif [ -n "$temp" ]; then
      if flock -n /run/o2o-ops.lock true; then
        echo "container-nginx-temp 앞문 교체가 중간에 끊김. 재부팅하지 말고 sh /var/lib/o2o-ops/replace-nginx.sh" >> "$FAILS"
      else
        HOLD=container-nginx-temp
      fi
    fi
  fi
  # 응답이 success일 때만 prom을 읽은 것으로 친다. Prometheus가 죽었으면 container-prometheus가 잡는다
  alerts=$(docker compose exec -T prometheus wget -qO- http://127.0.0.1:9090/api/v1/alerts 2>/dev/null)
  if printf '%s' "$alerts" | jq -e '.status == "success"' > /dev/null 2>&1; then
    CHECKED="$CHECKED prom"
    printf '%s' "$alerts" \
      | jq -r '.data.alerts[] | select(.state == "firing") | "prom-\(.labels.alertname) \(.annotations.summary // .labels.alertname)"' \
      | sort -u \
      | awk '{ k = $1; sub(/^[^ ]+ /, ""); if (k in m) m[k] = m[k] ", " $0; else { m[k] = $0; o[++n] = k } }
             END { for (i = 1; i <= n; i++) print o[i], m[o[i]] }' >> "$FAILS"
    # 위 awk: 라벨이 달라 같은 경보 이름이 여러 줄이면 한 줄로 묶는다. 한 실행에서 키 하나는 한 번만 센다
  fi
else
  echo "docker 도커 데몬이 응답하지 않음 (systemctl status docker)" >> "$FAILS"
fi

avail=$(free -m | awk '/^Mem:/ {print $7}')
swap=$(free -m | awk '/^Swap:/ {print $3}')
[ "$avail" -lt "$MIN_AVAIL" ] && echo "memory-available available ${avail}MiB < ${MIN_AVAIL}MiB" >> "$FAILS"
[ "$swap" -gt "$MAX_SWAP" ] && echo "memory-swap 스왑 ${swap}MiB > ${MAX_SWAP}MiB" >> "$FAILS"

# 초기화가 도는 35초 사이에는 마지막 줄이 중간 단계라 한 번 실패로 세지만, 다음 분에 끝이 보이면 조용히 0으로 돌아간다
CHECKED="$CHECKED job"
last=$(tail -n 1 "$RESET_LOG" 2>/dev/null)
case "$last" in
  "") echo "job-demo-reset 초기화 로그가 없거나 비어 있음 ($RESET_LOG, /etc/cron.d/o2o-demo-reset)" >> "$FAILS" ;;
  *"Z 끝")
    age=$(( ( $(date -u +%s) - $(date -u -d "${last%% *}" +%s 2>/dev/null || echo 0) ) / 3600 ))
    [ "$age" -lt "$RESET_MAX_H" ] \
      || echo "job-demo-reset 마지막 성공이 ${age}시간 전 (cron이 안 돌았다. /etc/cron.d/o2o-demo-reset)" >> "$FAILS" ;;
  *) echo "job-demo-reset 초기화가 끝나지 않음. 로그 마지막 줄: $last (tail -n 30 $RESET_LOG)" >> "$FAILS" ;;
esac

# 인증서는 도커 볼륨 안에 있어 파일 대신 Nginx 응답에서 읽는다. 갱신은 만료 30일 전부터 매일 시도하므로 20일이면 열흘 연속 실패다
domain=$(awk '$1 == "server_name" { sub(";", "", $2); print $2; exit }' infra/nginx/server/server.conf 2>/dev/null)
end=$(timeout 10 openssl s_client -connect "$CERT_ADDR" -servername "$domain" < /dev/null 2>/dev/null \
  | openssl x509 -noout -enddate 2>/dev/null)
if [ -n "$domain" ] && [ -n "$end" ]; then
  CHECKED="$CHECKED cert"
  days=$(( ( $(date -u -d "${end#notAfter=}" +%s) - $(date -u +%s) ) / 86400 ))
  [ "$days" -ge "$CERT_MIN_DAYS" ] \
    || echo "cert-days $domain 인증서 만료까지 ${days}일 (${end#notAfter=}). 갱신 로그 /var/log/o2o-renew.log" >> "$FAILS"
fi

# 응답 코드가 000이면 HTTP 응답을 못 받은 것이다. 오류 문장은 curl 판마다 코드 앞뒤가 달라 따로 받는다
url=${O2O_ALERT_SITE_URL:-https://$domain/}
case " $CHECKED " in *" container "*) nginx_up=1 ;; *) nginx_up=0 ;; esac
grep -q "^container-nginx " "$FAILS" && nginx_up=0
if [ -n "$domain" ] && [ "$nginx_up" = 1 ]; then
  CHECKED="$CHECKED site"
  code=$(curl -sS -o /dev/null -w '%{http_code}' --max-time 15 "$url" 2> "$FAILS.curl")
  [ "$code" = 000 ] \
    && echo "site-https $url 응답 없음: $(tr '\n' ' ' < "$FAILS.curl" | cut -c 1-200) (DNS, 보안 그룹 o2o-sg-web, 인증서)" >> "$FAILS"
fi

# 상태 파일 한 줄: 연속 실패 횟수와 보냄 표시(0 또는 1)
get() { cat "$STATE/$1" 2>/dev/null || echo "0 0"; }
put() { echo "$2 $3" > "$STATE/$1"; }

# 나쁜 것: 횟수를 올리고, NEED 이상인데 아직 못 보냈으면 보낸다
while read -r key detail; do
  [ -n "$key" ] || continue
  set -- $(get "$key")
  n=$(( $1 + 1 )); sent=$2
  if [ "$n" -ge "$NEED" ] && [ "$sent" = 0 ]; then
    echo "$(now) 장애 $key: $detail"
    send "[o2o] 장애 $key" "$(body "$detail")" && sent=1
  fi
  put "$key" "$n" "$sent"
done < "$FAILS"

# 이번에 나쁘지 않은 것: 그 범주를 읽었을 때만 정상으로 본다. 판정을 미룬 키(HOLD)는 그대로 둔다
for f in "$STATE"/*; do
  [ -f "$f" ] || continue
  key=$(basename "$f")
  grep -q "^$key " "$FAILS" && continue
  [ "$key" != "$HOLD" ] || continue
  case " $CHECKED " in *" ${key%%-*} "*) ;; *) continue ;; esac
  set -- $(get "$key")
  n=$1; sent=$2
  [ "$n" -eq 0 ] && continue
  if [ "$sent" = 1 ]; then
    echo "$(now) 회복 $key"
    send "[o2o] 회복 $key" "$(body "$key 정상으로 돌아옴. 연속 실패 ${n}분")" || continue
  fi
  put "$key" 0 0
done

# 살아 있다는 신호. 보내지 않는 모드, 앞 실행에 밀려 건너뛴 차례, 중간에 멈춘 실행, 보내기가 실패한 실행은 남기지 않는다
if [ "$DRY" != 1 ] && [ "$SEND_FAIL" = 0 ]; then
  aws cloudwatch put-metric-data --region "$REGION" --namespace O2O/Alert --metric-name Heartbeat --value 1 \
    < /dev/null > /dev/null 2>&1 || echo "$(now) 신호 보내기 실패 (cloudwatch put-metric-data, 권한 o2o-put-heartbeat)"
fi
