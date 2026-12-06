# 06. 회고, 트러블슈팅, 정리

> 실습에서 확인한 결과와 BYO AKS preview의 제약을 되짚고, 실제로 겪은 문제와 해결 방법을 한곳에 모은 뒤, 만든 Azure 리소스를 모두 삭제하고 남은 것이 없는지 확인합니다.
>
> 공식 문서: [Feature availability and limitations (preview)](https://learn.microsoft.com/en-us/azure/foundry/agents/concepts/hosted-agent-own-aks-feature-availability), [Hosted agent on your own AKS cluster (preview)](https://learn.microsoft.com/en-us/azure/foundry/agents/concepts/hosted-agent-own-aks)


## 목표

이 모듈을 완료하면 다음을 할 수 있습니다.

- BYO AKS preview에서 지원되지 않는 기능과 완전 관리형 호스팅과의 차이를 설명할 수 있습니다.
- 이 실습에서 겪은 문제를 증상으로 찾아 원인과 해결 방법을 확인할 수 있습니다.
- `azd down --purge`로 리소스를 삭제하고, `409 RequestConflict`가 나면 다시 실행해 마무리할 수 있습니다.
- 리소스 그룹, AKS 노드 리소스 그룹, soft-delete된 Foundry 계정이 남지 않았는지 확인할 수 있습니다.

## 예상 소요 시간

20분 (`azd down` 약 8분과 재시도 대기 포함)

## 시작 전 상태

- [05. BYO AKS 추가 검증](05-verify-byo-aks.md)을 마쳤거나, 더 이상 진행하지 않기로 했다.
- `rg-foundry-byoaks-krc`에 이 실습과 무관한 리소스가 없다.
- 작업 폴더가 `$repo\work\sample`이고, `azd env`가 `byoaks-krc`다.


## 태그 범례

| 태그 | 의미 |
|------|------|
| 🟢 **실행** | 직접 입력하거나 수행하는 단계 |
| 👁️ **설명** | 왜 이 단계를 하는지 이해하기 위한 읽기 전용 안내 |
| 📋 **예상 출력** | 2026-12-05 검증 때 실제로 나온 출력(가림 처리)이며, 결과를 비교하는 기준 |
| ⚠️ **주의** | 비용, 순서, 권한, 해석 제한 안내 |


## 진행 순서

1. 결과와 BYO AKS preview 제약을 되짚습니다.
2. `azd down --purge`로 전체를 삭제합니다.
3. 리소스 그룹이 남아 있으면 직접 삭제합니다.
4. 남은 리소스가 없는지 확인합니다.
5. 로컬 파일을 정리합니다.

## 0. 새 셸에서 상태 복구 (선택)

<details>
<summary>새 PowerShell 창에서 다시 시작할 때 실행할 명령 보기</summary>

👁️ **설명**

같은 창을 계속 쓰면 건너뜁니다. `azd down`은 샘플 폴더의 `azure.yaml`과 선택된 azd 환경을 기준으로 삭제하므로, 새 창에서는 환경 선택을 다시 맞춥니다.

🟢 **실행**

```powershell
# 저장소 루트를 $repo에 저장하고 실습용 kubeconfig와 BYO AKS preview 기능을 다시 설정
Set-Location <이 저장소를 클론한 경로>
$repo = (Get-Location).Path
$env:KUBECONFIG = "$repo\.azure\kubeconfig"
$env:AZD_ALPHA_ENABLE_AGENTS_BYO_AKS = 'true'
# 샘플 폴더에서 실습용 azd 환경을 선택하고 연결된 AKS ID로 환경을 확인
Set-Location "$repo\work\sample"
azd env select byoaks-krc
azd env get-value AKS_RESOURCE_ID
```

📋 **예상 출력**

- `AKS_RESOURCE_ID`가 `.../resourceGroups/rg-foundry-byoaks-krc/.../managedClusters/aks-foundry-byoaks-krc`로 끝납니다.

</details>

### 1) 결과와 BYO AKS preview 제약 되짚기

👁️ **설명**

Learn의 [Feature availability and limitations](https://learn.microsoft.com/en-us/azure/foundry/agents/concepts/hosted-agent-own-aks-feature-availability) 문서를 요약했습니다(2026-12-05 기준). 바뀔 수 있으니 원문을 함께 확인하세요.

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

- **네트워크는 고객 책임입니다.** 조직 정책으로 PaaS 공용 접근이 막혀 있다면 private endpoint와 사설 DNS를 직접 구성해야 합니다(아래 [트러블슈팅](#트러블슈팅) 3번).
- **노드 축소는 활성 세션을 끊습니다.** 스냅샷은 일시 중지 시점에만 만들어집니다(트러블슈팅 5번).
- **모델 추론 위치**는 모델 배포 SKU를 따릅니다. 이 가이드의 `gpt-oss-120b` GlobalStandard는 Korea Central 밖에서 처리될 수 있습니다([01장 4)](01-prerequisites.md#4-결과-판정과-데이터-처리-위치)).

### 2) azd down으로 전체 삭제

👁️ **설명**

샘플 폴더에서 `azd down --purge`를 실행합니다. 이번 검증에서는 azd가 모델 배포 → 프로젝트 → Foundry 계정 순으로 지운 뒤 **리소스 그룹 전체를 삭제**했습니다. 그래서 AKS 클러스터(`MC_*` 노드 리소스 그룹 포함)와 직접 만든 private endpoint·사설 DNS 영역도 함께 정리되었고, soft-delete된 Foundry 계정도 purge되었습니다.

⚠️ **주의**

이 명령은 리소스 그룹 전체를 삭제합니다. 다른 리소스가 같은 리소스 그룹에 있지 않은지 먼저 확인하세요. `--purge`로 지운 Foundry 계정은 복구할 수 없습니다.

🟢 **실행**

```powershell
# BYO AKS preview 기능을 켠 상태에서 azure.yaml이 있는 샘플 폴더로 이동
$env:AZD_ALPHA_ENABLE_AGENTS_BYO_AKS = 'true'
Set-Location "$repo\work\sample"
# azd가 만든 리소스를 확인 없이 삭제하고, Foundry 계정은 soft-delete 없이 즉시 제거(--purge)
azd down --purge --force
```

📋 **예상 출력**

첫 실행과 두 번째 실행은 `409 RequestConflict ... provisioning state is not terminal`로 실패했습니다. 프로젝트와 계정 삭제가 비동기로 진행되는 중이라 그렇습니다. 대상의 `provisioningState`가 `Deleting`에서 사라질 때까지(각 약 1\~2분) 기다린 뒤 같은 명령을 다시 실행하면 이어서 진행됩니다. 세 번째 실행이 아래처럼 끝났습니다.

```text
Deleting resource group rg-foundry-byoaks-krc (this can take several minutes)
Purging soft-deleted Cognitive Services account <foundry-account>...
SUCCESS: Your application was removed from Azure in 8 minutes 14 seconds.
```

### 3) 남은 리소스 그룹 삭제

👁️ **설명**

`azd down`이 중간에 멈췄거나 리소스 그룹이 남아 있다면 직접 삭제합니다. 리소스 그룹이 이미 없으면 건너뜁니다.

🟢 **실행**

```powershell
# 리소스 그룹이 아직 남아 있을 때만 그룹째 삭제(AKS 등 azd 밖에서 만든 리소스 포함)
if ((az group exists -n rg-foundry-byoaks-krc) -eq 'true') { az group delete -n rg-foundry-byoaks-krc --yes }
```

📋 **예상 출력**

- 리소스 그룹이 없으면 아무것도 출력되지 않습니다. 있으면 삭제가 끝날 때까지 기다린 뒤 프롬프트로 돌아옵니다.

### 4) 남은 리소스 확인

👁️ **설명**

리소스 그룹, AKS가 만든 노드 리소스 그룹(`MC_*`), soft-delete된 Foundry 계정이 모두 남지 않았는지 확인합니다. `<foundry-account>`는 03장 4)에서 확인한 계정 이름입니다.

🟢 **실행**

```powershell
# 실습 리소스 그룹이 남아 있는지(false가 정상)
az group exists -n rg-foundry-byoaks-krc
# AKS가 자동으로 만든 노드 리소스 그룹(MC_*)이 남아 있는지(0이 정상)
@(az group list -o json | ConvertFrom-Json | Where-Object name -like 'MC_rg-foundry-byoaks-krc*').Count
# soft-delete 상태로 남은 Foundry 계정이 있는지(0이 정상)
@(az cognitiveservices account list-deleted -o json | ConvertFrom-Json | Where-Object name -eq '<foundry-account>').Count
```

📋 **예상 출력**

```text
false
0
0
```

리소스 그룹, AKS 노드 리소스 그룹, soft-delete된 Foundry 계정이 모두 남지 않았습니다.

### 5) 로컬 파일 정리

👁️ **설명**

kubeconfig에는 클러스터 접속 정보가, `work\sample`에는 azd 환경 파일이 남아 있습니다. 클러스터가 삭제되었으니 더 쓸 일이 없습니다.

🟢 **실행**

```powershell
# 저장소 루트로 돌아와 실습 kubeconfig와 클론한 샘플 폴더 삭제
Set-Location $repo
Remove-Item "$repo\.azure\kubeconfig" -ErrorAction SilentlyContinue
Remove-Item "$repo\work\sample" -Recurse -Force -ErrorAction SilentlyContinue
# 이 셸에 설정한 실습용 환경 변수 제거
Remove-Item Env:\KUBECONFIG, Env:\AZD_ALPHA_ENABLE_AGENTS_BYO_AKS -ErrorAction SilentlyContinue
```

📋 **예상 출력**

- 출력은 없습니다. `Test-Path "$repo\work\sample"`이 `False`입니다.

⚠️ **주의**

다시 실습하려면 [02장 1)](02-provision-aks.md#1-샘플-클론과-repo-지정)부터 샘플을 새로 클론합니다.

## 완료 체크포인트

- `azd down --purge --force`가 `SUCCESS`로 끝났다.
- `az group exists -n rg-foundry-byoaks-krc`가 `false`다.
- `MC_rg-foundry-byoaks-krc*` 리소스 그룹과 soft-delete된 Foundry 계정이 0개다.
- 로컬 kubeconfig와 `work\sample`을 지웠다.

## 트러블슈팅

실습 전체에서 실제로 겪은 문제를 모았습니다.

| # | 증상 | 원인 | 해결 | 상세 |
| --- | --- | --- | --- | --- |
| 1 | `kubectl get nodes`가 `Forbidden ... User does not have access to the resource in Azure` | 02장 클러스터가 Azure RBAC(`--enable-azure-rbac`)를 사용하므로 클러스터 생성자라도 Kubernetes 권한이 없음 | `Azure Kubernetes Service RBAC Cluster Admin`(검증용) 또는 필요한 범위의 역할 할당. 반영까지 약 3.5분 대기 | [02장 6)](02-provision-aks.md#6-kubectl-권한과-kubeconfig-준비) |
| 2 | (예방) 에이전트가 모델을 호출하지 못함 | 에이전트 instance identity에 모델 호출 권한이 자동으로 부여되지 않음 | 첫 호출 전에 Foundry 계정 범위로 `Cognitive Services OpenAI User` 할당. 이번에는 미리 할당해 오류 없이 약 50초 뒤 첫 호출 성공 | [04장 3)](04-deploy-invoke-agent.md#3-모델-권한-부여) |
| 3 | `foundry-controller` 로그에 `InitializeSnapshotStorage Outcome=Degraded`가 5분마다 반복, 자동 일시 중지가 동작하지 않음 | 조직 Azure Policy(Modify 효과)가 Storage `publicNetworkAccess`를 `Disabled`로 강제, private endpoint 없음 → 클러스터에서 Blob 호출 시 403 | AKS VNet에 Blob private endpoint와 `privatelink.blob.core.windows.net` DNS 영역 연결. 다음 재시도에서 `Succeeded` | [05장 V2](05-verify-byo-aks.md#첫-시도-스냅샷-storage-초기화-실패) |
| 4 | 내 PC에서 `az storage blob list`로 스냅샷 Blob을 조회하면 네트워크 규칙으로 차단됨 | Storage 공용 접근이 `Disabled` (3번과 같은 정책). 의도된 동작 | 컨트롤러·node-agent 로그와 Blob `Transactions` 메트릭으로 확인(`Get-SessionSnapshot.ps1`) | [05장 V2](05-verify-byo-aks.md#확인-도구-get-sessionsnapshotps1) |
| 5 | sandbox 노드 축소 뒤 기존 세션 ID로 호출하면 계속 `HTTP 503` (`upstream connect error ... remote connection failure`) | 제거된 노드의 세션 Pod는 다른 노드로 재생성되지 않음. 컨트롤러 로그 `GetSandbox ... BackendUnavailable`, `Snapshot ... OwnerLost` | 새 세션(`--new-session`)으로 재시도. 축소 전 cordon/drain 또는 세션 유휴 후 축소 | [05장 V4](05-verify-byo-aks.md#21-축소와-주의사항) |
| 6 | App Insights `requests`에서 실패한 호출도 `resultCode=0` | 503으로 실패한 호출도 성공 코드로 기록됨 | `resultCode`만 보지 말고 duration·클라이언트 오류를 함께 확인 | [05장 V3](05-verify-byo-aks.md#3-v3-app-insights-트레이스) |
| 7 | PowerShell에서 `azd ai agent invoke ... \| Select-Object -First N`으로 출력을 줄이면 응답 일부가 보이지 않음 | 파이프라인이 앞부분만 받고 종료되면서 azd 출력이 끊김 | `azd ... *> file`로 파일에 저장한 뒤 확인 | [04장 트러블슈팅](04-deploy-invoke-agent.md#트러블슈팅) |
| 8 | Windows `az.cmd`에서 `--query`의 JMESPath 인용이 깨짐 | `cmd.exe`를 거치며 따옴표·특수문자가 해석됨 | `-o json \| ConvertFrom-Json`으로 받아 PowerShell에서 필터링 | [01장 3)](01-prerequisites.md#3-권한-quota-리전-가용성-확인) |
| 9 | `azd down`이 `409 RequestConflict ... provisioning state is not terminal`로 실패 | 프로젝트·계정 삭제가 비동기로 진행 중 | `provisioningState`가 사라질 때까지 기다린 뒤 `azd down --purge --force` 재실행 | [2)](#2-azd-down으로-전체-삭제) |
| 10 | 같은 azd 환경 이름으로 다시 배포하면 `azd deploy`가 `409 ... workspace identity changed`, 정리 후에도 호출이 `404 ... Subdomain does not map to a resource` | 계정 이름이 azd 환경 이름·구독·리전으로 정해져 purge한 이전 계정과 같은 이름·서브도메인이 됨. 이전 에이전트와 라우팅이 남아 있음 | 이전 실습을 정리한 뒤에는 **새 azd 환경 이름**으로 다시 만듭니다(재검증 때 `byoaks-krc-eg` 사용) | [04장 트러블슈팅](04-deploy-invoke-agent.md#트러블슈팅) |
| 11 | egress 정책을 Enforced로 바꾼 뒤 에이전트 호출이 `egress_policy_denied`(HTTP 403) | 같은 계정의 모델 엔드포인트(`/openai/v1/chat/completions`)와 텔레메트리 호스트도 기본 Deny 대상 | Audit의 App Insights egress 결정 기록으로 필요한 호스트를 찾아 허용 규칙 추가 후 새 세션으로 호출 | [05장 V5](05-verify-byo-aks.md#5-v5-에이전트-egress-통제-audit--enforced) |

이전 모듈: [05. BYO AKS 추가 검증](./05-verify-byo-aks.md) · 다음 모듈: [00. 개요](../README.md)
