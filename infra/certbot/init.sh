#!/bin/sh
# 서버에서 처음 한 번 https 인증서를 받는다 (이슈 250 넷째 항목)
#
# nginx는 인증서 파일이 없으면 뜨지 못하고, 인증서는 nginx가 80에서 확인 파일을 보여 줘야 받는다.
# 그래서 하루짜리 자체 서명 인증서로 먼저 띄우고, Let's Encrypt 인증서를 받아 바꾼 뒤 reload한다.
# 이 스크립트를 돌리면 Let's Encrypt 가입 약관에 동의하는 것이다(--agree-tos). 이메일은 등록하지 않는다.
#
# 실행 예시 (서버의 /opt/o2o에서)
#   sh infra/certbot/init.sh
#   O2O_CERT_STAGING=1 sh infra/certbot/init.sh     시험 발급. 발급 한도를 쓰지 않고 브라우저는 경고한다
#   sh infra/certbot/init.sh                         시험 발급 뒤에 다시 돌리면 시험 인증서를 지우고 정식으로 받는다
#
# 실패 시 출력 예시
#   이미 인증서가 있다. 갱신은 infra/certbot/renew.sh
#     두 번 돌렸다. 정상이다
#   Certbot failed to authenticate some domains ... Timeout during connect (likely firewall problem)
#     80이 밖에서 안 닿는다. 보안 그룹의 80, DuckDNS의 IP가 Elastic IP와 같은지 본다
#   too many certificates (5) already issued for this exact set of identifiers
#     같은 이름으로 일주일에 5번을 넘겼다. 시험은 O2O_CERT_STAGING=1로 한다
#   .env의 COMPOSE_PROFILES가 blue나 green이 아니다: ''
#     서버 .env에 켜진 칸 줄이 없다. COMPOSE_PROFILES=blue를 넣고 다시 돌린다(compose.server.yaml 머리)
#   3/4에서 멈추면 임시 인증서도 지워진 뒤다. 떠 있는 nginx는 그대로 돌지만 재시작하면 뜨지 못한다.
#   원인을 고치고 이 스크립트를 다시 돌린다. 임시 인증서부터 다시 만든다
set -eu

cd "$(dirname "$0")/../.."
NAME=o2o-stay.duckdns.org
LIVE=/etc/letsencrypt/live/$NAME

CONF=/etc/letsencrypt/renewal/$NAME.conf
if docker compose run --rm --entrypoint test certbot -f "$CONF"; then
  # 시험 인증서가 있고 정식을 요청했으면 시험 것을 지우고 받는다. 그대로 두면 갱신도 시험 서버로 간다
  if [ "${O2O_CERT_STAGING:-0}" != "1" ] && docker compose run --rm --entrypoint grep certbot -q acme-staging "$CONF"; then
    echo "시험 인증서를 지우고 정식으로 받는다"
    docker compose run --rm certbot delete --cert-name "$NAME" --non-interactive
  else
    echo "이미 인증서가 있다. 갱신은 infra/certbot/renew.sh"
    exit 0
  fi
fi

echo "1/4 임시 인증서"
docker compose run --rm --entrypoint sh certbot -c \
  "mkdir -p $LIVE && openssl req -x509 -nodes -newkey rsa:2048 -days 1 -subj /CN=localhost \
   -keyout $LIVE/privkey.pem -out $LIVE/fullchain.pem 2>/dev/null"

echo "2/4 앱과 nginx 기동"
# 앞문은 켜진 칸 파일이 있어야 뜬다. 처음이면 .env의 COMPOSE_PROFILES 칸으로 만든다. 그 뒤로는 deploy.sh가 쓴다
if [ ! -f infra/nginx/live/active.conf ]; then
  COLOR=$(sed -n 's/^COMPOSE_PROFILES=//p' .env)
  # 잘못된 값으로 파일을 만들면 .env를 고쳐 다시 돌려도 위 조건이 그 파일을 남겨 계속 실패한다
  case "$COLOR" in
    blue|green) ;;
    *) echo ".env의 COMPOSE_PROFILES가 blue나 green이 아니다: '$COLOR'"; exit 1 ;;
  esac
  mkdir -p infra/nginx/live
  printf '# infra/deploy.sh가 쓴다. 손님을 받는 칸: %s\nmap $host $o2o_backend  { default http://backend-%s:8080; }\nmap $host $o2o_frontend { default http://frontend-%s:3000; }\n' \
    "$COLOR" "$COLOR" "$COLOR" > infra/nginx/live/active.conf
fi
docker compose up -d --wait

echo "3/4 Let's Encrypt 발급"
# 임시 인증서 폴더가 남아 있으면 certbot이 $NAME-0001이라는 새 폴더에 받아 nginx 경로와 어긋난다
docker compose run --rm --entrypoint rm certbot -rf "$LIVE"
STAGING=""
[ "${O2O_CERT_STAGING:-0}" = "1" ] && STAGING="--staging"
docker compose run --rm certbot certonly --webroot -w /var/www/certbot -d "$NAME" \
  --register-unsafely-without-email --agree-tos --non-interactive $STAGING

echo "4/4 nginx reload"
docker compose exec nginx nginx -s reload
echo "끝. https://$NAME"
