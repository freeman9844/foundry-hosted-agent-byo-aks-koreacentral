# 06. 트러블슈팅과 정리

실습하면서 실제로 겪은 문제와 해결 방법, BYO AKS preview의 제약, 그리고 리소스 정리 방법을 정리합니다.

> 공식 문서: [Feature availability and limitations (preview)](https://learn.microsoft.com/en-us/azure/foundry/agents/concepts/hosted-agent-own-aks-feature-availability), [Hosted agent on your own AKS cluster (preview)](https://learn.microsoft.com/en-us/azure/foundry/agents/concepts/hosted-agent-own-aks)

## 1. 트러블슈팅

| # | 증상 | 원인 | 해결 | 상세 |
| --- | --- | --- | --- | --- |
| 1 | `kubectl get nodes`가 `Forbidden ... User does not have access to the resource in Azure` | 샘플 클러스터가 Azure RBAC(`--enable-azure-rbac`)를 사용하므로 클러스터 생성자라도 Kubernetes 권한이 없음 | `Azure Kubernetes Service RBAC Cluster Admin`(검증용) 또는 필요한 범위의 역할 할당. 반영까지 약 3.5분 대기 | [02장 6절](02-provision-aks.md#6-노드-확인-kubectl) |
| 2 | (예방) 에이전트가 모델을 호출하지 못함 | 에이전트 instance identity에 모델 호출 권한이 자동으로 부여되지 않음 | 첫 호출 전에 Foundry 계정 범위로 `Cognitive Services OpenAI User` 할당. 이번에는 미리 할당해 오류 없이 약 50초 뒤 첫 호출 성공 | [04장 2절](04-deploy-invoke-agent.md#2-모델-권한-부여) |
| 3 | `foundry-controller` 로그에 `InitializeSnapshotStorage Outcome=Degraded`가 5분마다 반복, 자동 일시 중지가 동작하지 않음 | 조직 Azure Policy(Modify 효과)가 Storage `publicNetworkAccess`를 `Disabled`로 강제, private endpoint 없음 → 클러스터에서 Blob 호출 시 403 | AKS VNet에 Blob private endpoint와 `privatelink.blob.core.windows.net` DNS 영역 연결. 다음 재시도에서 `Succeeded` | [05장 V2](05-verify-byo-aks.md#첫-시도-스냅샷-storage-초기화-실패) |
| 4 | 내 PC에서 `az storage blob list`로 스냅샷 Blob을 조회하면 네트워크 규칙으로 차단됨 | Storage 공용 접근이 `Disabled` (3번과 같은 정책). 의도된 동작 | 컨트롤러·node-agent 로그와 Blob `Transactions` 메트릭으로 확인(`Get-SessionSnapshot.ps1`) | [05장 V2](05-verify-byo-aks.md#확인-도구-get-sessionsnapshotps1) |
| 5 | sandbox 노드 축소 뒤 기존 세션 ID로 호출하면 계속 `HTTP 503` (`upstream connect error ... remote connection failure`) | 제거된 노드의 세션 Pod는 다른 노드로 재생성되지 않음. 컨트롤러 로그 `GetSandbox ... BackendUnavailable`, `Snapshot ... OwnerLost` | 새 세션(`--new-session`)으로 재시도. 축소 전 cordon/drain 또는 세션 유휴 후 축소 | [05장 V4](05-verify-byo-aks.md#21-축소와-주의사항) |
| 6 | App Insights `requests`에서 실패한 호출도 `resultCode=0` | 503으로 실패한 호출도 성공 코드로 기록됨 | `resultCode`만 보지 말고 duration·클라이언트 오류를 함께 확인 | [05장 V3](05-verify-byo-aks.md#실제-결과-2) |
| 7 | PowerShell에서 `azd ai agent invoke ... \| Select-Object -First N`으로 출력을 줄이면 응답 일부가 보이지 않음 | 파이프라인이 앞부분만 받고 종료되면서 azd 출력이 끊김 | `azd ... *> file`로 파일에 저장한 뒤 확인 | - |
| 8 | Windows `az.cmd`에서 `--query`의 JMESPath 인용이 깨짐 | `cmd.exe`를 거치며 따옴표·특수문자가 해석됨 | `-o json \| ConvertFrom-Json`으로 받아 PowerShell에서 필터링 | [01장 5절](01-prerequisites.md#windows-azcmd-인용-팁) |
| 9 | `azd down`이 `409 RequestConflict ... provisioning state is not terminal`로 실패 | 프로젝트·계정 삭제가 비동기로 진행 중 | `provisioningState`가 사라질 때까지 기다린 뒤 `azd down --purge --force` 재실행 | [3절](#3-정리) |

## 2. BYO AKS preview 제약 (2026-12-05 기준)

Learn의 [Feature availability and limitations](https://learn.microsoft.com/en-us/azure/foundry/agents/concepts/hosted-agent-own-aks-feature-availability) 문서를 요약했습니다. 바뀔 수 있으니 원문을 함께 확인하세요.

**지원되지 않는 기능**

- 소스 코드 배포(컨테이너 이미지 없이 코드로 배포)
- 시작 메모리 스냅샷(startup memory snapshot)

**완전 관리형 호스팅과 다른 점**

| 항목 | BYO AKS에서의 동작 |
| --- | --- |
| 네트워크 egress 정책 | 관리형과 같은 범위로 제공되지만, secret 기반 헤더 주입(`secretRef`)은 제외 |
| 서드파티 컨테이너 레지스트리 | Kubernetes credential provider로 인증. JFrog, Harbor 지원(클러스터에 provider를 먼저 배포) |
| 세션 스냅샷 Storage | 고객 소유 Storage 계정(기존 계정 지정 또는 자동 생성). 내용은 Microsoft가 관리하며 예고 없이 삭제·형식 변경될 수 있음 |
| 고객 관리형 키(CMK) | Storage 계정에 CMK를 구성하면 세션 스냅샷까지 CMK로 암호화 |
| 동시 세션·사설 IP | 고정 세션 한도 대신 AKS 노드 풀 용량이 동시 실행 수를 결정. flat 네트워크 모델이 아니면 세션별로 사설 IP를 소비하지 않음 |
| 비용 관리 | 에이전트별 비용 추적과 예산 기능 없음 |

이 실습에서 직접 확인한 운영상 주의점도 함께 적어 둡니다.

- **네트워크는 고객 책임입니다.** 조직 정책으로 PaaS 공용 접근이 막혀 있다면 private endpoint와 사설 DNS를 직접 구성해야 합니다(1절 3번).
- **노드 축소는 활성 세션을 끊습니다.** 스냅샷은 일시 중지 시점에만 만들어집니다(1절 5번).
- **모델 추론 위치**는 모델 배포 SKU를 따릅니다. 이 가이드의 `gpt-oss-120b` GlobalStandard는 Korea Central 밖에서 처리될 수 있습니다([01장](01-prerequisites.md)).

## 3. 정리

> [!WARNING]
> 아래 명령은 리소스 그룹 전체를 삭제합니다. 다른 리소스가 같은 리소스 그룹에 있지 않은지 먼저 확인하세요.

샘플 폴더에서 `azd down --purge`를 실행합니다. 이번 검증에서는 azd가 모델 배포 → 프로젝트 → Foundry 계정 순으로 지운 뒤 **리소스 그룹 전체를 삭제**했습니다. 그래서 AKS 클러스터(`MC_*` 노드 리소스 그룹 포함)와 직접 만든 private endpoint·사설 DNS 영역도 함께 정리되었고, soft-delete된 Foundry 계정도 purge되었습니다.

```powershell
$env:AZD_ALPHA_ENABLE_AGENTS_BYO_AKS = 'true'
Set-Location "$repo\work\sample"
azd down --purge --force
```

> [!NOTE]
> 첫 실행과 두 번째 실행은 `409 RequestConflict ... provisioning state is not terminal`로 실패했습니다. 프로젝트와 계정 삭제가 비동기로 진행되는 중이라 그렇습니다. 대상의 `provisioningState`가 `Deleting`에서 사라질 때까지(각 약 1\~2분) 기다린 뒤 같은 명령을 다시 실행하면 이어서 진행됩니다. 세 번째 실행이 `SUCCESS: Your application was removed from Azure in 8 minutes 14 seconds.`로 끝났습니다.

```text
Deleting resource group rg-foundry-byoaks-krc (this can take several minutes)
Purging soft-deleted Cognitive Services account <foundry-account>...
SUCCESS: Your application was removed from Azure in 8 minutes 14 seconds.
```

리소스 그룹이 남아 있다면 직접 삭제합니다.

```powershell
az group delete -n rg-foundry-byoaks-krc --yes
```

마지막으로 남은 리소스가 없는지 확인합니다.

```powershell
az group exists -n rg-foundry-byoaks-krc
@(az group list -o json | ConvertFrom-Json | Where-Object name -like 'MC_rg-foundry-byoaks-krc*').Count
@(az cognitiveservices account list-deleted -o json | ConvertFrom-Json | Where-Object name -eq '<foundry-account>').Count
```

```text
false
0
0
```

리소스 그룹, AKS 노드 리소스 그룹, soft-delete된 Foundry 계정이 모두 남지 않았습니다. 로컬의 `$repo\.azure\kubeconfig`와 `work\sample` 폴더는 필요 없으면 지웁니다.

## 다음 단계

- 처음으로 돌아가기: [README](../README.md)
