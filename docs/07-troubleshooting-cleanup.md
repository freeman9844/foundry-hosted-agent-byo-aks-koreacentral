# 07. 회고, 트러블슈팅, 정리

> 실습에서 확인한 결과와 BYO AKS preview의 제약을 되짚고, 실제로 겪은 문제와 해결 방법을 한곳에 모은 뒤, 만든 Azure 리소스를 모두 삭제하고 남은 것이 없는지 확인합니다.
>
> 공식 문서: [Feature availability and limitations (preview)](https://learn.microsoft.com/en-us/azure/foundry/agents/concepts/hosted-agent-own-aks-feature-availability), [Hosted agent on your own AKS cluster (preview)](https://learn.microsoft.com/en-us/azure/foundry/agents/concepts/hosted-agent-own-aks)


## 목표

이 모듈을 완료하면 다음을 할 수 있습니다.

- BYO AKS preview에서 지원되지 않는 기능과 완전 관리형 호스팅과의 차이를 설명할 수 있습니다.
- 이 실습에서 겪은 문제를 증상으로 찾아 원인과 해결 방법을 확인할 수 있습니다.
- `az group delete`로 실습 리소스 그룹을 통째로 삭제하고, soft-delete된 Foundry 계정을 purge할 수 있습니다.
- 리소스 그룹, AKS 노드 리소스 그룹, soft-delete된 Foundry 계정이 남지 않았는지 확인할 수 있습니다.

## 예상 소요 시간

20분 (리소스 그룹 삭제 대기 포함)

## 시작 전 상태

- [06. 에이전트 egress 통제](06-egress-control.md)을 마쳤거나, 더 이상 진행하지 않기로 했다.
- 실습 리소스 그룹(`rg-foundry-byoaks-krc-<suffix>`)에 이 실습과 무관한 리소스가 없다.


## 태그 범례

| 태그 | 의미 |
|------|------|
| 🟢 **실행** | 직접 입력하거나 수행하는 단계 |
| 👁️ **설명** | 왜 이 단계를 하는지 이해하기 위한 읽기 전용 안내 |
| 📋 **예상 출력** | 2026-12-07 검증 때 실제로 나온 출력(가림 처리)이며, 결과를 비교하는 기준 |
| ⚠️ **주의** | 비용, 순서, 권한, 해석 제한 안내 |


## 진행 순서

1. 결과와 BYO AKS preview 제약을 되짚습니다.
2. 리소스 그룹을 삭제하고 Foundry 계정을 purge합니다.
3. 남은 리소스가 없는지 확인합니다.
4. 로컬 파일을 정리합니다.

## 0. 새 셸에서 상태 복구 (선택)

<details>
<summary>새 PowerShell 창에서 다시 시작할 때 실행할 명령 보기</summary>

👁️ **설명**

같은 창을 계속 쓰면 건너뜁니다. 새 창에서는 02장 2)에서 저장한 접미사로 리소스 그룹과 Foundry 계정 이름을 다시 만듭니다.

🟢 **실행**

```powershell
# 저장소 루트를 $repo에 저장
Set-Location <이 저장소를 클론한 경로>
$repo = (Get-Location).Path
# 02장 2)에서 저장한 접미사로 삭제 대상 이름 복구
$suffix = Get-Content "$repo\.azure\suffix.txt"
$loc    = 'koreacentral'
$rg     = "rg-foundry-byoaks-krc-$suffix"
$acct   = "cog-byoaks-$suffix"
$rg
```

📋 **예상 출력**

- `rg-foundry-byoaks-krc-<suffix>`가 출력됩니다. 02\~06장에서 쓴 이름과 같은지 확인합니다.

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

#### 추가 검증 결과 (2026-12-05)

실습 단계에서는 뺐지만, 같은 환경에서 다음 BYO AKS 동작도 확인했습니다. 같은 확인을 한 번에 하려면 `scripts/Get-SandboxPlacement.ps1`(V1·V4), `Get-SessionSnapshot.ps1`(V2), `Get-AgentTelemetry.ps1`(V3)을 쓸 수 있습니다.

| ID | 확인한 것 | 결과 |
| --- | --- | --- |
| V1 | Kata VM 격리 배치 | ✅ 세션 Pod(`sbx-*`)가 RuntimeClass `kata-vm-isolation`으로 `agents.ai.azure.com/sandbox-node=true` 노드에서 실행. Pod 안 커널(`6.18.58.mshv1-1.azl3`)이 노드 커널(`6.18.58.mshv2-1.azl3`)과 달라 별도 경량 VM임을 확인 |
| V2 | 세션 스냅샷·복원 | ✅ 마지막 호출 약 16분 뒤(유휴 900초 + 1분 주기) 자동 일시 중지. 6.4 GiB `/home/session` 볼륨이 27,317바이트로 압축되어 Blob에 저장되고, 같은 세션을 다시 호출하면 약 9초 안에 새 Pod에 복원되어 이전 Pod에서 쓴 파일이 남음. 03장 2)의 Blob private endpoint가 있어야 동작 |
| V3 | App Insights trace | ✅ 호출의 `trace-id`가 App Insights `operation_Id`와 같고, 플랫폼 span(`invoke_agent`, role `agentsv2`)과 세션 Pod 안 컨테이너 span(`chat gpt-oss-120b` 등)이 하나의 trace로 연결 |
| V4 | sandbox 노드 풀 1→2→1 | ⚠️ 확장(134초) 시 새 노드에 레이블과 Foundry DaemonSet 4개가 자동 배치되고 새 세션도 그 노드에서 실행. 축소(314초) 시 제거된 노드의 활성 세션은 다른 노드로 옮겨지지 않고, 그 세션 ID로는 HTTP 503이 반환됨 |

이 실습에서 직접 확인한 운영상 주의점도 함께 적어 둡니다.

- **네트워크는 고객 책임입니다.** 조직 정책으로 PaaS 공용 접근이 막혀 있다면 private endpoint와 사설 DNS를 직접 구성해야 합니다(아래 [트러블슈팅](#트러블슈팅) 3번).
- **노드 축소는 활성 세션을 끊습니다.** 스냅샷은 일시 중지 시점에만 만들어지므로, 축소 전에 drain하거나 클라이언트가 503을 받으면 새 세션으로 재시도하도록 만드세요(위 V4, 트러블슈팅 5번).
- **모델 추론 위치**는 모델 배포 SKU를 따릅니다. 이 가이드의 `gpt-oss-120b` GlobalStandard는 Korea Central 밖에서 처리될 수 있습니다([01장 4)](01-prerequisites.md#4-결과-판정과-데이터-처리-위치)).

### 2) 리소스 그룹 삭제와 Foundry 계정 purge

👁️ **설명**

02\~06장에서 만든 Azure 리소스는 모두 실습 리소스 그룹 하나에 있습니다. 리소스 그룹을 지우면 AKS 클러스터와 AKS가 만든 노드 리소스 그룹(`MC_*`), 관리 ID, Storage, ACR, App Insights, 03장 2)에서 만든 Blob private endpoint·사설 DNS 영역까지 함께 삭제됩니다. 리소스에 걸린 역할 할당도 같이 사라집니다.

Foundry 계정만은 삭제 뒤에도 **soft-delete 상태로 48시간** 남습니다. 같은 이름을 다시 쓰거나 남은 상태를 깨끗이 정리하려면 `az cognitiveservices account purge`로 바로 영구 삭제합니다.

⚠️ **주의**

리소스 그룹 전체가 삭제되며 되돌릴 수 없습니다. 아래 첫 명령으로 목록을 보고, 이 실습과 무관한 리소스가 없을 때만 진행하세요. purge한 Foundry 계정은 복구할 수 없습니다.

🟢 **실행**

```powershell
# 삭제 전에 리소스 그룹 안의 리소스 이름과 종류 확인
az resource list -g $rg -o json | ConvertFrom-Json | Sort-Object type | Format-Table name, type
# 리소스 그룹 전체 삭제(AKS와 MC_* 노드 리소스 그룹 포함). 끝날 때까지 기다림
az group delete -n $rg --yes
# soft-delete된 Foundry 계정을 즉시 영구 삭제
az cognitiveservices account purge -l $loc -g $rg -n $acct
```

📋 **예상 출력**

2026-12-08 실제 출력(가림 처리)입니다. 목록은 03장에서 만든 리소스(Blob private endpoint, 네트워크 인터페이스, 사설 DNS 영역과 VNet 링크 포함)와 일치하고, App Insights가 자동으로 만든 `Failure Anomalies` 경고 규칙이 하나 더 보입니다. AKS VNet은 노드 리소스 그룹(`MC_*`)에 있어 이 목록에 보이지 않습니다. `az group delete`와 `purge`는 성공하면 아무것도 출력하지 않습니다. 목록 확인을 포함해 이 블록 전체에 **8분 35초**가 걸렸습니다.

```text
name                                                         type
----                                                         ----
Failure Anomalies - appi-byoaks-<suffix>                     microsoft.alertsmanagement/smartDetectorAlertRules
cog-byoaks-<suffix>                                          Microsoft.CognitiveServices/accounts
cog-byoaks-<suffix>/byoaks-krc                               Microsoft.CognitiveServices/accounts/projects
crbyoaks<suffix>                                             Microsoft.ContainerRegistry/registries
aks-foundry-byoaks-krc                                       Microsoft.ContainerService/managedClusters
appi-byoaks-<suffix>                                         Microsoft.Insights/components
id-byoaks-<suffix>-hosting                                   Microsoft.ManagedIdentity/userAssignedIdentities
id-byoaks-<suffix>-workload                                  Microsoft.ManagedIdentity/userAssignedIdentities
pe-stbyoaks<suffix>-blob.nic.<guid>                          Microsoft.Network/networkInterfaces
privatelink.blob.core.windows.net                            Microsoft.Network/privateDnsZones
privatelink.blob.core.windows.net/link-aks-vnet              Microsoft.Network/privateDnsZones/virtualNetworkLinks
pe-stbyoaks<suffix>-blob                                     Microsoft.Network/privateEndpoints
log-byoaks-<suffix>                                          Microsoft.OperationalInsights/workspaces
stbyoaks<suffix>                                             Microsoft.Storage/storageAccounts
```

### 3) 남은 리소스 확인

👁️ **설명**

리소스 그룹, AKS가 만든 노드 리소스 그룹(`MC_*`), soft-delete된 Foundry 계정이 모두 남지 않았는지 확인합니다.

🟢 **실행**

```powershell
# 실습 리소스 그룹이 남아 있는지(false가 정상)
az group exists -n $rg
# AKS가 자동으로 만든 노드 리소스 그룹(MC_*)이 남아 있는지(0이 정상)
@(az group list -o json | ConvertFrom-Json | Where-Object name -like "MC_$($rg)_*").Count
# soft-delete 상태로 남은 Foundry 계정이 있는지(0이 정상)
@(az cognitiveservices account list-deleted -o json | ConvertFrom-Json | Where-Object name -eq $acct).Count
```

📋 **예상 출력**

```text
false
0
0
```

리소스 그룹, AKS 노드 리소스 그룹, soft-delete된 Foundry 계정이 모두 남지 않았습니다.

### 4) 로컬 파일 정리

👁️ **설명**

`$repo\.azure`에는 kubeconfig(클러스터 접속 정보), 접미사 파일, 06장 2)의 egress 정책 파일이, `work\sample`에는 04장 8)에서 만든 azd 환경 파일이 남아 있습니다. 클러스터가 삭제되었으니 더 쓸 일이 없습니다.

🟢 **실행**

```powershell
# 저장소 루트로 돌아와 실습 kubeconfig, 접미사 파일, egress 정책 파일, 클론한 샘플 폴더 삭제
Set-Location $repo
Remove-Item "$repo\.azure\kubeconfig", "$repo\.azure\suffix.txt", "$repo\.azure\egress-audit.json" -ErrorAction SilentlyContinue
Remove-Item "$repo\work\sample" -Recurse -Force -ErrorAction SilentlyContinue
# 이 셸에 설정한 실습용 환경 변수 제거
Remove-Item Env:\KUBECONFIG, Env:\AZD_ALPHA_ENABLE_AGENTS_BYO_AKS -ErrorAction SilentlyContinue
# 삭제 결과 확인
Test-Path "$repo\work\sample", "$repo\.azure\suffix.txt"
```

📋 **예상 출력**

```text
False
False
```

⚠️ **주의**

다시 실습하려면 [02장 1)](02-provision-aks.md#1-샘플-클론과-repo-지정)부터 시작합니다. 02장 2)에서 새 접미사가 만들어지므로 이전 실습과 이름이 겹치지 않습니다.

## 완료 체크포인트

- `az group delete -n $rg --yes`와 `az cognitiveservices account purge`가 오류 없이 끝났다.
- `az group exists -n $rg`가 `false`다.
- `MC_rg-foundry-byoaks-krc-<suffix>_*` 리소스 그룹과 soft-delete된 Foundry 계정이 0개다.
- 로컬 kubeconfig, 접미사 파일, egress 정책 파일, `work\sample`을 지웠다.
## 트러블슈팅

실습 전체에서 실제로 겪은 문제를 모았습니다.

| # | 증상 | 원인 | 해결 | 상세 |
| --- | --- | --- | --- | --- |
| 1 | `kubectl get nodes`가 `Forbidden ... User does not have access to the resource in Azure` | 02장 클러스터가 Azure RBAC(`--enable-azure-rbac`)를 사용하므로 클러스터 생성자라도 Kubernetes 권한이 없음 | `Azure Kubernetes Service RBAC Cluster Admin`(검증용) 또는 필요한 범위의 역할 할당. 반영까지 약 3.5분 대기 | [02장 6)](02-provision-aks.md#6-kubectl-권한과-kubeconfig-준비) |
| 2 | (예방) 에이전트가 모델을 호출하지 못함 | 에이전트 instance identity에 모델 호출 권한이 자동으로 부여되지 않음 | 첫 호출 전에 Foundry 계정 범위로 `Cognitive Services OpenAI User` 할당. 이번에는 미리 할당하고 1분 기다려 오류 없이 첫 호출 성공 | [04장 4)](04-deploy-invoke-agent.md#4-모델-권한-부여) |
| 3 | `foundry-controller` 로그에 `InitializeSnapshotStorage Outcome=Degraded`가 5분마다 반복, 자동 일시 중지가 동작하지 않음 | 조직 Azure Policy(Modify 효과)가 Storage `publicNetworkAccess`를 `Disabled`로 강제, private endpoint 없음 → 클러스터에서 Blob 호출 시 403 | AKS VNet에 Blob private endpoint와 `privatelink.blob.core.windows.net` DNS 영역 연결. 다음 재시도에서 `Succeeded` | [03장 2)](03-provision-foundry.md#2-hosting-identity-workload-identity-storage와-blob-private-endpoint-생성) |
| 4 | 내 PC에서 `az storage blob list`로 스냅샷 Blob을 조회하면 네트워크 규칙으로 차단됨 | Storage 공용 접근이 `Disabled` (3번과 같은 정책). 의도된 동작 | 컨트롤러·node-agent 로그로 스냅샷 이벤트를 확인 | [1) V2](#추가-검증-결과-2026-12-05) |
| 5 | sandbox 노드 축소 뒤 기존 세션 ID로 호출하면 계속 `HTTP 503` (`upstream connect error ... remote connection failure`) | 제거된 노드의 세션 Pod는 다른 노드로 재생성되지 않음. 컨트롤러 로그 `GetSandbox ... BackendUnavailable`, `Snapshot ... OwnerLost` | 새 세션(`--new-session`)으로 재시도. 축소 전 cordon/drain 또는 세션 유휴 후 축소 | [1) V4](#추가-검증-결과-2026-12-05) |
| 6 | App Insights `requests`에서 실패한 호출도 `resultCode=0` | 503으로 실패한 호출도 성공 코드로 기록됨 | `resultCode`만 보지 말고 duration·클라이언트 오류를 함께 확인 | [1) V3](#추가-검증-결과-2026-12-05) |
| 7 | PowerShell에서 `azd ai agent invoke ... \| Select-Object -First N`으로 출력을 줄이면 응답 일부가 보이지 않음 | 파이프라인이 앞부분만 받고 종료되면서 azd 출력이 끊김 | `azd ... *> file`로 파일에 저장한 뒤 확인 | [04장 트러블슈팅](04-deploy-invoke-agent.md#트러블슈팅) |
| 8 | Windows `az.cmd`에서 `--query`의 JMESPath 인용이 깨짐 | `cmd.exe`를 거치며 따옴표·특수문자가 해석됨 | `-o json \| ConvertFrom-Json`으로 받아 PowerShell에서 필터링 | [01장 3)](01-prerequisites.md#3-권한-quota-리전-가용성-확인) |
| 9 | (이전 azd 흐름) `azd down`이 `409 RequestConflict ... provisioning state is not terminal`로 실패 | 프로젝트·계정 삭제가 비동기로 진행 중 | 기다린 뒤 다시 실행. 이 가이드는 이제 `az group delete` 후 purge하므로 이 단계가 없습니다 | [2)](#2-리소스-그룹-삭제와-foundry-계정-purge) |
| 10 | 정리한 뒤 **같은 이름**의 Foundry 계정으로 다시 배포하면 `409 ... workspace identity changed`, 호출은 `404 ... Subdomain does not map to a resource` | purge한 이전 계정과 같은 이름·서브도메인이 되어 이전 에이전트와 라우팅 정보가 남아 있음(이전 azd 흐름에서 같은 환경 이름을 재사용해 겪음) | 다시 실습할 때는 02장 2)를 다시 실행해 **새 접미사**(새 이름)로 시작합니다 | [02장 2)](02-provision-aks.md#2-변수-설정과-버전vm-크기-확인) |
| 11 | egress 정책을 Enforced로 바꾼 뒤 에이전트 호출이 `egress_policy_denied`(HTTP 403) | 같은 계정의 모델 엔드포인트(`/openai/v1/chat/completions`)와 텔레메트리 호스트도 기본 Deny 대상 | Audit의 App Insights egress 결정 기록으로 필요한 호스트를 찾아 허용 규칙 추가 후 새 세션으로 호출 | [06장 4)](06-egress-control.md#4-특정-url만-허용할-때-반드시-열어야-할-url) |
| 12 | Windows에서 `az rest`로 에이전트를 호출하면 `Unable to encode the output with cp949 encoding` 경고와 함께 응답의 한글이 사라짐 | `az`가 출력을 콘솔 코드 페이지(cp949)로 인코딩하는데, 모델 응답에 cp949에 없는 문자(non-breaking hyphen 등)가 섞임 | 토큰만 `az account get-access-token`으로 받고 호출은 `Invoke-RestMethod`로 실행 | [05장 5)](05-build-agent-framework-agent.md#5-호출과-도구-호출-확인) |
| 13 | 세션 로그에 `...-otlp.foundry-system.svc.cluster.local:4318 ... Connection refused`와 `Failed to export logs batch`가 나오고, 그 시점 텔레메트리가 App Insights에 없음 | AKS 확장 관리자가 `foundry-hosted-agents` Helm 릴리스를 다시 적용하면서 텔레메트리 수집기 DaemonSet(`foundry-user-telemetry`)이 두 번 재시작됨. 2026-12-08에는 유휴 상태에서도 약 10분마다 반복됐고, 그때마다 수집기가 20\~30초 비었음 | 호출 결과에는 영향 없음. 기록이 꼭 필요하면 1\~2분 뒤 다시 호출 | [05장 6)](05-build-agent-framework-agent.md#6-세션-로그에서-도구-루프-확인) |

이전 모듈: [06. 에이전트 egress 통제](./06-egress-control.md) · 다음 모듈: [00. 개요](../README.md)
