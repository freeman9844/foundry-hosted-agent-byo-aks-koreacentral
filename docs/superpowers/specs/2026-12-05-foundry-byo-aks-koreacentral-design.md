# Foundry Hosted Agent on BYO AKS — Korea Central 실배포 검증 가이드 설계

- 작성일: 2026-12-05
- 상태: 초안 (사용자 승인 대기)

## 1. 의도와 배경

Microsoft Foundry에 **Hosted agent on your own AKS cluster (preview, 이하 BYO AKS)** 기능이 2026-12-04에 공개되었다. 이 기능은 Foundry Agent Service를 관리·호출 plane으로 유지하면서, hosted agent 컨테이너를 고객이 관리하는 AKS 클러스터의 Kata 격리 노드에서 실행한다.

이번 작업의 목적은 두 가지다.

1. Foundry와 AKS를 **모두 Korea Central**에 실제로 배포하고, BYO AKS가 이 리전에서 정상 동작하는지 검증한다.
2. 검증 과정과 실제 결과를 **GitHub 저장소에 한국어 실습 가이드**로 정리해(검토 후 공개), 다른 엔지니어가 그대로 재현할 수 있게 한다.

### 독자

- BYO AKS를 처음 검토하는 고객사·파트너 Azure 엔지니어
- Azure CLI, `kubectl` 기본 사용법은 알고 있다고 가정
- 가이드만 보고 Korea Central에서 같은 결과를 재현할 수 있어야 한다

## 2. 목표 / 비목표 / 반목표

### 목표

- Korea Central 단일 리전에 AKS, Foundry account/project, 모델 배포, ACR, Storage, App Insights를 배포한다.
- 공식 샘플 에이전트를 배포하고, 멀티턴 호출로 응답과 세션 컨텍스트 유지를 확인한다.
- BYO AKS 고유 동작을 추가로 검증한다.
  - V1. 에이전트 Pod가 sandbox(Kata) 노드 풀에서 실행되는지
  - V2. 세션 스냅샷이 고객 소유 Storage 계정에 저장되는지
  - V3. App Insights에 호출 트레이스가 남는지(모델 span은 별도로 확인)
  - V4. sandbox 노드 풀 스케일링 후 새 노드가 Foundry 스케줄링 대상이 되는지
- 각 단계에 실행한 명령어와 **실제 출력**(민감 정보는 가림)을 싣는다.
- 검증 결과 요약표(성공/실패/부분 성공과 근거)를 README에 둔다.
- 정리(cleanup) 절차를 문서화하고 실제로 수행한다.

### 비목표

- 프로덕션 수준의 네트워크 설계(private endpoint, 방화벽, 커스텀 VNet/subnet, egress policy)
- 자체 IaC(Bicep/Terraform) 작성
- 포털 기반 생성 경로(Connected AKS cluster UI)를 메인 경로로 다루기
- 소스 코드 배포, 메모리 스냅샷처럼 BYO AKS에서 지원하지 않는 기능
- 샘플 에이전트 코드 수정이나 다른 프레임워크 사용

### 반목표 (기술적으로 동작해도 실패로 보는 경우)

- 구독 ID, 테넌트 ID, 사용자 UPN, 키, 토큰, 연결 문자열이 공개 저장소에 노출되는 경우
- 실제로 실행하지 않은 결과를 성공처럼 적는 경우. 미검증 또는 실패 항목은 그대로 표시한다.
- Korea Central이 아닌 리전으로 우회해서 "성공"을 만드는 경우
- 공식 Learn 문서와 다른 순서나 명령을 설명 없이 쓰는 경우

## 3. 제약 사항

- **리전:** Foundry, AKS, Storage, ACR, App Insights 모두 `koreacentral`. BYO AKS는 Foundry와 AKS가 같은 리전·같은 구독에 있어야 한다.
- **구독:** 현재 로그인된 MCAP 구독. 사용자는 관리 그룹에서 상속된 Owner 권한이 있어 Foundry가 지원 리소스와 역할 할당을 자동으로 만들 수 있다.
- **Preview 승인:** 샘플 README에는 "BYO AKS preview가 승인된 구독·리전"이 필요하다고 되어 있지만, 공개된 지원 리전 목록은 없다. Korea Central과 이 구독의 허용 여부는 `azd provision`을 실행해야 확인할 수 있다.
- **확인한 Korea Central 가용성 (2026-12-05):**
  - `gpt-oss-120b`: GlobalStandard, DeveloperTier만 제공. Standard(리전 내 처리) SKU는 없다.
  - `Standard_D4ds_v5`, `Standard_D8as_v5`: 제한 없음. DASv5·DDSv5 quota는 각각 100 vCPU.
  - AKS `1.36.3`(문서 권장 버전) 지원
- **데이터 처리 위치:** GlobalStandard이므로 모델 추론은 Korea Central 밖에서 처리될 수 있다. 가이드에 명시한다.
- **AKS 요구사항(문서 기준):** AKS Standard 1.36.3, Azure CNI Overlay, network policy, managed identity, OIDC issuer, Workload Identity, System 풀, User 모드 Azure Linux `KataVmIsolation` sandbox 풀(레이블 `agents.ai.azure.com/sandbox-node=true`), 노드 이미지 `AKSAzureLinux-V3katagen2-202608.14.0` 이상
- **도구:** `az` 2.94.0, `azd` 1.37.2(1.40.1로 업데이트 가능), `kubectl` 1.37.2, `kubelogin` 설치됨. azd 확장 `azure.ai.agents`(beta.22 → 1.3.0), `azure.ai.projects`(beta.15 → 1.1.2) 등은 업데이트가 필요하다. `aks-preview`, `application-insights` az 확장과 `microsoft.foundry` azd 확장 번들은 설치해야 한다.
- **실행 환경:** Windows + PowerShell. 가이드 명령은 PowerShell을 기본으로 쓰고, Bash는 공식 문서 링크로 안내한다.
- **GitHub 게시:** `freeman9844` 계정의 새 저장소(private로 시작, 사용자 검토 후 public 전환). push와 저장소 생성은 `gh auth token -u freeman9844` 토큰을 명령별로 사용하고, 활성 계정은 바꾸지 않는다.
- **Markdown 규칙:** 같은 문단에 범위 표기 `~`가 두 번 나오면 취소선으로 렌더링되므로 `\~`로 이스케이프한다. 표 셀 안의 `|`는 백틱 안이라도 `\|`로 이스케이프한다.
- **비용:** AKS 노드(D4ds_v5 ×1 이상, D8as_v5 ×1\~2), 모델 호출, ACR, Storage, App Insights 요금이 발생한다. 검증이 끝나면 정리한다.

## 4. 접근 방식

| 후보 | 내용 | 장점 | 단점 |
| --- | --- | --- | --- |
| **A. 공식 샘플 그대로 + 검증 스크립트 추가 (선택)** | `provision_aks.ps1`로 AKS를 만들고 `azd provision`/`azd deploy`로 Foundry와 에이전트를 배포한다. 추가 검증은 이 저장소의 `kubectl`/`az` 스크립트로 한다. | Learn 문서와 순서가 같아 독자가 대조하며 따라 하기 쉽다. preview 변경 시 샘플 업데이트를 따라가면 된다. | 샘플 내부 동작이 블랙박스라 따로 설명해야 한다. |
| B. 자체 IaC(Bicep/Terraform) | 모든 리소스를 직접 작성한다. | 네트워크와 ID를 원하는 대로 설계할 수 있다. | preview `agentHosting` API 스키마가 공개되지 않아 실패 위험이 크고, 공식 경로와 달라진다. |
| C. 포털 중심 + 스크린샷 | Connected AKS cluster UI로 생성한다. | 처음 보는 사람이 이해하기 쉽다. | 재현과 자동화가 어렵고 UI가 바뀌면 금방 낡는다. |

**사용자 선택: A.** 첫 검증은 공식 경로로 성공 여부를 확인하는 것이 맞고, "따라 하면 된다"는 가이드 목적에도 가장 잘 맞는다. 포털 화면은 Foundry 리소스의 Agent hosting 설정을 확인하는 보조 자료로만 쓴다.

## 5. 결정된 사항

### 5.1 사용자가 결정한 것

- Foundry와 AKS 모두 Korea Central에 배포한다.
- 공개 위치는 GitHub다.
- 검증 범위는 기본 배포·호출과 추가 검증(V1\~V4)이다.
- 구현 방식은 A(공식 샘플 + 검증 스크립트)다.
- **모델:** 샘플 기본값 `gpt-oss-120b` GlobalStandard를 유지한다. 추론이 Korea Central 밖에서 처리될 수 있다는 점은 가이드에 명시한다. 리전 내 처리는 이번 요구사항이 아니다.
- **공개 방식:** 먼저 `freeman9844` 계정에 **private** 저장소로 push한다. 사용자가 민감 정보 가림 처리와 내용을 검토하고 승인한 뒤 public으로 전환한다. public 전환은 사용자 승인 없이 하지 않는다.

### 5.2 내 판단으로 정한 것 (승인 시 함께 확정)

- **확장 버전과 실행 순서:** 공개 Learn 문서가 공개 `microsoft.foundry` azd 확장 번들 사용을 안내하므로, 별도의 preview 빌드 없이 공개 최신 버전으로 진행한다. 과금되는 AKS를 만들기 **전에** `azd`와 azd 확장(`azure.ai.agents`, `azure.ai.projects` 등), az 확장을 최신으로 올리고, 설치된 확장이 `agentHosting`과 `AZD_ALPHA_ENABLE_AGENTS_BYO_AKS`를 지원하는지 확인한다(확장 도움말, 릴리스 노트, 스키마 확인). 지원하지 않는다고 판단되면 AKS를 만들기 전에 멈추고 보고한다.
- **샘플 사용 방식:** 샘플을 이 저장소에 복사하지 않는다. 가이드에서 `Azure-Samples/foundry-hosted-agents-on-your-aks`를 클론하도록 안내하고, 검증에 사용한 커밋(`7f7e4c3`)을 기록한다. 샘플을 수정해야 하면 diff를 가이드에 싣는다.
- **리소스 이름과 그룹:** 정리를 쉽게 하려고 리소스 그룹 하나에 모두 배포한다.
  - 리소스 그룹: `rg-foundry-byoaks-krc`
  - AKS: `aks-foundry-byoaks-krc`
  - azd 환경: `byoaks-krc`
- **Kubernetes 버전:** `1.36.3`
- **지원 리소스:** Owner 권한이 있으므로 hosting identity, workload identity, Storage는 Foundry provisioning이 자동으로 만든다.
- **민감 정보 처리:** 출력의 구독 ID, 테넌트 ID, UPN, principal ID, 키, 토큰은 `<subscription-id>` 같은 자리표시자로 바꾼다. 리소스 이름과 리전은 그대로 둔다. 커밋 전에 패턴 검사로 GUID와 UPN이 남지 않았는지 확인한다.
- **로그 보관:** 실행 원본 로그는 저장소 밖(세션 작업 폴더)에 두고, 가린 발췌만 문서에 싣는다.
- **저장소 이름:** `freeman9844/foundry-hosted-agent-byo-aks-koreacentral` (private로 시작)
- **정리:** 검증과 문서화가 끝나면 리소스 그룹을 삭제하고, 삭제 명령과 결과를 가이드에 싣는다. Foundry 계정처럼 soft-delete되는 리소스는 purge까지 수행한다.
- **Preview 미승인 시:** 리전을 바꾸지 않는다. 오류 메시지와 확인한 내용을 가이드에 "Korea Central 검증 결과: 차단됨"으로 기록한다. 비용을 줄이려고 AKS를 포함한 리소스 그룹은 바로 삭제하고(스크립트로 다시 만들 수 있음), 사용자에게 보고한 뒤 다음 단계를 정한다. 이 경우에도 문서는 private 저장소에만 올린다.

## 6. 산출물 구조

```text
README.md                       개요, 아키텍처 그림(텍스트/mermaid), 검증 결과 요약표, 문서 목차, 비용·preview 주의
docs/
  01-prerequisites.md           도구·확장 설치, 로그인, 권한·quota·리전 가용성 확인
  02-provision-aks.md           provision_aks.ps1 실행(미리보기 → Apply), 클러스터·노드 풀 요구사항 확인
  03-provision-foundry.md       azd env 구성, AZD_ALPHA_ENABLE_AGENTS_BYO_AKS, azd provision, 생성된 리소스 확인
  04-deploy-invoke-agent.md     azd deploy, 역할 할당, azd ai agent doctor, 멀티턴 invoke, monitor
  05-verify-byo-aks.md          V1~V4 추가 검증 (명령, 기대 결과, 실제 결과)
  06-troubleshooting-cleanup.md 실제로 겪은 문제와 해결, 제약 사항, 정리 절차
scripts/
  verify-*.ps1                  V1~V4 검증용 읽기 전용 스크립트 (구독·리소스 이름은 매개변수/환경 변수로 받음)
docs/superpowers/specs/         이 설계 문서
docs/superpowers/plans/         구현 계획 (writing-plans 단계에서 작성)
```

각 docs 문서 형식:

- 목적 1\~2줄 → 명령 → 실제 출력(가림 처리) → 무엇을 확인했는지 → 다음 단계
- 공식 Learn 문서의 해당 단계 링크
- 공식 문서와 다르게 한 부분이 있으면 이유를 적는다.

## 7. 추가 검증 설계 (V1\~V4)

| ID | 검증 항목 | 방법(초안) | 통과 기준 |
| --- | --- | --- | --- |
| V1 | Kata 격리 노드에서 실행 | `kubectl`로 `foundry-system`과 프로젝트 namespace의 Pod를 조회한다. Pod의 `nodeName`, `runtimeClassName`, 노드 레이블과 Kata 관련 속성을 확인한다. | 에이전트 Pod가 `agents.ai.azure.com/sandbox-node=true` 노드에 있고, Kata 계열 runtime class를 쓴다. |
| V2 | 세션 스냅샷 Storage 저장 | 세션을 만들고 idle 상태가 될 때까지 기다린 뒤, 고객 소유 Storage 계정의 컨테이너와 blob을 Entra 인증(`--auth-mode login`)으로 조회한다. 이후 같은 세션을 다시 호출해 컨텍스트가 유지되는지 확인한다. | 스냅샷 blob이 생성되고, idle 이후 재호출에서도 테스트 단어를 기억한다. |
| V3 | App Insights 트레이스 | 호출 후 연결된 App Insights에 KQL(`requests`, `dependencies`, `traces`)을 실행한다. | 루트 호출 트레이스가 확인된다. 모델 span은 있으면 기록하고, 없으면 "GPT-OSS 경로에서 보장되지 않음"으로 기록한다. |
| V4 | 노드 스케일링 | sandbox 노드 풀을 1→2로 수동 스케일한 뒤 새 노드의 레이블과 Ready 상태를 확인한다. 새 세션의 Pod 배치를 관찰한다. | 새 노드가 레이블을 갖고 Ready가 되며, Foundry 구성 요소(DaemonSet 등)가 새 노드에도 배치된다. |

V1\~V4의 구체적인 namespace, 리소스 종류, 대기 시간은 preview 실제 동작에 따라 달라진다. 실행하면서 확인한 값을 문서에 기록한다.

## 8. 빌더에게 맡기는 것

- 각 검증 스크립트의 세부 구현과 출력 형식
- 실행 중 발견한 Foundry 구성 요소(namespace, CRD, DaemonSet 이름)에 맞춘 V1·V4 명령 조정
- 세션 idle 시간과 스냅샷 생성 시점 확인 방법(V2)
- 문서 안 다이어그램 표현 방식(mermaid 또는 텍스트)
- 트러블슈팅 섹션의 구체적인 내용(실제로 겪은 문제 기준)

## 9. 참고 자료

- [Hosted agent on your own AKS cluster (preview)](https://learn.microsoft.com/en-us/azure/foundry/agents/concepts/hosted-agent-own-aks)
- [Feature availability and limitations](https://learn.microsoft.com/en-us/azure/foundry/agents/concepts/hosted-agent-own-aks-feature-availability)
- [Prerequisites and AKS requirements](https://learn.microsoft.com/en-us/azure/foundry/agents/how-to/hosted-agent-own-aks-prerequisites)
- [Quickstart: Deploy a hosted agent to AKS](https://learn.microsoft.com/en-us/azure/foundry/agents/quickstarts/quickstart-hosted-agent-own-aks)
- 샘플: <https://github.com/Azure-Samples/foundry-hosted-agents-on-your-aks> (검증 커밋 `7f7e4c3`)
