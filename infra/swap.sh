#!/bin/sh
# 서버에 스왑 2GB를 켠다 (이슈 250 일곱째 항목 준비)
#
# 왜 이 파일이 필요한가: 서버는 2GB이고 스왑이 없다. 메모리가 넘치면 리눅스가 가장 큰 프로그램(MySQL이나 백엔드)을
# 강제로 죽인다. 스왑이 있으면 느려질 뿐 죽지 않는다. 블루 그린으로 백엔드 둘이 잠깐 같이 뜨는 순간도 받친다.
# swappiness 10은 RAM을 먼저 쓰고 모자랄 때만 스왑으로 넘기라는 뜻이다(기본 60).
# 여러 번 돌려도 같다. 이미 켜져 있으면 파일을 다시 만들지 않는다. 파일은 임시 이름으로 다 만든 뒤 바꿔 달아서,
# 중간에 실패해도 반쯤 만든 /swapfile이 남지 않는다.
#
# 실행 예시 (서버, root)
#   sh infra/swap.sh
#
# 실패 시 출력 예시
#   dd: error writing '/swapfile.tmp': No space left on device
#     디스크 여유가 2GB보다 적다. df -h / 로 보고 비운 뒤 다시 돌린다. 남은 임시 파일은 덮어쓴다
#   swapon: /swapfile: insecure permissions 0644
#     권한이 600이 아니다. chmod 600 /swapfile 뒤 다시 돌린다
set -eu

SWAP=/swapfile

if swapon --show=NAME --noheadings | grep -qx "$SWAP"; then
  echo "스왑 이미 켜져 있음"
else
  if [ ! -f "$SWAP" ]; then
    dd if=/dev/zero of="$SWAP.tmp" bs=1M count=2048 status=none
    chmod 600 "$SWAP.tmp"
    mkswap "$SWAP.tmp" > /dev/null
    mv "$SWAP.tmp" "$SWAP"
  fi
  swapon "$SWAP"
fi

# 재부팅 뒤에도 켜지게
grep -q "^$SWAP " /etc/fstab || echo "$SWAP none swap defaults 0 0" >> /etc/fstab
echo "vm.swappiness=10" > /etc/sysctl.d/90-o2o-swap.conf
sysctl -q -p /etc/sysctl.d/90-o2o-swap.conf

swapon --show
echo "swappiness $(cat /proc/sys/vm/swappiness)"
