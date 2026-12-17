package com.o2o.booking.domain;

import java.time.Instant;
import java.time.LocalDate;

import com.o2o.shared.PropertyId;
import com.o2o.shared.RoomTypeId;

/**
 * BOOK-02 목록 한 줄. 설계 근거: 11 응답 모델 BookingSummary. 목록 화면이 쓰는 값만 든다.
 *
 * 애그리거트가 아니라 읽기 전용 값이다. 목록에서 Booking을 읽으면 EAGER인 날짜별 금액이 예약마다
 * 조회 하나를 더 낸다. 이 값은 booking 표 한 줄로 채워진다. 상태를 바꾸는 쪽은 Booking을 쓴다.
 */
public record BookingSummary(
        BookingId id,
        PropertyId propertyId,
        RoomTypeId roomTypeId,
        StayPeriod period,
        int userCount,
        BookingStatus status,
        long totalAmount,
        String currency,
        Instant createdAt) {

    /** 조회 결과의 컬럼 값을 도메인 값으로 옮긴다. JPQL 생성자 표현식이 부른다 */
    public BookingSummary(String id, String propertyId, String roomTypeId, LocalDate checkIn,
                          LocalDate checkOut, int userCount, BookingStatus status,
                          long totalAmount, String currency, Instant createdAt) {
        this(BookingId.of(id), PropertyId.of(propertyId), RoomTypeId.of(roomTypeId),
                new StayPeriod(checkIn, checkOut), userCount, status, totalAmount, currency, createdAt);
    }
}
