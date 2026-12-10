# BYO AKS 소개 장표(3장) 설계

- 작성일: 2026-12-10
- 크기: 작은 작업(짧은 설계)

## 의도

Foundry Hosted Agent on your own AKS(BYO AKS)를 처음 접하는 엔지니어가 "무엇이고, 왜 쓰고, 어떻게 연결되는지"를 이해하도록 돕는 기술 장표 3장.

- 목표: 개념(Foundry는 관리·호출, 내 AKS는 실행), 이점, 구성 요소와 호출 흐름을 3장 안에서 이해시킨다.
- 비목표: 설치 절차, 명령어, 비용 산정, 고객 제안·영업 메시지(실습 가이드 README와 01\~07장이 담당).
- 반목표: preview 제약을 숨기거나 공식 문서·검증에 없는 이점을 주장하는 것.

## 방식 (Approaches)

| 방식 | 장점 | 단점 |
| --- | --- | --- |
| **A. msdeck으로 3장 모두 제작 (선택)** | Microsoft 스타일, 도형·아이콘으로 그린 아키텍처를 PowerPoint에서 바로 수정 가능, 3장에 맞는 가벼운 작업 | — |
| B. azure-tech-deck(Azure Foundation 스타일)을 3장으로 축소 | 기존 고객 장표와 디자인 통일 | 약 50장용 절차라 3장에는 과함 |
| C. 아키텍처만 azure-arch 이미지 | 아이콘·선 정리가 가장 깔끔 | PowerPoint 안에서 수정 불가(draw.io에서 수정) |

사용자가 A를 선택했다.

## 장표 구성

1. **소개 — Hosted agent on your own AKS란?**
   - 한 줄 정의: Foundry Agent Service를 관리·호출 plane으로 유지하면서, hosted agent 컨테이너를 고객이 관리하는 AKS(Kata 격리 sandbox 노드 풀)에서 실행.
   - 기본 hosted agent(Microsoft 관리 인프라에서 실행)와 BYO AKS 비교: 실행 위치, 네트워크·ID·Storage·ACR 소유자.
   - 공동 운영 모델(공식 문서 표): Microsoft 관리(Agent Service, Foundry 구성 요소 배포·업데이트, 호출 라우팅, 서비스 상태) vs 고객 관리(클러스터·노드 풀·버전, VNet·DNS·방화벽·PE, 관리 ID·역할·Storage·ACR, 에이전트 코드·용량·모니터링).
   - preview 표시.
2. **이점 — 왜 내 AKS에서 실행하나?**
   - 공식 문서의 4가지 이유를 카드 4개로 제시하고, 각 카드에 이 저장소 검증에서 확인한 근거 한 줄을 붙인다.
     - 기존 Kubernetes 거버넌스 경계 안에서 실행 → 세션 Pod가 `kata-vm-isolation`으로 sandbox 노드에서 실행(V1).
     - 고객 관리 네트워크·ID·Storage·ACR → Blob private endpoint로 세션 스냅샷(V2), workload MI·agent instance identity, egress 정책 Audit→Enforced.
     - 기존 AKS 용량·정책·모니터링 관행 재사용 → sandbox 노드 풀 스케일링(V4), App Insights trace(V3).
     - 배포·호출·구성 요소 관리는 Foundry 유지 → `az rest`/`azd`로 버전 생성·호출, Foundry 포털에서 확인.
   - 하단에 고려사항 한 줄: preview(일부 기능 차이), 노드 축소 시 활성 세션 503, Enforced 시 모델 경로 직접 허용 필요.
3. **아키텍처 — 구성 요소와 호출 흐름**
   - Foundry(Korea Central: 계정·프로젝트, 모델)와 고객 구독(AKS: system 풀, sandbox 풀의 `foundry-system` 구성 요소와 세션 Pod, ACR, Storage+PE, App Insights, 관리 ID 3종)을 경계로 나눠 그린다.
   - 번호 흐름: ① 이미지 빌드·버전 생성 ② 클라이언트 호출 → Agent Service ③ 클러스터로 라우팅 ④ Kata sandbox 세션 Pod 실행 ⑤ egress 프록시를 거쳐 모델 호출 ⑥ 세션 스냅샷 → Blob(PE) ⑦ 텔레메트리 → 수집기 → App Insights.
   - 근거: README 아키텍처 mermaid, 03장 연결 구조, 06장 egress 프록시.

## 정한 사항

- 언어는 한국어, 제품명·API·리소스 이름은 영어 그대로.
- 수치·주장은 공식 Learn 문서(2026-12-03 갱신)와 이 저장소의 검증 결과(2026-12-05\~08, Korea Central)만 근거로 쓴다. 각 장 하단에 출처 표기.
- 민감 정보(구독·계정 이름, 접미사, ID)는 넣지 않는다.

## 빌더에게 맡기는 사항 (내 판단)

- 산출물 위치: 저장소 `slides/byoaks-intro.pptx` (사용자가 다른 위치를 원하면 변경).
- msdeck의 기본 템플릿·색상, 아이콘 선택, 장표 안 정확한 배치와 글자 크기.
- 발표자 노트에 각 장 설명 2\~3문장을 넣는다.
- 렌더링 이미지로 시각 QA(겹침·잘림 확인).
