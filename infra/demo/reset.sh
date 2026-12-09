#!/bin/sh
# 데모를 처음 상태로 되돌린다 (이슈 250 다섯째 줄)
# DB를 지우고 다시 만든 뒤 백엔드를 새로 띄워 Flyway가 표를 만들게 하고, seed.mjs로 데모 데이터를 넣는다.
# 방문자가 바꾼 것은 전부 사라진다. 서버에서는 cron이 매일 새벽 돌린다.
# 비밀번호는 mysql 컨테이너 안의 파일(/run/secrets/, compose.yaml)에서만 읽는다. 화면과 로그에 찍히지 않는다.
#
# 실행 예시 (저장소 루트에서)
#   sh infra/demo/reset.sh                              서버. 루트 .env의 COMPOSE_FILE을 compose가 읽는다
#   sh infra/demo/reset.sh --env-file backend/.env      PC. 인자는 docker compose 앞 옵션으로 넘어간다
#
# 실패 시 출력 예시
#   service "mysql" is not running
#     앱이 안 떠 있다. docker compose up -d --wait 먼저
#   container o2o-backend-blue-1 is unhealthy
#     Flyway나 기동이 실패했다. docker compose logs backend-blue (PC는 backend)
#   POST /properties 400 {"code":"INVALID_REQUEST",...}
#     시드 요청이 거절됐다. 표는 새로 만든 뒤라 빈 DB로 남는다. 고치고 이 스크립트를 다시 돌린다
set -eu

cd "$(dirname "$0")/../.."
# 배포(infra/deploy.sh)와 같은 잠금. 둘이 동시에 백엔드를 다시 켜지 않게 한다. flock이 없는 PC에서는 건너뛴다
if command -v flock > /dev/null 2>&1 && [ -d /run ]; then
  exec 9>/run/o2o-ops.lock
  flock -w 900 9 || { echo "잠금 대기 900초 초과"; exit 1; }
fi
# Git Bash가 /demo 같은 경로를 Windows 경로로 바꾸지 않게 한다. 리눅스에서는 아무 일도 안 한다
export MSYS_NO_PATHCONV=1

# 켜진 칸의 서비스 이름. 서버는 backend-blue나 backend-green, PC는 backend다(compose.server.yaml 머리)
BACKEND=$(docker compose "$@" config --services | grep -E '^backend(-blue|-green)?$')
FRONTEND=$(docker compose "$@" config --services | grep -E '^frontend(-blue|-green)?$')

echo "$(date -u +%FT%TZ) 1/3 DB 지우고 다시 만들기"
docker compose "$@" exec -T mysql sh -c \
  'MYSQL_PWD="$(cat "$MYSQL_ROOT_PASSWORD_FILE")" mysql -uroot -e "DROP DATABASE IF EXISTS $MYSQL_DATABASE; CREATE DATABASE $MYSQL_DATABASE"'

echo "$(date -u +%FT%TZ) 2/3 백엔드를 새로 띄워 Flyway로 표 만들기"
docker compose "$@" up -d --wait --force-recreate --no-deps "$BACKEND"

echo "$(date -u +%FT%TZ) 3/3 데모 데이터"
docker compose "$@" run --rm --no-deps -T -v ./infra/demo:/demo --entrypoint node "$FRONTEND" \
  /demo/seed.mjs http://backend:8080

echo "$(date -u +%FT%TZ) 끝"
