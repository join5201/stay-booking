#!/bin/sh
# 서버를 한 커밋의 판으로 바꾼다. 꺼진 칸에 새 판을 띄워 healthy를 확인한 뒤 앞문을 한 번에 넘긴다 (이슈 250 아홉째 줄)
# GitHub Actions의 deploy.yml이 Run Command로 부른다. 사람이 서버에서 손으로 불러도 같다.
# 백엔드와 프론트는 blue와 green 두 칸이고 .env의 COMPOSE_PROFILES가 켜진 칸이다(compose.server.yaml 머리).
# 새 판이 healthy가 아니면 넘기지 않고 새 칸만 지운다. 손님은 그동안 켜진 칸에서 계속 받는다.
# 관측 설정 파일이 바뀐 배포는 그 서비스만 다시 만든다. 앞문 설정은 폴더로 붙어 있어 reload로 반영된다.
# 앞문의 정의(이미지, 포트, healthcheck)가 바뀌었으면 infra/replace-nginx.sh가 임시 Nginx로 손님을 돌리고 바꾼다.
# 새벽 데모 초기화(infra/demo/reset.sh)와 같은 잠금을 잡아 둘이 동시에 백엔드를 다시 켜지 않는다.
#
# 이 파일은 실행 중에 자기 커밋을 바꾼다. 셸은 스크립트를 읽어 가며 실행하므로
# 저장소의 이 파일을 바로 돌리지 말고, 새 커밋의 판을 임시 파일로 꺼내 그것을 돌린다.
#
# 실행 예시 (서버, root)
#   cd /opt/o2o && git fetch -q origin <커밋> && git show <커밋>:infra/deploy.sh > /tmp/o2o-deploy.sh \
#     && sh /tmp/o2o-deploy.sh <커밋> [이미지 태그]
#   태그를 빼면 커밋 앞 7자리. 이미지만 다른 판으로 바꿀 때 태그를 준다
#
# 실패 시 출력 예시 (종료 코드 1)
#   새 판 실패. 손님은 blue 그대로. green을 지우고 코드를 85372e8 로 돌린다 ... 정리 끝
#     새 이미지를 못 받았거나 healthy가 되지 않았거나 앞문 설정 검사가 실패했다. 사이트는 끊기지 않았다
#   넘기기 reload를 보냈지만 적용을 확인하지 못했다. 두 칸을 다 남기고 멈춘다 ...
#     앞문이 어느 칸으로 보내는지 모른다. 두 칸이 다 떠 있어 손님은 받는다. 대응서 절차로 한 칸에 맞추고 다시 배포한다
#   정리도 실패
#     앞문이나 DB 정의를 이전 판으로 못 돌렸다. 앞문이 켜진 칸으로 돌아온 것을 확인하지 못했으면 새 칸도 지우지 않고 남겨 둔다.
#     docker compose ps와 logs nginx로 보고 infra/runbook.md의 배포가 중간에 끊겼을 때 절차로 맞춘다
#   새 Nginx가 응답하지 않는다. 임시 Nginx가 손님을 받는 채로 멈춘다 ... 정리도 실패
#     앞문 교체가 옛 Nginx를 내린 뒤 막혔고 옛 정의로도 다시 뜨지 않았다. 임시 Nginx가 옛 칸으로 넘긴다. 서버를 재부팅하지 말고 같은 절차로 맞춘다
#   reload 뒤 30초 안에 새 일꾼이 뜨지 않았다. 새 설정이 적용되지 않았다
#     nginx -t는 통과했지만 적용 단계에서 실패했다. 넘길 때면 이어서 두 칸을 남기고 멈추고, 되돌릴 때면 정리도 실패로 간다. docker compose logs nginx를 본다
#   옛 칸 요청 정리 60초 초과. 남은 요청은 끊고 옛 칸을 내린다 (종료 코드 0)
#     배포는 끝났다. 60초 넘게 걸린 요청 몇 개가 끊겼을 수 있다
#   잠금 대기 900초 초과
#     초기화나 다른 배포가 끝나지 않았다. /var/log/o2o-demo-reset.log를 본다
#   .env의 COMPOSE_PROFILES가 blue나 green이 아니다
#     켜진 칸을 모르면 어느 칸에 새 판을 띄울지 모른다. infra/runbook.md 4절의 칸 줄대로 .env를 고친다
set -eu

SHA=$1
TAG=${2:-$(printf %.7s "$SHA")}
cd /opt/o2o

# 칸이 아닌 서비스(mysql, nginx, 관측)는 이미 떠 있어 보통 몇 초다. 120초면 고장이다.
# 최악 합계(잠금 900, 받기 300, 칸 기동 300, 이 대기 120씩 넷, 앞문 교체와 넘김)를 Run Command 2650초 안에 둔다(deploy.yml)
WAIT_OTHERS=120

log() { echo "$(date -u +%FT%TZ) $*"; }
upper() { echo "$1" | tr a-z A-Z; }
tag_of() { sed -n "s/^O2O_TAG_$(upper "$1")=//p" .env; }
set_tag() { sed -i "s/^O2O_TAG_$(upper "$1")=.*/O2O_TAG_$(upper "$1")=$2/" .env; }

# 앞문이 읽는 켜진 칸 파일. 새 파일을 쓰고 이름을 바꿔 끼운다. 반쯤 쓴 파일을 nginx가 읽지 않는다
use_color() {
  mkdir -p infra/nginx/live
  printf '# infra/deploy.sh가 쓴다. 손님을 받는 칸: %s\nmap $host $o2o_backend  { default http://backend-%s:8080; }\nmap $host $o2o_frontend { default http://frontend-%s:3000; }\n' \
    "$1" "$1" "$1" > infra/nginx/live/active.conf.new &&
    mv infra/nginx/live/active.conf.new infra/nginx/live/active.conf
}
# 앞문 일꾼 번호. 정리 중인 옛 일꾼도 나온다. 조회가 실패하면 실패로 끝난다
nginx_workers() { docker compose exec -T nginx sh -c "ps | awk '/[n]ginx: worker process/{print \$1}'"; }
# reload는 신호만 보내고 바로 성공한다. 새 설정이 적용됐는지는 새 번호의 일꾼이 떴는지로 본다.
# 적용이 실패하면 nginx는 옛 설정과 옛 일꾼으로 계속 돈다. 옛 번호는 OLD_WORKERS에 남겨 정리 대기에 쓴다
reload_nginx() {
  OLD_WORKERS=$(nginx_workers) && [ -n "$OLD_WORKERS" ] || { log "앞문 일꾼 조회 실패"; return 1; }
  docker compose exec -T nginx nginx -t -q || return 1
  # 이 줄부터는 nginx가 새 설정을 읽었을 수 있다. 실패 갈래가 이 표시로 새 칸을 지워도 되는지 가른다
  RELOAD_SENT=1
  docker compose exec -T nginx nginx -s reload || return 1
  for _ in $(seq 1 30); do
    now=$(nginx_workers) || { log "앞문 일꾼 조회 실패"; return 1; }
    for p in $now; do echo "$OLD_WORKERS" | grep -qx "$p" || return 0; done
    sleep 1
  done
  log "reload 뒤 30초 안에 새 일꾼이 뜨지 않았다. 새 설정이 적용되지 않았다"
  return 1
}
# reload 전에 적어 둔 옛 일꾼 번호가 모두 사라질 때까지 최대 60초. DRAIN은 yes, unknown(조회 실패), timeout
drain_old() {
  DRAIN=timeout
  for i in $(seq 1 60); do
    now=$(nginx_workers) || { DRAIN=unknown; return 1; }
    left=0
    for p in $OLD_WORKERS; do if echo "$now" | grep -qx "$p"; then left=1; fi; done
    [ "$left" = 1 ] || { DRAIN=yes; DRAIN_SEC=$i; return 0; }
    sleep 1
  done
  return 1
}
# 되돌릴 때 쓴다. 앞문 교체가 옛 앞문을 내린 뒤 막혔으면 임시 Nginx가 받는 동안 옛 정의로 앞문을 다시 띄운다
nginx_back() { nginx_workers > /dev/null 2>&1 || O2O_OPS_LOCKED=1 sh "$REPLACE"; }
# 칸도 앞문도 아닌 서비스(mysql, 관측). 켜진 칸의 서비스 목록에서 칸 둘과 nginx를 뺀다
others() { docker compose config --services | grep -v -E '^((backend|frontend)-(blue|green)|nginx)$'; }
# 나머지를 새 정의로 맞춘다. 앞문은 정의가 바뀌었을 때만 끊김 없이 바꾼다. healthy는 기다리지 않는다. 앞문 healthcheck는 /를 부르는데,
# 넘기기 전의 /는 켜진 칸으로 간다. 켜진 칸이 죽어 고친 판을 배포할 때 이것을 기다리면 새 칸까지 지우고 실패한다.
# 교체 스크립트는 옛 앞문이 200을 줄 때만 200을 바라고, 아니면 502라도 응답하면 넘어간다. 설정은 넘기기 직전의 nginx -t가 다시 본다
others_up() {
  O2O_OPS_LOCKED=1 sh "$REPLACE" || return 1
  s=$(others)
  [ -z "$s" ] || docker compose up -d --wait --wait-timeout "$WAIT_OTHERS" --no-deps $s
}
# 두 커밋 사이에 바뀐 설정 파일을 붙인 서비스. 파일 하나를 붙인 컨테이너는 그때의 파일을 붙잡아
# git이 바꿔 끼운 새 파일을 못 본다. 그래서 다시 만든다. 앞문은 폴더로 붙여 reload로 읽고, 칸은 새로 띄우므로 뺀다
changed_services() {
  files=$(git diff --name-only "$1" "$2")
  [ -n "$files" ] || return 0
  for c in $(docker compose ps -q); do
    svc=$(docker inspect -f '{{index .Config.Labels "com.docker.compose.service"}}' "$c")
    case "$svc" in nginx|backend-*|frontend-*) continue ;; esac
    for src in $(docker inspect -f '{{range .Mounts}}{{if eq .Type "bind"}}{{.Source}} {{end}}{{end}}' "$c"); do
      if echo "$files" | grep -qx "${src#"$PWD"/}"; then echo "$svc"; break; fi
    done
  done
}
refresh() {
  svcs=$(changed_services "$1" "$2")
  [ -n "$svcs" ] || return 0
  log "설정 파일이 바뀌어 다시 만든다: $(echo $svcs)"
  docker compose up -d --wait --wait-timeout "$WAIT_OTHERS" --no-deps --force-recreate $svcs
}

exec 9>/run/o2o-ops.lock
flock -w 900 9 || { log "잠금 대기 900초 초과"; exit 1; }

PREV_SHA=$(git rev-parse HEAD)
# 앞문 교체 스크립트도 새 커밋의 판을 꺼내 쓴다. 되돌릴 때는 코드가 옛 판이라 그 판에 이 파일이 없을 수 있다.
# 교체가 끊긴 뒤 사람이 이어서 끝낼 때도 이 사본을 쓴다. 새 파일을 쓰고 이름을 바꿔 끼워 돌고 있는 사본을 건드리지 않는다
REPLACE=/var/lib/o2o-ops/replace-nginx.sh
mkdir -p "${REPLACE%/*}"
git show "$SHA:infra/replace-nginx.sh" > "$REPLACE.new"
mv "$REPLACE.new" "$REPLACE"
RELOAD_SENT=0
ACTIVE=$(sed -n 's/^COMPOSE_PROFILES=//p' .env)
case "$ACTIVE" in
  blue) IDLE=green ;;
  green) IDLE=blue ;;
  *) log ".env의 COMPOSE_PROFILES가 blue나 green이 아니다"; exit 1 ;;
esac
ACTIVE_TAG=$(tag_of "$ACTIVE")
IDLE_TAG=$(tag_of "$IDLE")
# 태그 줄이 없으면 sed 치환이 아무것도 안 바꾸고 성공해 배포가 된 척한다
[ -n "$ACTIVE_TAG" ] && [ -n "$IDLE_TAG" ] || { log ".env에 O2O_TAG_BLUE나 O2O_TAG_GREEN 줄이 없다"; exit 1; }
log "켜진 칸 $ACTIVE $(printf %.7s "$PREV_SHA") / $ACTIVE_TAG, 새 판 $(printf %.7s "$SHA") / $TAG 를 $IDLE 에"

# 1. 꺼진 칸에 새 판을 띄운다. 켜진 칸은 건드리지 않는다. 칸 아닌 서비스도 새 정의로 맞춘다
use_color "$ACTIVE"
if git -c advice.detachedHead=false checkout -q --detach "$SHA" &&
  set_tag "$IDLE" "$TAG" &&
  timeout 300 docker compose pull -q "backend-$IDLE" "frontend-$IDLE" &&
  docker compose up -d --wait --wait-timeout 300 --no-deps "backend-$IDLE" "frontend-$IDLE" &&
  others_up &&
  refresh "$PREV_SHA" "$SHA" &&
  # 2. 앞문을 넘긴다. 설정 검사가 실패하면 넘기지 않는다
  use_color "$IDLE" &&
  reload_nginx; then
  sed -i "s/^COMPOSE_PROFILES=.*/COMPOSE_PROFILES=$IDLE/" .env
  log "넘김 끝. 손님은 $IDLE"
else
  # 넘기기 reload를 보낸 뒤의 실패다. nginx가 어느 칸으로 보내는지, 그 reload가 언제 끝날지 모른다.
  # 어느 칸을 지워도 요청이 끊길 수 있으므로 두 칸을 다 남기고 사람에게 넘긴다
  if [ "$RELOAD_SENT" = 1 ]; then
    log "넘기기 reload를 보냈지만 적용을 확인하지 못했다. 두 칸을 다 남기고 멈춘다. infra/runbook.md의 배포가 중간에 끊겼을 때 절차로 맞춘다"
    docker compose ps --format '{{.Service}} {{.Status}}'
    exit 1
  fi
  log "새 판 실패. 손님은 $ACTIVE 그대로. $IDLE 을 지우고 코드를 $(printf %.7s "$PREV_SHA") 로 돌린다"
  # 여기 오는 것은 넘기기 reload 신호를 보내기 전의 실패다. 앞문은 아직 켜진 칸으로 보낸다.
  # 다만 others_up이 앞문을 바꿨다면 새 판의 설정 파일로 떠 있다. 코드를 옛 판으로 돌리고 켜진 칸으로 reload해
  # 앞문도 옛 판 설정으로 맞추고, 새 일꾼이 뜨고 옛 일꾼이 다 나간 것을 확인한 뒤에만 새 칸을 지운다. 확인하지 못하면 두 칸을 남기고 멈춘다
  # refresh를 others_up보다 먼저 한다. 새 판의 설정 파일로 고장 난 서비스는 옛 파일로 다시 만들어야 others_up의 healthy 대기를 지난다
  if use_color "$ACTIVE" &&
    git -c advice.detachedHead=false checkout -q --detach "$PREV_SHA" &&
    set_tag "$IDLE" "$IDLE_TAG" &&
    nginx_back &&
    reload_nginx &&
    drain_old &&
    docker compose rm -s -f "backend-$IDLE" "frontend-$IDLE" &&
    refresh "$SHA" "$PREV_SHA" &&
    others_up; then
    # 앞문 설정은 위 reload가 이미 옛 판으로 읽었다. others_up이 앞문을 바꾸면 새 컨테이너가 시작하며 읽는다
    log "정리 끝"
  else
    log "정리도 실패"
  fi
  docker compose ps --format '{{.Service}} {{.Status}}'
  exit 1
fi

# 3. 옛 칸이 받던 요청을 마칠 때까지 기다린다. reload 뒤 옛 nginx 일꾼은 하던 요청을 끝내고서야 나간다.
# reload 전에 적어 둔 옛 일꾼 번호가 모두 사라지면 끝이다.
# 60초를 넘기면 남은 요청을 끊고 내린다. 이 앱의 요청은 짧은 API 호출이라 넘길 일이 드물고,
# 2GB 서버에 두 칸을 남겨 두면 여유 메모리가 경보 기준(150MiB) 가까이 내려간다
drain_old || true
case "$DRAIN" in
  yes) log "옛 칸 요청 정리 ${DRAIN_SEC}초" ;;
  unknown) log "옛 칸 요청 정리 확인 실패(앞문 일꾼 조회 실패). 옛 칸을 내린다" ;;
  *) log "옛 칸 요청 정리 60초 초과. 남은 요청은 끊고 옛 칸을 내린다" ;;
esac

# 4. 옛 칸을 내린다. 2GB 서버라 두 칸을 계속 띄워 두지 않는다
docker compose rm -s -f "backend-$ACTIVE" "frontend-$ACTIVE"
log "배포 끝 $TAG ($IDLE)"
docker compose ps --format '{{.Service}} {{.Status}}'
