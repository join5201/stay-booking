#!/bin/sh
# 앞문 Nginx 컨테이너를 사이트를 끊지 않고 새 정의로 바꾼다 (이슈 269)
#
# 왜 이 파일이 필요한가: 이미지 판이나 로그 한도, healthcheck처럼 컨테이너를 만들 때 정하는 값을 바꾸면
# docker compose up이 Nginx를 내리고 다시 만든다. 그 1~2초 동안 80과 443에서 받을 것이 없어 접속이 거절된다.
# 설정 파일(infra/nginx)만 바뀐 것은 reload로 끝나므로 이 파일이 필요 없다.
# infra/deploy.sh가 배포마다 부른다. 최악은 끊긴 흔적 수습까지 약 4분이다(deploy.yml의 시간 합계에 들어 있다)
#
# 순서
#   1. 새 정의로 임시 Nginx를 띄우고 응답을 확인한다
#   2. 방화벽에 새 접속을 임시 Nginx로 보내는 규칙 한 줄을 넣는다. 이미 맺은 연결은 리눅스가 옛 Nginx로 계속 보낸다
#   3. 옛 Nginx가 하던 응답을 마치고 내려가면 새 정의로 다시 만들고 응답을 확인한다
#   4. 규칙을 빼고 임시 Nginx를 정리한다
# 바꿀 것이 없으면 아무것도 하지 않는다. 여러 번 돌려도 같다.
#
# 중간에 끊겼으면 같은 명령을 다시 돌린다. 남은 규칙과 임시 Nginx를 보고 이어서 끝낸다.
# 끊긴 동안에도 옛 Nginx나 임시 Nginx 하나는 손님을 받는다. 규칙은 메모리에만 있어 재부팅하면 사라지므로,
# 옛 Nginx를 내리기 전에 재시작 정책을 always로 바꿔 재부팅 뒤 저절로 켜지게 한다. 새로 만들면 정의의 값으로 돌아간다.
#
# 실행 예시 (서버, root)
#   sh /var/lib/o2o-ops/replace-nginx.sh
#   infra/deploy.sh가 배포마다 새 판의 사본을 여기에 둔다. 코드를 이 파일이 없던 판으로 되돌려도 이어서 끝낼 수 있다
#   O2O_OPS_LOCKED=1 은 배포 잠금을 이미 잡은 스크립트가 부를 때만 준다
#
# 실패 시 출력 예시 (종료 코드 1)
#   임시 Nginx가 옛 Nginx만큼 응답하지 않는다(옛 200, 임시 000). 바꾸지 않고 멈춘다
#     새 정의나 설정이 잘못됐다. 바로 위에 찍힌 임시 Nginx 로그를 본다. 손님은 옛 Nginx가 그대로 받는다
#   바깥에서 온 접속이 임시 Nginx에 닿지 않는다. 규칙을 빼고 멈춘다
#     방화벽이나 도커 규칙이 임시 Nginx를 막는다. iptables -S FORWARD와 DOCKER를 본다. 손님은 옛 Nginx가 받는다
#   새 Nginx가 응답하지 않는다. 임시 Nginx가 손님을 받는 채로 멈춘다
#     docker compose logs nginx로 고친 뒤 다시 돌린다. 서버를 재부팅하지 않는다. 규칙이 사라진다
#   새 Nginx가 응답하지 않는다(코드 200, 공개 포트 80이나 443에서 응답 없음). ...
#     컨테이너는 떴지만 새 정의에서 포트가 빠졌다. compose.server.yaml의 nginx ports를 본다
#   방화벽 규칙을 읽지 못했다. 아무것도 치우지 않고 멈춘다
#     root가 아니거나 iptables가 고장 났다. iptables -t nat -S PREROUTING을 직접 돌려 본다
#   옛 Nginx 정리 30초 초과. 남은 응답은 끊었다 (종료 코드 0)
#     교체는 끝났다. 30초 넘게 걸린 응답 몇 개가 끊겼을 수 있다
#   잠금 대기 900초 초과
#     배포나 새벽 초기화가 끝나지 않았다
set -eu

cd "${O2O_DIR:-/opt/o2o}"
TEMP=o2o-nginx-temp
TAG=o2o-nginx-replace
# 규칙을 넣고 뺀 뒤 이미 출발한 접속이 도착할 시간. 0초면 시험에서 18건이 거절됐고 3초면 0건이었다
SETTLE=3
# 옛 Nginx가 하던 응답을 마칠 시간. 이 앱의 응답은 짧은 API와 화면이다. 늘리면 deploy.yml의 시간 합계도 고친다
DRAIN=30

log() { echo "$(date -u +%FT%TZ) $*"; }
temp_id() { docker ps -aq --no-trunc --filter "name=^$TEMP\$"; }
# ps -a에는 compose run으로 띄운 임시 Nginx도 같은 서비스로 나온다. 빼지 않으면 둘을 하나로 다룬다
main_id() {
  t=$(temp_id)
  docker compose ps -aq --no-trunc nginx | grep -vxF "${t:-없음}" || true
}
running() { [ -n "$1" ] && [ "$(docker inspect -f '{{.State.Running}}' "$1" 2> /dev/null)" = true ]; }
ip_of() { docker inspect -f '{{range .NetworkSettings.Networks}}{{.IPAddress}} {{end}}' "$1" | awk '{print $1}'; }
# 컨테이너에 바로 물은 첫 화면의 상태 코드. 응답이 없으면 000
code() {
  running "$1" || { echo 000; return 0; }
  curl -sk -o /dev/null -w '%{http_code}' --max-time 3 "https://$(ip_of "$1")/" || true
}
# 최대 15초 동안 원하는 코드를 기다린다. $2가 any면 어떤 응답이든 된다. 마지막 코드는 LAST에 남긴다.
# 켜진 칸이 죽어 첫 화면이 502여도 고친 판을 배포할 수 있어야 하므로 200만 고집하지 않는다
wait_code() {
  end=$(($(date +%s) + 15))
  while :; do
    LAST=$(code "$1")
    if [ "$LAST" = "$2" ] || { [ "$2" = any ] && [ "$LAST" != 000 ]; }; then return 0; fi
    [ "$(date +%s)" -lt "$end" ] || return 1
    sleep 0.5
  done
}
# 이 스크립트가 넣은 규칙을 RULES에 담는다. 읽지 못한 것을 규칙 없음으로 여기면 규칙이 가리키는 임시 Nginx를 치우게 되므로 멈춘다
rules() {
  all=$(iptables -w -t nat -S PREROUTING) || { log "방화벽 규칙을 읽지 못했다. 아무것도 치우지 않고 멈춘다"; exit 1; }
  RULES=$(echo "$all" | grep -- "--comment $TAG " || true)
}
rule_add() {
  iptables -w -t nat -I PREROUTING -p tcp -m addrtype --dst-type LOCAL -m multiport --dports 80,443 \
    -m comment --comment "$TAG" -j DNAT --to-destination "$1"
}
# 이 스크립트가 넣은 규칙만 모두 뺀다
rules_drop() {
  rules
  [ -n "$RULES" ] || return 0
  echo "$RULES" | sed 's/^-A //' | while read -r r; do iptables -w -t nat -D $r; done
  rules
  [ -z "$RULES" ] || { log "규칙을 빼지 못했다. 임시 Nginx를 남기고 멈춘다"; exit 1; }
}
# 서버에 열린 80과 443으로 원래 Nginx가 응답하면 참. 바깥으로 나갈 때 쓰는 서버 주소(EC2에서는 공인 주소가 가리키는 주소)로 본다.
# 서버가 자기 주소로 보낸 접속은 위 규칙을 지나지 않아, 임시 Nginx가 손님을 받는 동안에도 원래 Nginx의 공개 포트를 볼 수 있다. 새 정의에서 포트가 빠진 것을 잡는다
published() {
  host=$(curl -sk -o /dev/null -w '%{local_ip}' --max-time 3 "https://$SITE/") || return 1
  for url in "https://$SITE/" "http://$SITE/"; do
    curl -sk -o /dev/null --max-time 3 --resolve "$SITE:443:$host" --resolve "$SITE:80:$host" "$url" || return 1
  done
}
# 원래 Nginx가 $1 코드를 주고 공개 포트로도 응답하면 참. 이것이 참일 때만 임시 Nginx를 치운다
main_ok() {
  wait_code "$(main_id)" "$1" || return 1
  published || { LAST="$LAST, 공개 포트 80이나 443에서 응답 없음"; return 1; }
}
# 새 정의와 다르거나 이미지가 바뀌었으면 참. 읽지 못하면 멈춘다
outdated() {
  want=$(docker compose config --hash nginx | awk '{print $2}')
  image=$(docker compose config --images nginx | head -n 1)
  [ -n "$want" ] && [ -n "$image" ] || { log "Nginx 정의를 읽지 못했다"; exit 1; }
  [ "$want" = "$(docker inspect -f '{{index .Config.Labels "com.docker.compose.config-hash"}}' "$1")" ] || return 0
  [ "$(docker image inspect -f '{{.Id}}' "$image" 2> /dev/null)" = "$(docker inspect -f '{{.Image}}' "$1")" ] || return 0
  return 1
}
# 규칙을 빼 새 접속을 원래 Nginx로 돌리고 임시 Nginx를 정리한다. 원래 Nginx가 응답할 때만 부른다
clear_temp() {
  rules_drop
  sleep "$SETTLE"
  if [ -n "$(temp_id)" ]; then
    docker stop -t "$DRAIN" "$TEMP" > /dev/null
    docker rm "$TEMP" > /dev/null
  fi
}
# 새 정의로 원래 Nginx를 만들고 $1 코드를 확인한 뒤 임시를 치운다
finish() {
  # 만들기가 실패해도 여기서 끝내지 않는다. 아래 응답 확인이 손님이 어디에 있는지까지 찍고 멈춘다
  docker compose up -d --no-deps nginx || true
  if ! main_ok "$1"; then
    rules
    if [ -n "$RULES" ] && running "$TEMP"; then
      log "새 Nginx가 응답하지 않는다(코드 $LAST). 임시 Nginx가 손님을 받는 채로 멈춘다. docker compose logs nginx를 보고 고친 뒤 다시 돌린다"
    else
      log "Nginx가 응답하지 않는다(코드 $LAST). docker compose logs nginx를 본다"
    fi
    exit 1
  fi
  clear_temp
}

[ -f compose.yaml ] || { log "$(pwd)에 compose.yaml이 없다"; exit 1; }
if [ "${O2O_OPS_LOCKED:-}" != 1 ]; then
  exec 9> /run/o2o-ops.lock
  flock -w 900 9 || { log "잠금 대기 900초 초과"; exit 1; }
fi

SITE=$(awk '$1 == "server_name" { sub(";", "", $2); print $2; exit }' infra/nginx/server/server.conf)
[ -n "$SITE" ] || { log "server.conf에 server_name이 없다"; exit 1; }

# 1. 앞 실행이 끊긴 흔적을 먼저 치운다. 임시 Nginx가 손님에게 200을 주고 있으면 원래 Nginx도 200을 줄 때만 넘긴다
MAIN=$(main_id)
rules
if [ -n "$RULES" ] || [ -n "$(temp_id)" ]; then
  KEEP=any
  if [ -n "$RULES" ] && [ "$(code "$TEMP")" = 200 ]; then KEEP=200; fi
  if running "$MAIN" && main_ok "$KEEP"; then
    log "앞 교체가 끊긴 흔적을 치운다. 원래 Nginx가 응답한다($LAST)"
    clear_temp
  else
    log "앞 교체가 끊겼고 원래 Nginx가 꺼졌거나 임시 Nginx만큼 응답하지 않는다. 정의대로 다시 띄운다"
    finish "$KEEP"
  fi
  MAIN=$(main_id)
fi

# 2. 꺼져 있으면 지킬 접속이 없으므로 바로 띄운다
if ! running "$MAIN"; then
  log "Nginx가 꺼져 있어 바로 띄운다"
  finish any
  log "끝"
  exit 0
fi
if ! outdated "$MAIN"; then
  log "Nginx 정의가 그대로다. 바꾸지 않는다"
  exit 0
fi

# 3. 새 정의로 임시 Nginx를 띄운다. 도커는 공개한 포트로만 바깥 접속을 들여보내므로 서버 안에서만 열리는 포트로 공개해 둔다
OLD=$(code "$MAIN")
case "$OLD" in 200) WANT=200 ;; *) WANT=any ;; esac
log "Nginx를 새 정의로 바꾼다. 지금 첫 화면 $OLD"
if ! timeout 60 docker compose run -d --no-deps --name "$TEMP" -p 127.0.0.1:18080:80 -p 127.0.0.1:18443:443 nginx > /dev/null ||
  ! wait_code "$TEMP" "$WANT"; then
  docker logs --tail 5 "$TEMP" 2>&1 || true
  log "임시 Nginx가 옛 Nginx만큼 응답하지 않는다(옛 $OLD, 임시 ${LAST:-000}). 바꾸지 않고 멈춘다"
  docker rm -f "$TEMP" > /dev/null 2>&1 || true
  exit 1
fi

# 옛 Nginx가 200을 못 주었어도 임시가 200을 주면 새 Nginx도 200을 줄 때만 넘긴다. 나아진 응답을 도로 나쁘게 하지 않는다
[ "$LAST" != 200 ] || WANT=200

# 4. 새 접속을 임시 Nginx로 돌린다. 공개 주소로 나갔다 들어온 접속에 임시 Nginx가 답한 것을 확인한 뒤에만 옛것을 내린다.
# 옛 Nginx가 답했을 수도 있으므로 접속마다 다른 표시를 붙여 보내고, 응답을 받은 그 접속이 임시 Nginx의 기록에 있는지 본다
rule_add "$(ip_of "$TEMP")"
# 접속 하나가 길에서 사라진 것으로 배포를 되돌리지 않도록 세 번까지 본다
for i in 1 2 3; do
  MARK="o2o-replace-$$-$(date +%s)-$i"
  REACHED=0
  SEEN=$(curl -sk -o /dev/null -w '%{http_code}' --max-time 3 "https://$SITE/?$MARK") || true
  sleep 0.5
  if docker logs "$TEMP" 2>&1 | grep -q "$MARK"; then REACHED=1; fi
  [ "$SEEN" = 000 ] || [ "$REACHED" = 0 ] || break
done
if [ "$SEEN" = 000 ] || [ "$REACHED" = 0 ]; then
  log "바깥에서 온 접속이 임시 Nginx에 닿지 않는다(응답 $SEEN, 임시 Nginx의 접속 기록 $REACHED). 규칙을 빼고 멈춘다"
  clear_temp
  exit 1
fi
sleep "$SETTLE"
log "새 접속은 임시 Nginx가 받는다"

# 5. 옛 Nginx를 내리고 새 정의로 만든다
docker update --restart always "$MAIN" > /dev/null
T0=$(date +%s)
docker compose stop -t "$DRAIN" nginx
[ $(($(date +%s) - T0)) -lt "$DRAIN" ] || log "옛 Nginx 정리 ${DRAIN}초 초과. 남은 응답은 끊었다"
finish "$WANT"
if outdated "$(main_id)"; then log "바꿨는데 정의가 다르다고 나온다. docker compose ps -a nginx를 본다"; exit 1; fi
log "교체 끝. 첫 화면 $LAST"
