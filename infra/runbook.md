# 장애 대응서

최초 작성: 2026-12-02
최종 갱신: 2026-12-02

알림 메일을 받았을 때 무엇을 보고 어떻게 고치는지 적는다. 메일 제목의 키로 2절의 같은 이름 절을 찾는다.

| 절 | 여는 때 |
|---|---|
| 1. 알림 구성 | 누가 무엇을 보는지 알고 싶을 때 |
| 2. 메일을 받았을 때 | 장애 메일을 받았을 때 |
| 3. 알림이 아닌 정상 경고 | 로그에 경고가 있는데 메일은 없을 때 |
| 4. 배포가 중간에 끊겼을 때 | 배포 작업이 시간 초과로 끝났을 때 |
| 5. DB 백업과 복원 확인 | DB를 되살리거나 백업을 확인할 때 |
| 6. 알려진 위험과 한계 | 알림이 보지 않는 것을 알고 싶을 때 |
| 7. 알림 설정 위치 | 경보나 권한을 고치거나 처음 설치할 때 |

서버는 EC2 한 대(/opt/o2o)이고 SSH 없이 SSM으로 들어간다.

```sh
aws ssm start-session --profile o2o --region ap-southeast-2 --target <인스턴스>
sudo -i
cd /opt/o2o
```

## 1. 알림 구성

**서버 안은 확인 스크립트가 1분마다 보고, 그 스크립트와 서버 자체는 서버 밖 CloudWatch가 본다.** 메일은 모두 SNS 주제 o2o-alerts(시드니)로 가고, 예산만 Budgets가 메일로 바로 보낸다.

![알림 흐름. 서버 안 cron이 check.sh를 1분마다 돌리고, check.sh는 장애와 회복을 SNS로 보내고 끝까지 돌면 Heartbeat 지표를 남긴다. CloudWatch 경보 둘도 SNS로 보내고 SNS가 메일을 보낸다. Budgets는 메일을 직접 보낸다](../.github/runbook/alert-flow.png)

| 보는 것 | 누가 | 메일 제목 |
|---|---|---|
| 서버 안 일곱 가지 | check.sh | [o2o] 장애 키, 회복 키 |
| check.sh가 끝까지 돌았나 | 경보 o2o-alert-heartbeat | ALARM: 경보 이름 |
| 서버가 통째로 죽었나 | 경보 o2o-server-down | ALARM: 경보 이름 |
| 비용 | 예산 o2o-monthly-usage | AWS Budgets 알림 |

서버 안 일곱 가지는 도커, 컨테이너, 메모리, Prometheus 경보, 데모 초기화, 인증서 남은 날, 공개 주소다. 키는 2절 표에 있다.

확인 스크립트는 1분마다 도는 검사에서 같은 문제가 두 번 연속 잡히면 장애 메일을, 그 뒤 정상이면 회복 메일을 한 통씩 보낸다. 그래서 문제가 생기고 1~2분 안에 메일이 온다. 보내기가 실패하면 다음 분에 다시 보낸다. 메일 본문에는 서울 시각, 서버 이름, 서버의 판(커밋 앞 7자리)이 있다.

아래는 2026-12-02에 백엔드를 실제로 멈춘 시험이다. 키마다 두 숫자는 연속 실패 횟수와 장애 메일을 보냈는지(1이면 보냄)다. 첫 실행은 횟수만 1이 되고, 두 번째 실행에서 장애 메일, 다시 띄운 뒤 첫 실행에서 회복 메일이 나갔다.

<img src="../.github/runbook/check-live.png" width="560" alt="백엔드 정지 시험 출력. 16:03:36 실행 1은 container-backend 1 0, 16:04:38 실행 2에서 장애 메일과 2 1, 16:07:04 실행 4에서 회복 메일과 0 0">

```sh
cat /etc/cron.d/o2o-alert                    # 1분 주기 등록
tail -n 50 /var/log/o2o-alert.log            # 보낸 것과 실패
grep -H . /var/lib/o2o-alert/*               # 키: 연속 횟수와 보냄 표시
O2O_ALERT_DRY=1 sh infra/alert/check.sh      # 보내지 않고 지금 보낼 것을 찍는다. 상태는 안 바꾼다
```

## 2. 메일을 받았을 때

**메일 제목의 키 앞부분이 범주다. 같은 장애로 메일이 둘 올 수 있다.** 백엔드가 죽으면 container-backend와 prom-O2OBackendDown이, 서버가 죽으면 o2o-server-down과 o2o-alert-heartbeat가 같이 온다.

| 키 | 뜻 |
|---|---|
| docker | 도커 데몬이 응답하지 않는다 |
| compose | compose 서비스 목록을 못 읽는다 |
| container-서비스 | 컨테이너가 없거나 멈췄거나 unhealthy다 |
| memory-available | 메모리 여유가 150MiB 미만이다 |
| memory-swap | 스왑 사용이 1024MiB를 넘었다 |
| prom-경보 이름 | Prometheus 경보가 켜졌다 |
| job-demo-reset | 새벽 데모 초기화가 실패했거나 돌지 않았다 |
| cert-days | 인증서 만료가 20일 안이다 |
| site-https | 공개 주소로 들어와도 응답이 없다 |
| o2o-alert-heartbeat | 확인 스크립트의 신호가 5분 끊겼다 |
| o2o-server-down | EC2 상태 검사가 2분 연속 실패했다 |
| 예산 | 이번 달 8달러를 넘었거나 10달러를 넘을 예측이다 |

### docker

도커 데몬이 응답하지 않는다. 이때 확인 스크립트는 컨테이너와 Prometheus를 보지 않는다. 컨테이너는 restart=unless-stopped라 데몬이 살아나면 다시 뜬다.

```sh
systemctl status docker
systemctl restart docker
```

### compose

compose 서비스 목록을 못 읽는다. 서버 .env의 COMPOSE_FILE 줄이 깨졌을 때 난다. config는 --quiet 없이 돌리지 않는다. 비밀값이 화면에 찍힌다.

```sh
grep COMPOSE_FILE .env
ls /root/env-backup-*                        # 이전 .env와 비교
docker compose config --quiet && echo ok
```

### container-서비스

그 컨테이너가 없거나 running이 아니거나 unhealthy다. 백엔드의 healthy에는 DB 연결이 들어 있다.

```sh
docker compose ps -a                         # 상태
docker compose logs --tail 100 backend       # 원인
docker compose up -d --wait backend          # 다시 띄우기
```

새 이미지가 원인이면 4절 배포가 중간에 끊겼을 때의 명령으로 이전 판에 맞춘다.

### memory-available, memory-swap

메모리 여유(available)가 150MiB 미만이거나 스왑 사용이 1024MiB를 넘는다. 스왑은 infra/swap.sh로 만든 2GiB다.

```sh
free -m
docker stats --no-stream                     # 컨테이너별 사용량
docker compose restart <가장 큰 서비스>
```

### prom-경보 이름

Prometheus 경보가 켜졌다. 경보마다 뜻은 infra/observability/alerts.yml의 summary에 있다. 결제와 예약 경보는 백엔드 로그에서 예약 번호로 찾는다. Grafana는 밖에 열려 있지 않아 PC에서 SSM 터널로 본다.

```sh
# PC에서. 연 뒤 http://localhost:3001
aws ssm start-session --profile o2o --region ap-southeast-2 --target <인스턴스> \
  --document-name AWS-StartPortForwardingSession --parameters portNumber=3001,localPortNumber=3001
```

대시보드 맨 아래 경보 상태 패널이 경보마다 대기(주황)와 켜짐(빨강)을 그린다. 아래는 위 백엔드 정지 시험 때다. 조건이 처음 맞으면 대기로 들어가고, 1분 넘게 이어지면 켜져 이 메일이 나간다.

![경보 상태 패널. O2OBackendDown이 16:04부터 대기, 16:05부터 16:06까지 켜짐](../.github/runbook/grafana-alert.png)

### job-demo-reset

새벽 04:00 초기화 로그의 마지막 줄이 끝이 아니거나, 마지막 성공이 26시간보다 오래됐다. 실패하면 사이트는 빈 DB로 남는다.

```sh
tail -n 30 /var/log/o2o-demo-reset.log
cat /etc/cron.d/o2o-demo-reset
sh infra/demo/reset.sh >> /var/log/o2o-demo-reset.log 2>&1    # 원인을 고친 뒤 다시
```

### cert-days

Nginx가 내주는 인증서의 남은 날이 20일 미만이다. 갱신은 만료 30일 전부터 매일 시도하므로 열흘 연속 실패했다는 뜻이다. Let's Encrypt가 80번으로 소유를 확인하므로 80번이 밖에서 닿아야 한다. 실패 예시는 renew.sh 머리 주석에 있다.

```sh
tail -n 30 /var/log/o2o-renew.log
sh infra/certbot/renew.sh
```

### site-https

서버가 공개 DNS로 자기 주소를 풀어 인터넷 쪽으로 들어와도 HTTP 응답이 없다. 메일에 있는 curl 오류 번호로 원인이 갈린다.

| curl 오류 | 뜻 | 볼 것 |
|---|---|---|
| (6) | DNS가 이름을 못 푼다 | DuckDNS 상태 |
| (7), (28) | 443에 닿지 않는다 | 풀린 IP가 Elastic IP인지, 보안 그룹 o2o-sg-web |
| (35), (60) | 인증서 검증 실패 | cert-days 절 |

```sh
getent hosts o2o-stay.duckdns.org            # Elastic IP와 같아야 한다
curl -sS -o /dev/null -w '%{http_code}\n' https://o2o-stay.duckdns.org/
```

### o2o-alert-heartbeat

확인 스크립트가 5분 동안 끝까지 돌지 못했거나, 돌았지만 메일 보내기가 실패하고 있다. 로그의 보내기 실패나 신호 보내기 실패 줄로 갈린다. 권한은 서버 역할의 인라인 정책 o2o-publish-alerts와 o2o-put-heartbeat다.

```sh
systemctl status crond
cat /etc/cron.d/o2o-alert
tail -n 30 /var/log/o2o-alert.log
sh infra/alert/check.sh                      # 손으로 한 번
```

### o2o-server-down

EC2 상태 검사가 2분 연속 실패했다. 도커와 crond는 enabled라 다시 켜지면 컨테이너와 확인 스크립트가 다시 돈다.

```sh
# PC에서
aws ec2 describe-instance-status --profile o2o --region ap-southeast-2 --instance-ids <인스턴스>
aws ec2 reboot-instances --profile o2o --region ap-southeast-2 --instance-ids <인스턴스>
```

### 예산

이번 달 크레딧 차감 전 사용액이 8달러를 넘었거나 10달러를 넘을 것으로 예측된다. 계정은 무료 요금제라 청구액은 0이고 크레딧이 줄어든다. Cost Explorer에서 서비스별로 늘어난 것을 찾는다.

## 3. 알림이 아닌 정상 경고

**아래는 고치지 않기로 한 동작이다.** 메일이 오지 않고 로그에만 남는다.

| 보이는 것 | 때 | 이유 |
|---|---|---|
| 백엔드 WARN 둘, ERROR 하나 | 04:00 | 초기화가 지운 DB를 옛 백엔드가 만난다 |
| job-demo-reset 실패 한 번 | 04:00 | 초기화 도중이라 로그 끝이 아직 끝이 아니다 |
| container-backend 실패 한 번 | 04:00, 배포 | 백엔드를 새로 띄운다 |
| Nginx 502, 25~30초 | 배포 | 백엔드를 새로 띄운다 |
| Alloy could not transfer logs | 10분마다 | 소켓 프록시가 연결을 끊고 Alloy가 잇는다 |
| Loki 거절 | Alloy 재기동 뒤 2분 | 이미 보낸 시간대를 다시 보낸다 |
| 같은 제목 메일이 한 대화로 묶임 | Gmail | Gmail의 대화 묶기다 |

초기화는 약 35초, 배포 끊김은 30초 안이라 1분 주기 검사에 보통 한 번만 걸리고 두 번 연속 조건을 넘지 않는다. 다만 검사가 상태를 읽는 시각은 앞선 도커 호출만큼 늦어진다. 앞 검사가 25초 넘게 늦으면 두 번 잡혀 04:00 무렵이나 배포 중에 장애 메일이 오고 1~2분 뒤 회복 메일이 온다. 이 짝은 정상이다. 실패한 만료 스캔은 다음 주기에 다시 돌고, Alloy와 Loki 쪽에서 빠지는 로그는 없다. 묶인 메일은 각각 따로 왔다.

**메일 아래의 구독 해지 링크는 누르지 않는다.** 누르면 알림이 더 오지 않고, 다시 구독해 확인 메일을 눌러야 한다.

## 4. 배포가 중간에 끊겼을 때

**배포는 SSM Run Command가 2400초 안에 끝내지 못하면 서버의 infra/deploy.sh를 중간에 끊는다.** 서버 쪽 최악은 2100초(잠금 900초, 받기와 기동 300초씩을 새 판과 되돌린 판에서 두 번)라 보통은 닿지 않는다. 끊기면 코드, .env 태그, 컨테이너가 서로 다른 판일 수 있다.

| 순서 | 할 일 |
|---|---|
| 1 | 지금 판을 본다 |
| 2 | GitHub Actions의 deploy 실행 목록에서 마지막 성공 커밋을 찾는다 |
| 3 | 그 커밋으로 deploy.sh를 손으로 돌린다. 잠금은 끊긴 프로세스와 함께 풀렸다 |
| 4 | 사이트가 열리고 회복 메일이 오는지 본다 |

```sh
git rev-parse --short HEAD; grep O2O_IMAGE_TAG .env; docker compose ps
C=<마지막 성공 커밋>
git fetch -q origin $C && git show $C:infra/deploy.sh > /tmp/o2o-deploy.sh \
  && sh /tmp/o2o-deploy.sh $C
```

## 5. DB 백업과 복원 확인

**DB는 데모 데이터이고 매일 04:00에 처음 상태로 돌아가서 정기 백업은 두지 않는다.** 백업과 복원 절차는 2026-12-02에 서버에서 확인했다. 같은 MySQL 안의 임시 DB에 복원하고 표마다 행 수와 CHECKSUM TABLE이 같은지 봤다. 표 13개, 백업 0.4초 84KB, 복원 1.1초, 다름 0개였다.

비밀번호는 mysql 컨테이너 안의 환경 변수로만 쓴다. 아래 my 함수가 그 일을 한다.

```sh
my()   { docker compose exec -T mysql sh -c 'MYSQL_PWD="$MYSQL_ROOT_PASSWORD" mysql -uroot "$@"' sh "$@"; }
dump() { docker compose exec -T mysql sh -c 'MYSQL_PWD="$MYSQL_ROOT_PASSWORD" mysqldump -uroot \
           --single-transaction --routines --triggers --no-tablespaces "$MYSQL_DATABASE"'; }

dump > /var/tmp/o2o.sql                                      # 백업
my -e "CREATE DATABASE o2o_restore_test"
my o2o_restore_test < /var/tmp/o2o.sql                       # 임시 DB에 복원
my -e "CHECKSUM TABLE o2o.booking, o2o_restore_test.booking" # 표마다 비교
my -e "DROP DATABASE o2o_restore_test"
```

원래 DB로 되돌리려면 `docker compose stop backend` 뒤 원래 DB를 지우고 다시 만들어 백업을 부어 넣고 백엔드를 띄운다. 데모 데이터만 필요하면 infra/demo/reset.sh가 같은 일을 한다.

## 6. 알려진 위험과 한계

| 위험 | 알림 | 대응 |
|---|---|---|
| 방문자 쪽 인터넷 구간 | 안 봄 | 없음 |
| 컨테이너가 서버 권한 사용 | 안 봄 | 홉 제한을 1로 |
| 인증서 만료 2027-02-09 | cert-days | cron이 2027-01-10부터 갱신 |
| 계정 정지 2027-04-26 | 없음 | 그 전에 유료 전환이나 종료 |
| 메일 구독 해지 | 없음 | 해지 링크를 누르지 않는다 |

site-https는 AWS 안에서 나갔다 들어오므로 방문자 쪽에서 시드니까지 오는 구간은 보지 못한다. 그 구간을 보는 Route 53 상태 검사는 알림을 us-east-1에만 만들 수 있는데, 그 지역 쓰기가 조직 정책에 막혀 있다.

컨테이너 안에서도 메타데이터 토큰을 받아 서버 역할 o2o-ec2-role의 권한을 쓸 수 있다. 메타데이터 홉 제한을 1로 낮추면 막히지만 아직 낮추지 않았다.

무료 요금제는 2027-04-26이나 크레딧 소진 중 먼저 오는 때에 끝나고 계정이 정지된다. 모든 장애 메일이 SNS 구독 하나로 가므로 구독이 해지되면 Budgets 메일 말고는 오지 않는다.

## 7. 알림 설정 위치

| 자원 | 이름 | 설정 |
|---|---|---|
| SNS 주제 | o2o-alerts | 메일 구독 하나 |
| CloudWatch 경보 | o2o-server-down | StatusCheckFailed, 1분 두 번 중 두 번 |
| CloudWatch 경보 | o2o-alert-heartbeat | Heartbeat 합계 1 미만, 1분 다섯 번 중 다섯 번 |
| Budgets | o2o-monthly-usage | 월 10달러, 실제 80%, 예측 100% |
| IAM 인라인 정책 | o2o-publish-alerts | o2o-alerts에 Publish만 |
| IAM 인라인 정책 | o2o-put-heartbeat | O2O/Alert에 PutMetricData만 |
| cron | /etc/cron.d/ | o2o-alert, o2o-demo-reset, o2o-certbot-renew |

SNS와 두 경보는 시드니에, Budgets와 IAM은 전역에 있다. 두 경보는 데이터가 없으면 장애로 본다. 두 IAM 정책은 서버 역할 o2o-ec2-role에 붙어 있고, 예산은 크레딧 차감 전 금액이다.

### 설치와 설치 확인

**cron o2o-alert와 경보 o2o-alert-heartbeat는 확인 스크립트가 main에 들어온 뒤 손으로 한 번 만든다.** 경보를 cron보다 먼저 만들면 신호가 아직 없어 바로 울린다. 아래 확인 명령에서 파일이 없거나 경보가 빈 목록이면 아직 설치하지 않은 것이다.

```sh
# 서버에서 cron 등록
printf '%s\n' '# 서버 상태를 1분마다 보고 장애와 회복을 메일로 알린다. 이슈 250' \
  '* * * * * root cd /opt/o2o && sh infra/alert/check.sh >> /var/log/o2o-alert.log 2>&1' > /etc/cron.d/o2o-alert

# PC에서 신호 경보. <주제 ARN>은 aws sns list-topics로 본다
aws cloudwatch put-metric-alarm --profile o2o --region ap-southeast-2 --alarm-name o2o-alert-heartbeat \
  --namespace O2O/Alert --metric-name Heartbeat --statistic Sum --period 60 \
  --evaluation-periods 5 --datapoints-to-alarm 5 --threshold 1 --comparison-operator LessThanThreshold \
  --treat-missing-data breaching --alarm-actions <주제 ARN> --ok-actions <주제 ARN>
```

```sh
cat /etc/cron.d/o2o-alert                    # 서버. 없으면 미설치
aws cloudwatch describe-alarms --profile o2o --region ap-southeast-2 \
  --alarm-names o2o-alert-heartbeat --query 'MetricAlarms[].StateValue'   # PC. []이면 미설치, OK가 정상
```
