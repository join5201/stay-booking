# document/

최초 작성: 2026-09-08
최종 갱신: 2026-12-22 (읽는 순서, 설계 기록 안내, 문서별 링크)

O2O 숙박 예약 서비스의 기획, 설계, API 문서를 모은 폴더다.

## 처음 읽는 순서 (2026-12-22)

1. [기획서](00-o2o-product-plan.md): 누가 쓰고 무엇을 할 수 있는 서비스인지
2. [기능 목록](02-o2o-feature-list.md): 어떤 기능이 있고 예약, 결제, 취소를 어떤 규칙으로 처리하는지
3. [설계 요약](06-6-o2o-design-digest.md): 도메인을 어떻게 나누고 무엇을 함께 저장하는지
4. [API 명세](11-o2o-api-spec.md): 요청, 응답, 오류와 처리 규칙

코드의 규칙이 바뀌면 이 네 문서를 함께 고친다.

## 설계 과정의 기록 (2026-12-22)

아래 문서는 설계하던 때의 판단과 근거를 남긴 기록이라 지금 코드와 다른 곳이 있다. 크게 다른 점은 둘이다.

- 결제 승인과 만료가 겹치면 승인을 기록한 시각으로 가른다. 기록에는 처리 순서로 가르는 예전 기준이 남아 있다.
- 후속이 남은 결제를 찾는 순찰 정책과 정산 표식은 설계만 하고 만들지 않았다.

| 단계 | 문서 |
|---|---|
| 계획 | [설계 진행 계획](01-o2o-ddd-plan.md). 단계별 결과와 고른 선택지는 지금 기준으로 적었다 |
| 이벤트와 커맨드 | [이벤트 스토밍](03-o2o-event-storming.md), [보드 범례](06-o2o-board-legend.md), [커맨드와 액터](04-o2o-commands-actors.md), [정책](04-5-o2o-policies-draft.md) |
| 용어와 경계 | [용어 충돌](05-1-o2o-ubiquitous-language.md), [바운디드 컨텍스트](05-2-o2o-bounded-contexts.md), [용어 사전](05-3-o2o-glossary.md), [용어 사전 첫 판](05-o2o-glossary.md), [컨텍스트 맵](06-1-o2o-context-map.md) |
| 애그리거트 | [애그리거트](06-2-o2o-aggregates.md), [설명](06-2-o2o-aggregates-explained.md), [검증 기록](06-3-o2o-aggregates-blind-review.md) |
| 계약 | [DbC 계약과 정책](06-4-o2o-contracts.md), [설명](06-4-o2o-contracts-explained.md), [검증 기록](06-5-o2o-contracts-blind-review.md) |
| 검토 | [문서 검토와 수정 내역](12-o2o-document-review.md). 안의 링크는 폴더를 옮기기 전 경로라 열리지 않는다 |
| 조사 | [O2O 서비스 형태](o2o-service-types.md), [공간과 숙박 서비스 형태](o2o-space-stay-types.md) |

images/에는 기획서의 그림과 Excalidraw 원본이 있다.

## 다른 폴더와의 경계 (2026-12-22)

서비스를 설명하는 문서만 여기에 둔다. AI 도구로 일하는 방식과 평가 기록은 [harness/](../harness/README.md)에 있다.
