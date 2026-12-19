-- 만료 스캔이 읽는 예약 표의 인덱스 (이슈 277)
--
-- 왜 이 파일이 필요한가: 만료 스캔은 1초마다 결제 대기(HELD) 중 만료 시각이 지난 예약을 찾는다
-- (BookingJpaRepository.findDueIds). 예약 표에는 기본 키와 (user_id, idempotency_key) 말고 인덱스가 없어
-- 대기가 0건이어도 매번 표 전체를 훑고 정렬한다. 예약은 지우지 않고 쌓이므로 훑는 양이 건수만큼 는다.
-- 2026-12-17 측정 DB(예약 90,000건)에서 한 번에 90,001행을 읽고 34~38ms였다.
--
-- 칸 순서는 등호 조건인 status가 먼저, 범위 조건인 expires_at이 나중이다. InnoDB secondary index는
-- 끝에 기본 키 id를 품으므로 where status = ? and expires_at <= ? order by expires_at, id를 정렬 없이 따르고,
-- 고르는 칸이 id뿐이라 표로 돌아가지 않는다(covering index). 같은 측정 DB에서 기한 지난 대기만 읽고 0.18~0.27ms였다.
-- (expires_at)만 두면 끝난 예약도 만료 시각이 남아 모든 행이 걸리고 행마다 표로 돌아가 607~637ms로 더 느렸다.
-- (expires_at, status)는 앞 칸이 범위라 모두 훑어 31ms였다.
--
-- 비용: 상태가 바뀔 때 인덱스도 고쳐 확정 저장 한 건이 약 0.8ms 늘었다. 예약 90,000건에 약 6.6MB.

CREATE INDEX `idx_booking_status_expires_at` ON `booking` (`status`, `expires_at`);
