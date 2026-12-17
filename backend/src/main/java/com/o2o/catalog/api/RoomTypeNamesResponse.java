package com.o2o.catalog.api;

import java.util.List;

import com.o2o.catalog.domain.RoomTypeName;

/** 설계 근거: 11 응답 모델 RoomTypeNames와 RoomTypeName. 필드가 그 표 그대로다 */
public record RoomTypeNamesResponse(List<Item> items) {

    public record Item(String roomTypeId, String roomTypeName, String propertyName) {
    }

    static RoomTypeNamesResponse from(List<RoomTypeName> names) {
        return new RoomTypeNamesResponse(names.stream()
                .map((name) -> new Item(name.roomTypeId().value(), name.roomTypeName(), name.propertyName()))
                .toList());
    }
}
