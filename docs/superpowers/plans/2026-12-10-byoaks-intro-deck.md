# BYO AKS 소개 장표(3장) 구현 계획

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** BYO AKS를 처음 접하는 엔지니어용 기술 장표 3장(소개·이점·아키텍처)을 msdeck으로 만들어 편집 가능한 PPTX로 저장한다.

**Architecture:** msdeck YAML 스펙 한 파일(`slides/byoaks-intro.yaml`)이 원본이고, `msdeck build --render --lint`로 PPTX·발표 스크립트·렌더 PNG를 만든다. 장표는 cards/table/diagram 블록과 Azure 아이콘으로 구성하고, 렌더 PNG로 시각 QA를 반복한다.

**Tech Stack:** msdeck 0.11 CLI(`%USERPROFILE%\.msdeck\bin\msdeck.cmd`, 없으면 `C:\Users\jungwoonlee\.copilot\installed-plugins\msdeck\msdeck\bin\msdeck.cmd`), PowerShell 7, Pester(기존 문서 테스트).

**Spec:** `docs/superpowers/specs/2026-12-10-byoaks-intro-deck-design.md`

## Global Constraints

- 정확히 3장(표지·마무리 없음): `deck.mode: fit`, `deck.target_slides: 3`, `deck.story: off`. (내 판단: 사용자가 3장 구성을 지정)
- `deck.level: L200`(처음 접하는 엔지니어, 구성 요소·동작 이해), `deck.theme: light`(흰 배경, 사용자 요청으로 dark에서 변경).
- 한국어 본문, 제품명·API·리소스 이름은 영어 그대로.
- 수치·주장은 공식 Learn 문서(2026-12-03 갱신)와 이 저장소 검증 결과(2026-12-05\~08, Korea Central)만 근거로 쓴다. 출처는 각 장 `source:`(발표자 노트)에 넣는다.
- 민감 정보(구독·계정 이름, 접미사, GUID)는 넣지 않는다.
- 발표자 노트(`notes:`)를 3장 모두 구어체로 쓴다(L200 기준 380자 이상).
- 산출물: `slides/byoaks-intro.yaml`, `slides/byoaks-intro.pptx`, `slides/byoaks-intro.script.md`. 렌더 PNG 등 빌드 부산물은 `.gitignore`로 제외.

## Review Focus

1. 한국어 카드·표 셀이 L200 최소 글자 크기(본문 12pt, 라벨 10.5pt)에서 잘리거나 넘침 → lint 오류 0, 렌더 PNG에서 잘린 글자 없음 (Task 1·2 검증 단계).
2. 아키텍처 화살표가 상자·라벨·경계선을 관통 → `diagram-*` lint 0건 (Task 2).
3. 출처에 없는 주장(특히 "기본 hosted agent" 비교 행) → 각 문장을 Learn 문서·저장소 문서 줄과 대조 (Task 1 Step 1).
4. 민감 정보 유출 → `slides/`에 2차 민감정보 git grep 실행, 결과 없음 (Task 3).
5. 렌더 PNG와 실제 PowerPoint 표시 차이(아이콘 누락) → `msdeck inspect`로 아이콘 그림 개체 존재 확인 (Task 2).

---

### Task 1: 1·2장(소개, 이점) 스펙과 빌드

**Files:**
- Create: `slides/byoaks-intro.yaml`
- Modify: `.gitignore` (빌드 부산물 폴더 추가)

**Interfaces:**
- Produces: `slides/byoaks-intro.yaml`의 `deck` 블록과 `slides[0]`, `slides[1]`. Task 2가 `slides[2]`를 추가한다.

- [ ] **Step 1: 사실 확인**

  [Learn 개념 문서](https://learn.microsoft.com/en-us/azure/foundry/agents/concepts/hosted-agent-own-aks)의 "Why host…", "Co-owned operating model" 표, [Feature availability](https://learn.microsoft.com/en-us/azure/foundry/agents/concepts/hosted-agent-own-aks-feature-availability)를 다시 읽는다. "기본 hosted agent는 Microsoft 관리 인프라에서 실행"이라는 비교 문장이 문서로 뒷받침되지 않으면 그 행을 빼고 공동 운영 표만 쓴다.

- [ ] **Step 2: `deck` 블록과 1장 작성**

  `deck`: `title: Foundry Hosted Agent on your own AKS`, Global Constraints 값, `font_ea` 기본.
  1장 `layout: content`, `title: Hosted agent on your own AKS란?`, `subtitle`은 한 줄 정의("Foundry가 관리·호출을 맡고, 에이전트 컨테이너는 내 AKS의 Kata 격리 노드에서 실행"), `kicker: Preview`.
  블록: 왼쪽(cols 1-5) 정의 카드 2개(Foundry = 관리·호출 plane / 내 AKS = 실행 plane), 오른쪽(cols 6-12) `table` 공동 운영 모델 2열(Microsoft 관리 / 고객 관리) 4행을 공식 표 그대로 한국어로 옮긴다.
  `source`: Learn 개념 문서 URL.

- [ ] **Step 3: 2장 작성**

  `title: 왜 내 AKS에서 실행하나?`, `subtitle`: 기존 AKS 거버넌스·네트워크·운영 관행 안에서 hosted agent 실행.
  `cards`(4개, `style: accent-top`, 아이콘 포함): 공식 이유 4가지를 제목으로, 본문에 검증 근거 한 줄씩:
  1. 기존 Kubernetes 거버넌스 경계 → 세션 Pod가 `kata-vm-isolation`으로 sandbox 노드에서 실행(07장 V1)
  2. 고객 관리 네트워크·ID·Storage·ACR → Blob private endpoint 스냅샷(V2), workload MI·agent identity, egress Audit→Enforced(06장)
  3. 기존 용량·정책·모니터링 재사용 → sandbox 노드 풀 1→2→1 스케일(V4), App Insights trace(V3)
  4. 배포·호출·구성 요소 관리는 Foundry → `az rest`/`azd`로 버전 생성·호출, Foundry 포털 표시(04장)
  아래 `callout` 한 줄: "고려사항 — preview(일부 기능 차이), 노드 축소 시 그 노드의 활성 세션은 HTTP 503, Enforced에서는 모델 경로(`/openai/*`) 직접 허용 필요".
  `source`: Learn 문서 + README 검증 결과 요약.

- [ ] **Step 4: 빌드·린트**

  Run: `& $msdeck build slides\byoaks-intro.yaml --render --lint`
  Expected: PPTX 생성, lint error 0. 실제 결함인 warning은 고친다(`slide-count`는 Task 2 전까지 예상 경고). 빌드가 만든 렌더 폴더를 `.gitignore`에 추가한다.

- [ ] **Step 5: 시각 QA**

  1·2장 PNG를 열어 잘림·겹침·빈 영역·카드 높이 불일치를 확인하고 고친 뒤 재빌드한다.

- [ ] **Step 6: Commit** — `slides/byoaks-intro.yaml`, `.gitignore` (메시지: "slides: BYO AKS 소개 장표 1·2장")

### Task 2: 3장(아키텍처) 다이어그램

**Files:**
- Modify: `slides/byoaks-intro.yaml` (`slides[2]` 추가)

**Interfaces:**
- Consumes: Task 1의 `deck` 블록.

- [ ] **Step 1: 아이콘 이름 조회**

  `& $msdeck icons "<query>"`로 AI Foundry, Kubernetes Services, Container Registries, Storage Accounts, Private Endpoints, Application Insights, Managed Identities, 사용자(fluent) 아이콘 이름을 찾는다.

- [ ] **Step 2: 3장 작성**

  `title: 구성 요소와 호출 흐름`, `subtitle`: Foundry는 라우팅, 실행·데이터는 내 구독.
  `diagram` 그룹: `Foundry (Korea Central)` 영역(계정·프로젝트, 모델 `gpt-oss-120b`), `고객 구독 (Korea Central)` 영역 안에 AKS 경계와 `sandbox 노드 풀 (Kata)` 하위 경계, 그 밖에 ACR·Storage(+PE)·App Insights·관리 ID.
  노드: 개발자/클라이언트, Agent Service, `foundry-system`(router·controller·egress 프록시·텔레메트리 수집기를 `sub`로), 세션 Pod(`kata-vm-isolation`), 모델, ACR, Storage, App Insights, 관리 ID(hosting·workload·agent identity를 `sub`로).
  번호 흐름(edge label + `step`): ① 이미지 빌드·버전 생성 ② 호출 → Agent Service ③ 클러스터로 라우팅 ④ sandbox 세션 Pod 실행 ⑤ egress 프록시 경유 모델 호출 ⑥ 세션 스냅샷 → Blob(PE) ⑦ 텔레메트리 → 수집기 → App Insights.
  `source`: README 아키텍처, 03장 연결 구조, 06장.

- [ ] **Step 3: 빌드·린트**

  Run: `& $msdeck build slides\byoaks-intro.yaml --render --lint --slides 3`
  Expected: lint error 0, `diagram-*`·`slide-count` 경고 0.

- [ ] **Step 4: 시각 QA·아이콘 확인**

  3장 PNG에서 선이 상자·라벨을 관통하지 않는지, 번호가 순서대로 읽히는지 확인한다. `& $msdeck inspect slides\byoaks-intro.pptx --slides 3`로 아이콘 그림 개체가 노드 수만큼 있는지 확인한다.

- [ ] **Step 5: Commit** — `slides/byoaks-intro.yaml` (메시지: "slides: BYO AKS 소개 장표 3장 아키텍처")

### Task 3: 발표자 노트, 최종 검증, 산출물 커밋

**Files:**
- Modify: `slides/byoaks-intro.yaml` (`notes:` 3개)
- Create(빌드 산출): `slides/byoaks-intro.pptx`, `slides/byoaks-intro.script.md`

- [ ] **Step 1: 노트 작성**

  3장 모두 `notes:`를 구어체로 쓴다(장마다 380자 이상, 앞 장에서 이어받고 다음 장을 예고). 슬라이드와 `source`에 있는 사실만 쓴다.

- [ ] **Step 2: 전체 빌드·린트**

  Run: `& $msdeck build slides\byoaks-intro.yaml --render --lint`
  Expected: lint error 0, `script-*` 경고 0, 슬라이드 3장. `contact_sheet.png`로 3장 전체를 한 번 더 확인한다.

- [ ] **Step 3: 민감정보·기존 테스트**

  Run: README 검증과 같은 2차 민감정보 `git grep`(저장소 메모의 패턴)을 `slides/`에 실행 → 결과 없음(exit 1). `Invoke-Pester tests` → 기존 106개 통과.

- [ ] **Step 4: Commit** — `slides/` 산출물 3개 (메시지: "slides: BYO AKS 소개 장표 노트·산출물")
