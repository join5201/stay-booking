package com.o2o.booking.api;

import com.o2o.booking.domain.BookingSummary;

/**
 * 응답 모델 BookingSummary. 설계 근거: 11 응답 모델 BookingSummary의 열 필드 그대로(BN1). 이름과
 * 형식은 BookingResponse와 같다. totalAmount와 currency는 Booking의 priceSnapshot 안 값이다.
 */
public record BookingSummaryResponse(
        String id,
        String propertyId,
        String roomTypeId,
        String checkIn,
        String checkOut,
        int guestCount,
        String status,
        long totalAmount,
        String currency,
        String createdAt) {

    static BookingSummaryResponse from(BookingSummary booking) {
        return new BookingSummaryResponse(
                booking.id().value(),
                booking.propertyId().value(),
                booking.roomTypeId().value(),
                ApiFormat.date(booking.period().checkIn()),
                ApiFormat.date(booking.period().checkOut()),
                booking.userCount(),
                booking.status().name(),
                booking.totalAmount(),
                booking.currency(),
                ApiFormat.time(booking.createdAt()));
    }
}
