#!/bin/sh
# 서버를 한 커밋의 판으로 바꾸고, 새 판이 healthy가 아니면 이전 판으로 되돌린다 (이슈 250 여섯째 줄)
# GitHub Actions의 deploy.yml이 Run Command로 부른다. 사람이 서버에서 손으로 불러도 같다.
# 코드는 그 커밋으로, 이미지는 서버 .env의 O2O_IMAGE_TAG를 그 태그로 바꿔 ECR에서 받는다.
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
#   새 판 실패. 이전 판 85372e8 / 813c257 으로 되돌린다 ... 되돌림 끝
#     새 이미지를 못 받았거나 healthy가 되지 않았다. 사이트는 이전 판으로 돈다
#   되돌리기도 실패
#     이전 판도 뜨지 않는다. docker compose ps와 logs로 본다
#   잠금 대기 900초 초과
#     초기화나 다른 배포가 끝나지 않았다. /var/log/o2o-demo-reset.log를 본다
#   .env에 O2O_IMAGE_TAG 줄이 없다
#     서버 .env에 태그 줄을 넣는다. 없으면 어떤 판이 도는지 몰라 되돌릴 곳도 없다
set -eu

SHA=$1
TAG=${2:-$(printf %.7s "$SHA")}
cd /opt/o2o

log() { echo "$(date -u +%FT%TZ) $*"; }

exec 9>/run/o2o-ops.lock
flock -w 900 9 || { log "잠금 대기 900초 초과"; exit 1; }

PREV_SHA=$(git rev-parse HEAD)
PREV_TAG=$(sed -n 's/^O2O_IMAGE_TAG=//p' .env)
# 태그 줄이 없으면 sed 치환이 아무것도 안 바꾸고 성공해 배포가 된 척한다
[ -n "$PREV_TAG" ] || { log ".env에 O2O_IMAGE_TAG 줄이 없다"; exit 1; }
log "이전 $(printf %.7s "$PREV_SHA") / $PREV_TAG, 새 $(printf %.7s "$SHA") / $TAG"

# 코드와 태그를 맞추고 이미지를 받아 띄운다. 하나라도 실패하면 1. 받기와 기동은 각각 300초까지
apply() {
  git -c advice.detachedHead=false checkout -q --detach "$1" &&
    sed -i "s/^O2O_IMAGE_TAG=.*/O2O_IMAGE_TAG=$2/" .env &&
    timeout 300 docker compose pull -q backend frontend &&
    docker compose up -d --wait --wait-timeout 300 &&
    docker compose exec -T nginx nginx -s reload
}

if apply "$SHA" "$TAG"; then
  log "배포 끝 $TAG"
  docker compose ps --format '{{.Service}} {{.Status}}'
  exit 0
fi

log "새 판 실패. 이전 판 $(printf %.7s "$PREV_SHA") / $PREV_TAG 으로 되돌린다"
if apply "$PREV_SHA" "$PREV_TAG"; then
  log "되돌림 끝"
else
  log "되돌리기도 실패"
fi
docker compose ps --format '{{.Service}} {{.Status}}'
exit 1
