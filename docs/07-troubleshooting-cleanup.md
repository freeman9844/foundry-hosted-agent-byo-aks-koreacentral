# 07. 리소스 정리

> 실습에서 만든 Azure 리소스를 모두 삭제하고, 남은 리소스와 로컬 파일이 없는지 확인합니다.


## 목표

이 모듈을 완료하면 다음을 할 수 있습니다.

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

1. 리소스 그룹을 삭제하고 Foundry 계정을 purge합니다.
2. 남은 리소스가 없는지 확인합니다.
3. 로컬 파일을 정리합니다.

### 1) 리소스 그룹 삭제와 Foundry 계정 purge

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

### 2) 남은 리소스 확인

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

### 3) 로컬 파일 정리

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

리소스 정리와 다시 실습할 때 겪은 문제입니다. 다른 문제는 각 장의 트러블슈팅을 참고하세요.

| # | 증상 | 원인 | 해결 | 상세 |
| --- | --- | --- | --- | --- |
| 1 | (이전 azd 흐름) `azd down`이 `409 RequestConflict ... provisioning state is not terminal`로 실패 | 프로젝트·계정 삭제가 비동기로 진행 중 | 기다린 뒤 다시 실행. 이 가이드는 이제 `az group delete` 후 purge하므로 이 단계가 없습니다 | [1)](#1-리소스-그룹-삭제와-foundry-계정-purge) |
| 2 | 정리한 뒤 **같은 이름**의 Foundry 계정으로 다시 배포하면 `409 ... workspace identity changed`, 호출은 `404 ... Subdomain does not map to a resource` | purge한 이전 계정과 같은 이름·서브도메인이 되어 이전 에이전트와 라우팅 정보가 남아 있음(이전 azd 흐름에서 같은 환경 이름을 재사용해 겪음) | 다시 실습할 때는 02장 2)를 다시 실행해 **새 접미사**(새 이름)로 시작합니다 | [02장 2)](02-provision-aks.md#2-변수-설정과-버전vm-크기-확인) |

이전 모듈: [06. 에이전트 egress 통제](./06-egress-control.md) · 다음 모듈: [00. 개요](../README.md)
