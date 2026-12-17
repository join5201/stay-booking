package com.o2o.catalog.infrastructure;

import java.util.Collection;
import java.util.List;

import org.springframework.data.domain.Page;
import org.springframework.data.domain.Pageable;
import org.springframework.data.jpa.repository.JpaRepository;
import org.springframework.data.jpa.repository.Query;
import org.springframework.data.repository.query.Param;

import com.o2o.catalog.domain.RoomType;
import com.o2o.catalog.domain.RoomTypeName;

/**
 * 설계 근거: 06-4 1-4의 유일성과 무결성은 DB. PropertyJpaRepository와 같은 성격이다.
 */
public interface RoomTypeJpaRepository extends JpaRepository<RoomType, String> {

    @Query("select r from RoomType r where r.propertyId = :propertyId")
    Page<RoomType> findAllByPropertyId(@Param("propertyId") String propertyId, Pageable pageable);

    // SEARCH-01. 쪽 없는 숙소 읽기. 정렬을 JPQL에 박는다. 2026-09-12 추가
    @Query("select r from RoomType r where r.propertyId = :propertyId order by r.id")
    List<RoomType> findAllByPropertyId(@Param("propertyId") String propertyId);

    // SEARCH-01. 여러 숙소를 한 번에. 이슈 223
    @Query("select r from RoomType r where r.propertyId in :propertyIds order by r.propertyId, r.id")
    List<RoomType> findAllByPropertyIdIn(@Param("propertyIds") Collection<String> propertyIds);

    // CAT-10. 이름만 고른다. 숙소와 객실 타입은 id로만 이어져 있어 조인 조건을 적는다
    @Query("select new com.o2o.catalog.domain.RoomTypeName(r.id, r.name, p.name) "
            + "from RoomType r join Property p on p.id = r.propertyId "
            + "where r.id in :roomTypeIds order by r.id")
    List<RoomTypeName> findNamesByIdIn(@Param("roomTypeIds") Collection<String> roomTypeIds);
}
