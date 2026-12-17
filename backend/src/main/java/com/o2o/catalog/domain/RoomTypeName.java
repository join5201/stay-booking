package com.o2o.catalog.domain;

import com.o2o.shared.RoomTypeId;

/**
 * CAT-10 객실 타입 이름과 부모 숙소 이름. 설계 근거: 11 응답 모델 RoomTypeName.
 *
 * 애그리거트가 아니라 읽기 전용 값이다. 목록 화면이 줄마다 CAT-03과 CAT-08을 부르지 않고 이름을 한
 * 번에 얻는다.
 */
public record RoomTypeName(RoomTypeId roomTypeId, String roomTypeName, String propertyName) {

    /** 조회 결과의 컬럼 값을 도메인 값으로 옮긴다. JPQL 생성자 표현식이 부른다 */
    public RoomTypeName(String roomTypeId, String roomTypeName, String propertyName) {
        this(RoomTypeId.of(roomTypeId), roomTypeName, propertyName);
    }
}
