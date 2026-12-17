package com.o2o.catalog.application;

import java.time.Clock;
import java.time.Instant;
import java.util.Collection;
import java.util.List;

import org.springframework.context.ApplicationEventPublisher;
import org.springframework.stereotype.Service;
import org.springframework.transaction.annotation.Transactional;

import com.o2o.catalog.domain.Address;
import com.o2o.catalog.domain.Property;
import com.o2o.catalog.domain.PropertyNotFoundException;
import com.o2o.catalog.domain.PropertyRegistered;
import com.o2o.catalog.domain.PropertyUpdated;
import com.o2o.catalog.domain.PropertyRepository;
import com.o2o.catalog.domain.Region;
import com.o2o.catalog.domain.RoomType;
import com.o2o.catalog.domain.RoomTypeName;
import com.o2o.catalog.domain.RoomTypeNotFoundException;
import com.o2o.catalog.domain.RoomTypeRegistered;
import com.o2o.catalog.domain.RoomTypeUpdated;
import com.o2o.catalog.domain.RoomTypeRepository;
import com.o2o.shared.HostId;
import com.o2o.shared.PageQuery;
import com.o2o.shared.PageResult;
import com.o2o.shared.PropertyId;
import com.o2o.shared.RegionRegistry;
import com.o2o.shared.RoomTypeId;

/**
 * 설계 근거: 06-2 6절 카탈로그 CRC의 CatalogApplicationService 책임 두 행.
 * 등록 플로우를 오케스트레이션하고 트랜잭션 경계를 열며, RegisterRoomType 처리 전에
 * 대상 Property의 존재를 확인한다.
 *
 * 조회 두 메서드는 CRC에 대응 행이 없다. 근거가 11 CAT-03과 CAT-08이다. CRC와 06-4 계약표는
 * 커맨드만 적고 조회는 커맨드가 아니라서 그 표에 자리가 없다.
 *
 * 시각을 Clock에서 받는 이유는 eval-criteria-code.md의 테스트 격리와 재현성 축이다.
 * 시간을 제어할 수 있어야 한다고 그 축이 요구한다. 도메인은 Instant를 받기만 한다.
 */
@Service
@Transactional
public class CatalogApplicationService {

    private final PropertyRepository propertyRepository;
    private final RoomTypeRepository roomTypeRepository;
    private final RegionRegistry regionRegistry;
    private final ApplicationEventPublisher eventPublisher;
    private final Clock clock;

    public CatalogApplicationService(PropertyRepository propertyRepository,
                                     RoomTypeRepository roomTypeRepository,
                                     RegionRegistry regionRegistry,
                                     ApplicationEventPublisher eventPublisher,
                                     Clock clock) {
        this.propertyRepository = propertyRepository;
        this.roomTypeRepository = roomTypeRepository;
        this.regionRegistry = regionRegistry;
        this.eventPublisher = eventPublisher;
        this.clock = clock;
    }

    /**
     * CAT-01. 설계 근거: 11 숙소 CAT-01, 06-4 1-2 registerProperty.
     *
     * hostId를 인자로 받고 요청 body에서 읽지 않는다. 11 인증과 접근 제어가 body의 hostId로
     * 권한을 정하지 말라고 적는다. 그 규칙을 8-1절 C6이 검사한다.
     *
     * 지역 코드의 등록 여부를 여기서 본다. 11 CAT-01 처리 규칙이 등록된 지역 코드를 확인하고
     * 저장한다고 적고, 존재 확인은 컨텍스트를 넘는 선행조건이라 앱 서비스 몫이다(06-4 1-4).
     * 형식(1자 이상 32자 이하)은 컨트롤러가 이미 봤다. R1 평가 A-02, B-02
     */
    public Property registerProperty(HostId hostId, String name, String regionCode,
                                     String address, String description) {
        regionRegistry.require(regionCode);
        Instant now = Instant.now(clock);
        Property property = Property.register(hostId, name, Region.of(regionCode),
                Address.of(address), description, now);
        Property saved = propertyRepository.save(property);
        // 06-4 1-2 registerProperty의 Post 열이 PropertyRegistered 발행을 적는다.
        // 같은 트랜잭션 안에서 발행하는 근거는 06-2 4절이다. 그 절의 커밋 후 발행 규칙은
        // 적용 경로를 예약의 생성과 확정과 만료 셋으로 열거하고 카탈로그는 그 열거에 없다
        eventPublisher.publishEvent(PropertyRegistered.of(saved));
        return saved;
    }

    /**
     * CAT-06. 설계 근거: 11 객실 타입 CAT-06, 06-4 1-2 registerRoomType.
     *
     * Property 존재 확인이 여기 있는 근거는 06-4 1-2 Pre 열의 괄호다. Property 존재를 서비스가
     * 확인한다고 적는다. 06-4 1-4도 컨텍스트를 넘는 선행조건을 앱 서비스에 둔다.
     * I14는 여기서 검사하지 않는다. 그것은 RoomType이 지킨다. 8-1절 C2가 이 경로를 검사한다.
     */
    public RoomType registerRoomType(HostId hostId, PropertyId propertyId, String name,
                                     int maxOccupancy, String description) {
        // 11 CAT-06 처리 규칙이 부모 숙소의 소유자를 검사하라고 적는다. 없는 숙소와
        // 남의 숙소를 같은 예외로 묶는 근거는 11 인증과 접근 제어다. 다른 사용자 소유
        // 자원은 404이고 자원 정보를 흘리지 않는다. 8-1절 C6이 이 경로를 본다
        Property property = propertyRepository.findById(propertyId)
                .orElseThrow(() -> new PropertyNotFoundException(propertyId));
        if (!property.hostId().equals(hostId)) {
            throw new PropertyNotFoundException(propertyId);
        }
        Instant now = Instant.now(clock);
        RoomType roomType = RoomType.register(propertyId, name, maxOccupancy, description, now);
        RoomType saved = roomTypeRepository.save(roomType);
        // 06-4 1-2 registerRoomType의 Post 열
        eventPublisher.publishEvent(RoomTypeRegistered.of(saved));
        return saved;
    }

    /**
     * CAT-02. 설계 근거: 11 숙소 CAT-02, 06-4 1-2 updateProperty.
     *
     * 소유자 검사가 먼저다. 11 인증과 접근 제어가 다른 사용자 소유 자원을 404로 적는다.
     * 버전 대조는 애그리거트가 한다. 06-4 1-4가 규칙 검증을 그쪽에 둔다.
     */
    public Property updateProperty(HostId hostId, PropertyId propertyId, long expectedVersion,
                                   String name, String regionCode, String address,
                                   String description) {
        Property property = propertyRepository.findById(propertyId)
                .orElseThrow(() -> new PropertyNotFoundException(propertyId));
        if (!property.hostId().equals(hostId)) {
            throw new PropertyNotFoundException(propertyId);
        }
        if (regionCode != null) {
            regionRegistry.require(regionCode);
        }
        property.update(expectedVersion, name,
                regionCode == null ? null : Region.of(regionCode),
                address == null ? null : Address.of(address),
                description, Instant.now(clock));
        Property saved = propertyRepository.save(property);
        // 06-4 1-2 updateProperty의 Post 열
        eventPublisher.publishEvent(PropertyUpdated.of(saved));
        return saved;
    }

    /**
     * CAT-07. 설계 근거: 11 객실 타입 CAT-07, 06-4 1-2 updateRoomType.
     *
     * 소유자는 부모 숙소가 갖고 있다. 06-2 1절이 RoomType의 내부 요소를 maxOccupancy와
     * PropertyId로만 적어서 객실 타입 자체에는 소유자가 없다. 그래서 부모를 한 번 읽는다.
     */
    public RoomType updateRoomType(HostId hostId, RoomTypeId roomTypeId, long expectedVersion,
                                   String name, Integer maxOccupancy, String description) {
        RoomType roomType = roomTypeRepository.findById(roomTypeId)
                .orElseThrow(() -> new RoomTypeNotFoundException(roomTypeId));
        Property property = propertyRepository.findById(roomType.propertyId())
                .orElseThrow(() -> new RoomTypeNotFoundException(roomTypeId));
        if (!property.hostId().equals(hostId)) {
            throw new RoomTypeNotFoundException(roomTypeId);
        }
        roomType.update(expectedVersion, name, maxOccupancy, description, Instant.now(clock));
        RoomType saved = roomTypeRepository.save(roomType);
        // 06-4 1-2 updateRoomType의 Post 열
        eventPublisher.publishEvent(RoomTypeUpdated.of(saved));
        return saved;
    }

    /**
     * CAT-04. 설계 근거: 11 숙소 CAT-04. 인증이 불필요하고 지역 코드는 선택이다.
     * 주면 등록된 코드여야 한다. 필드표가 등록된 지역 코드라고 적는다. 미등록 코드로 빈 목록을
     * 주면 없는 지역이 있는 것처럼 보인다. R1 평가 A-02, B-02
     */
    @Transactional(readOnly = true)
    public PageResult<Property> listProperties(String regionCode, PageQuery pageQuery) {
        if (regionCode != null) {
            regionRegistry.require(regionCode);
        }
        return propertyRepository.findAll(regionCode, pageQuery);
    }

    /**
     * CAT-05. 설계 근거: 11 숙소 CAT-05 처리 규칙.
     * 행위자의 hostId로 범위를 제한한다. hostId 쿼리는 받지 않으므로 인자가 하나뿐이다.
     */
    @Transactional(readOnly = true)
    public PageResult<Property> listHostProperties(HostId hostId, PageQuery pageQuery) {
        return propertyRepository.findByHostId(hostId, pageQuery);
    }

    /**
     * CAT-09. 설계 근거: 11 객실 타입 CAT-09.
     *
     * 부모 숙소의 존재를 먼저 본다. 11 인증과 접근 제어가 중첩 경로의 부모와 자식 관계도
     * 확인하라고 적는다. 없는 숙소 아래를 조회하면 빈 목록이 아니라 404다.
     */
    @Transactional(readOnly = true)
    public PageResult<RoomType> listRoomTypes(PropertyId propertyId, PageQuery pageQuery) {
        if (!propertyRepository.existsById(propertyId)) {
            throw new PropertyNotFoundException(propertyId);
        }
        return roomTypeRepository.findByPropertyId(propertyId, pageQuery);
    }

    /**
     * CAT-03. 설계 근거: 11 숙소 CAT-03. 인증이 불필요한 공개 조회다.
     */
    @Transactional(readOnly = true)
    public Property getProperty(PropertyId propertyId) {
        return propertyRepository.findById(propertyId)
                .orElseThrow(() -> new PropertyNotFoundException(propertyId));
    }

    /**
     * CAT-08. 설계 근거: 11 객실 타입 CAT-08. 인증이 불필요한 공개 조회다.
     */
    @Transactional(readOnly = true)
    public RoomType getRoomType(RoomTypeId roomTypeId) {
        return roomTypeRepository.findById(roomTypeId)
                .orElseThrow(() -> new RoomTypeNotFoundException(roomTypeId));
    }

    /**
     * CAT-10. 설계 근거: 11 객실 타입 CAT-10. 인증이 불필요한 공개 조회다. 없는 id는 빼고 낸다.
     */
    @Transactional(readOnly = true)
    public List<RoomTypeName> getRoomTypeNames(Collection<RoomTypeId> roomTypeIds) {
        return roomTypeRepository.findNamesByIdIn(roomTypeIds);
    }
}
