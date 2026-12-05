# 02. AKS 프로비저닝 — 샘플 스크립트로 BYO AKS 클러스터 만들기

> 공식 샘플의 `provision_aks.ps1`로 Kata 격리 sandbox 노드 풀이 있는 AKS 클러스터를 Korea Central에 만들고, 이 저장소의 `Test-AksRequirements.ps1`로 BYO AKS 요구사항 11개를 판정한 뒤 `kubectl`로 노드와 RuntimeClass를 확인합니다.
>
> 공식 문서: [Prerequisites and AKS requirements](https://learn.microsoft.com/en-us/azure/foundry/agents/how-to/hosted-agent-own-aks-prerequisites), [Quickstart: Deploy a hosted agent to AKS](https://learn.microsoft.com/en-us/azure/foundry/agents/quickstarts/quickstart-hosted-agent-own-aks)


## 목표

이 모듈을 완료하면 다음을 할 수 있습니다.

- 공식 샘플을 검증 커밋(`7f7e4c3`)으로 클론하고, 이후 모듈에서 쓸 `$repo` 경로를 정할 수 있습니다.
- `provision_aks.ps1`의 미리보기와 `-Apply` 실행으로 System 풀과 Kata sandbox 풀을 만들 수 있습니다.
- `Test-AksRequirements.ps1`로 BYO AKS 요구사항을 항목별로 판정할 수 있습니다.
- Azure RBAC 클러스터에서 `kubectl` 권한을 받고, sandbox 노드 레이블과 `kata-vm-isolation` RuntimeClass를 확인할 수 있습니다.

## 예상 소요 시간

20분 (클러스터 생성 약 7분, RBAC 반영 대기 약 4분 포함)

## 시작 전 상태

- [01. 사전 준비](01-prerequisites.md)의 완료 체크포인트를 모두 통과했다.
- PowerShell 작업 폴더가 이 저장소 루트다.
- 리소스 그룹 `rg-foundry-byoaks-krc`가 아직 없다(`az group exists -n rg-foundry-byoaks-krc`가 `false`).


## 태그 범례

| 태그 | 의미 |
|------|------|
| 🟢 **실행** | 직접 입력하거나 수행하는 단계 |
| 👁️ **설명** | 왜 이 단계를 하는지 이해하기 위한 읽기 전용 안내 |
| 📋 **예상 출력** | 2026-12-05 검증 때 실제로 나온 출력(가림 처리)이며, 결과를 비교하는 기준 |
| ⚠️ **주의** | 비용, 순서, 권한, 해석 제한 안내 |


## 진행 순서

1. 샘플을 클론하고 `$repo`를 정합니다.
2. 환경 변수를 정하고 스크립트를 미리보기로 실행합니다.
3. `-Apply`로 클러스터와 sandbox 풀을 만듭니다.
4. BYO AKS 요구사항을 검사합니다.
5. `kubectl` 권한을 받고 kubeconfig를 준비합니다.
6. sandbox 노드 레이블과 RuntimeClass를 확인합니다.

## 0. 새 셸에서 상태 복구 (선택)

<details>
<summary>02 진행 중에 새 PowerShell 창을 열었을 때 실행할 명령 보기</summary>

👁️ **설명**

같은 창을 계속 쓰면 건너뜁니다. 새 창에서는 `$repo`와 2)에서 정한 환경 변수가 사라지므로 먼저 다시 설정합니다.

🟢 **실행**

```powershell
Set-Location <이 저장소를 클론한 경로>
$repo = (Get-Location).Path
$env:AZURE_SUBSCRIPTION_ID = az account show --query id -o tsv
$env:AZURE_LOCATION      = 'koreacentral'
$env:RESOURCE_GROUP      = 'rg-foundry-byoaks-krc'
$env:AKS_NAME            = 'aks-foundry-byoaks-krc'
$env:KUBERNETES_VERSION  = '1.36.3'
if (Test-Path "$repo\.azure\kubeconfig") { $env:KUBECONFIG = "$repo\.azure\kubeconfig" }
```

📋 **예상 출력**

- 출력은 없습니다. `$repo`가 저장소 루트 경로를 가리키면 됩니다.

</details>

### 1) 샘플 클론과 `$repo` 지정

👁️ **설명**

샘플은 이 저장소에 복사하지 않고 `work\sample`에 직접 클론해서 씁니다(`work\`는 git에서 제외됩니다). 이후 모듈의 명령은 작업 폴더가 바뀌어도 동작하도록 저장소 루트를 `$repo`에 저장하고 `$repo` 기준 경로를 씁니다.

🟢 **실행**

```powershell
$repo = (Get-Location).Path
git clone https://github.com/Azure-Samples/foundry-hosted-agents-on-your-aks work\sample
git -C work\sample checkout 7f7e4c3
git -C work\sample log --oneline -1
```

📋 **예상 출력**

```text
7f7e4c3 Add copyright and license headers
```

⚠️ **주의**

새 PowerShell 창을 열 때마다 저장소 루트에서 `$repo = (Get-Location).Path`를 다시 실행해야 합니다. 각 모듈의 `0. 새 셸에서 상태 복구`에 이 명령이 들어 있습니다.

### 2) 환경 변수와 미리보기

👁️ **설명**

`provision_aks.ps1`은 환경 변수 5개를 읽어 다음 작업을 합니다. `-Apply` 없이 실행하면 계획만 출력하므로, 먼저 리전, 이름, 버전을 눈으로 확인합니다.

| 단계 | 내용 |
| --- | --- |
| VM 크기 선택 | 구독에서 쓸 수 있는 SKU를 조회해 System 풀(4 vCPU / 16 GiB 이상)과 sandbox 풀(8 vCPU / 32 GiB 이상)에 맞는 크기를 고릅니다. |
| 클러스터 생성 | `az aks create` — Azure CNI Overlay, network policy `azure`, managed identity, OIDC issuer, Workload Identity, Entra ID 통합 + Azure RBAC |
| sandbox 풀 생성 | `az aks nodepool add -n sandbox` — `User` 모드, `AzureLinux`, `--workload-runtime KataVmIsolation`, 레이블 `agents.ai.azure.com/sandbox-node=true`, SSH 비활성 |
| 하지 않는 일 | ACR 생성, NSG 규칙 변경, ACR 이미지 admission 정책 설정 |

🟢 **실행**

```powershell
$env:AZURE_SUBSCRIPTION_ID = az account show --query id -o tsv
$env:AZURE_LOCATION      = 'koreacentral'
$env:RESOURCE_GROUP      = 'rg-foundry-byoaks-krc'
$env:AKS_NAME            = 'aks-foundry-byoaks-krc'
$env:KUBERNETES_VERSION  = '1.36.3'

az group create -n $env:RESOURCE_GROUP -l $env:AZURE_LOCATION
& "$repo\work\sample\provision_aks.ps1"
```

📋 **예상 출력**

2026-12-05 실제 출력(가림 처리):

```text
Mode:                    preview
Subscription:            <subscription-id>
Location:                koreacentral
Resource group:          rg-foundry-byoaks-krc
AKS cluster:             aks-foundry-byoaks-krc
Kubernetes version:      1.36.3
System node VM size:     auto (minimum 4 vCPU / 16 GiB)
Sandbox node VM size:    auto (minimum 8 vCPU / 32 GiB)
Sandbox node pool:       sandbox (AzureLinux / KataVmIsolation)
Image admission policy:  not configured by this script

FOUNDRY_RESOURCE_GROUP_ID=/subscriptions/<subscription-id>/resourceGroups/rg-foundry-byoaks-krc
AKS_RESOURCE_ID=/subscriptions/<subscription-id>/resourceGroups/rg-foundry-byoaks-krc/providers/Microsoft.ContainerService/managedClusters/aks-foundry-byoaks-krc

Preview only. Re-run with -Apply to provision the AKS cluster and sandbox pool.
```

⚠️ **주의**

`Location`이 `koreacentral`, `Kubernetes version`이 `1.36.3`인지 확인합니다. `AKS_RESOURCE_ID`는 03장에서 `azd` 환경에 넣습니다(03장에서는 `az aks show`로 다시 조회하므로 따로 적어 두지 않아도 됩니다).

### 3) Apply로 클러스터와 sandbox 풀 생성

👁️ **설명**

이제 실제로 만듭니다. 스크립트가 VM 크기를 고르고, 클러스터를 만든 뒤 sandbox 풀을 추가하며, 각 단계가 `Succeeded`가 될 때까지 기다립니다.

🟢 **실행**

```powershell
& "$repo\work\sample\provision_aks.ps1" -Apply
```

📋 **예상 출력**

2026-12-05 실제 출력(발췌, 가림 처리):

```text
Received 1289 subscription-available VM SKUs after 8s.
Selected system node VM size:  Standard_D4ds_v5
Selected sandbox node VM size: Standard_D8as_v5
+ az aks create ... --location koreacentral --kubernetes-version 1.36.3 --node-vm-size Standard_D4ds_v5 --node-count 1
  --network-plugin azure --network-plugin-mode overlay --network-policy azure --enable-managed-identity
  --enable-oidc-issuer --enable-workload-identity --enable-aad --enable-azure-rbac --no-ssh-key --output none --no-wait
Waiting for AKS cluster aks-foundry-byoaks-krc: Creating (1/60)
...
Waiting for AKS cluster aks-foundry-byoaks-krc: Creating (13/60)
+ az aks nodepool add ... -n sandbox --mode User --node-count 1 --node-vm-size Standard_D8as_v5 --os-sku AzureLinux
  --workload-runtime KataVmIsolation --labels agents.ai.azure.com/sandbox-node=true --ssh-access disabled --output none --no-wait
Waiting for AKS node pool sandbox: Creating (1/60)
...
AKS provisioning complete. Cluster/pool report Succeeded.
This script did not create ACR resources, change NSG rules, or configure an ACR image-admission policy.
AKS_RESOURCE_ID=/subscriptions/<subscription-id>/resourceGroups/rg-foundry-byoaks-krc/providers/Microsoft.ContainerService/managedClusters/aks-foundry-byoaks-krc
```

Korea Central에서 클러스터와 sandbox 풀이 모두 `Succeeded`가 되기까지 **약 6.6분**이 걸렸습니다. VM 크기는 자동으로 `Standard_D4ds_v5`(System)와 `Standard_D8as_v5`(sandbox)가 선택됐습니다.

⚠️ **주의**

이 시점부터 노드 2대(시간당 약 USD 0.70, [README 비용 개요](../README.md#비용-개요) 참고) 비용이 발생합니다. 실습을 중단할 때는 [06장 정리](06-troubleshooting-cleanup.md#2-azd-down으로-전체-삭제)를 실행하세요.

### 4) BYO AKS 요구사항 검사

👁️ **설명**

문서의 AKS 요구사항을 사람이 하나씩 비교하면 빠뜨리기 쉽습니다. 그래서 `az aks show`와 `az aks nodepool list`의 JSON을 받아 항목별로 판정하는 읽기 전용 스크립트를 만들었습니다. 실패 항목이 있으면 exit code 1을 돌려줍니다.

| 항목 | 판정 기준 |
| --- | --- |
| `KubernetesVersion` | 1.31 이상 |
| `Sku` | AKS Automatic이 아님 |
| `NetworkPlugin` | `azure` + `overlay`, 또는 pod subnet 사용 |
| `NetworkPolicy` | `none`이나 빈 값이 아님 |
| `Identity` | `SystemAssigned` 또는 `UserAssigned` |
| `OidcIssuer`, `WorkloadIdentity` | 활성화 |
| `SystemPool` | `System` 모드 풀 1개 이상 |
| `SandboxPool` | `User` 모드, `AzureLinux`, `KataVmIsolation`, 노드 1개 이상, 레이블 `agents.ai.azure.com/sandbox-node=true` |
| `ProvisioningState` | 클러스터와 sandbox 풀 모두 `Succeeded` |
| `NodeImage` | sandbox 풀 이미지가 `katagen2-202608.14.0` 이상 |

🟢 **실행**

```powershell
& "$repo\scripts\Test-AksRequirements.ps1" -ResourceGroup rg-foundry-byoaks-krc -Name aks-foundry-byoaks-krc
```

📋 **예상 출력**

```text
Check             Pass Expected                                       Actual
-----             ---- --------                                       ------
KubernetesVersion True >= 1.31                                        1.36.3
Sku               True not Automatic                                  Base
NetworkPlugin     True azure + overlay or pod subnet                  azure/overlay
NetworkPolicy     True azure, calico or cilium                        azure
Identity          True SystemAssigned or UserAssigned                 SystemAssigned
OidcIssuer        True enabled                                        True
WorkloadIdentity  True enabled                                        True
SystemPool        True >= 1 System pool                               1
SandboxPool       True User/AzureLinux/KataVmIsolation/count>=1/label sandbox: User/AzureLinux/KataVmIsolation/1/true
ProvisioningState True cluster and sandbox pool Succeeded             Succeeded/Succeeded
NodeImage         True katagen2 >= 202608.14.0                        AKSAzureLinux-V3katagen2-202611.13.0

All BYO AKS requirement checks passed.
```

11개 항목이 모두 통과했습니다. sandbox 노드 이미지는 `AKSAzureLinux-V3katagen2-202611.13.0`으로, 문서가 요구하는 `202608.14.0`보다 최신입니다.

⚠️ **주의**

기존 클러스터를 재사용한다면 sandbox 풀이 여러 개일 때 레이블이 붙은 첫 번째 풀(또는 이름이 `sandbox`인 풀)만 검사합니다.

### 5) `kubectl` 권한과 kubeconfig 준비

👁️ **설명**

샘플 스크립트는 `--enable-aad --enable-azure-rbac`로 클러스터를 만듭니다. 이 경우 Kubernetes API 접근은 Azure RBAC의 **데이터 평면 역할**로 판단하므로, 구독 Owner라도 `kubectl`이 거부됩니다. 검증용 클러스터에 한해 본인에게 클러스터 범위로 `Azure Kubernetes Service RBAC Cluster Admin`을 할당합니다.

🟢 **실행**

```powershell
$aksId = az aks show -g rg-foundry-byoaks-krc -n aks-foundry-byoaks-krc --query id -o tsv
$me    = az ad signed-in-user show --query id -o tsv
az role assignment create --assignee-object-id $me --assignee-principal-type User `
  --role "Azure Kubernetes Service RBAC Cluster Admin" --scope $aksId
```

🟢 **실행**

kubeconfig는 이 저장소의 `.azure\kubeconfig`(git에서 제외)에 따로 저장해 기본 `~\.kube\config`를 건드리지 않습니다.

```powershell
az aks get-credentials -g rg-foundry-byoaks-krc -n aks-foundry-byoaks-krc --file "$repo\.azure\kubeconfig" --overwrite-existing
$env:KUBECONFIG = "$repo\.azure\kubeconfig"
kubelogin convert-kubeconfig -l azurecli
kubectl get nodes -L agents.ai.azure.com/sandbox-node,kubernetes.azure.com/agentpool
```

📋 **예상 출력**

```text
NAME                                STATUS   ROLES    AGE     VERSION   SANDBOX-NODE   AGENTPOOL
aks-nodepool1-11184876-vmss000000   Ready    <none>   7m44s   v1.36.3                  nodepool1
aks-sandbox-21153894-vmss000000     Ready    <none>   5m29s   v1.36.3   true           sandbox
```

⚠️ **주의**

역할이 반영되기까지 **약 3.5분**이 걸렸습니다. 그 전까지는 다음 오류가 납니다. 기다렸다가 `kubectl get nodes`만 다시 실행하면 됩니다. 운영 환경에서는 필요한 범위와 역할(예: 네임스페이스 범위 Reader)로 좁히세요.

```text
Error from server (Forbidden): nodes is forbidden: User "<user-upn>" cannot list resource "nodes" in API group "" at the cluster scope: User does not have access to the resource in Azure. Update role assignment to allow access.
```

### 6) sandbox 노드 레이블과 RuntimeClass 확인

👁️ **설명**

Foundry가 세션 Pod를 올릴 노드는 레이블로 고릅니다. sandbox 노드에 두 레이블이 있는지, 클러스터에 Kata RuntimeClass가 생겼는지 확인합니다.

🟢 **실행**

```powershell
kubectl get runtimeclass
kubectl get node -l agents.ai.azure.com/sandbox-node=true --show-labels
```

📋 **예상 출력**

RuntimeClass 목록과 sandbox 노드 레이블(발췌)입니다.

```text
NAME                HANDLER   AGE
kata-vm-isolation   kata      8m23s
runc                runc      8m23s

agents.ai.azure.com/sandbox-node=true
kubernetes.azure.com/kata-vm-isolation=true
kubernetes.azure.com/node-image-version=AKSAzureLinux-V3katagen2-202611.13.0
kubernetes.azure.com/os-sku-effective=AzureLinux3
```

sandbox 노드에는 `agents.ai.azure.com/sandbox-node=true`와 `kubernetes.azure.com/kata-vm-isolation=true` 레이블이 붙어 있고, 클러스터에 `kata-vm-isolation` RuntimeClass(handler `kata`)가 생겼습니다. System 노드(Ubuntu 24.04)에는 두 레이블이 모두 없습니다.

⚠️ **주의**

이 시점에는 아직 `foundry-system` namespace가 없습니다. 03장에서 Foundry를 연결하면 생깁니다.

## 완료 체크포인트

- `work\sample`이 커밋 `7f7e4c3`이고, `$repo`가 저장소 루트를 가리킨다.
- `provision_aks.ps1 -Apply`가 `AKS provisioning complete. Cluster/pool report Succeeded.`로 끝났다.
- `Test-AksRequirements.ps1`이 `All BYO AKS requirement checks passed.`를 출력했다.
- `kubectl get nodes`에서 System 노드 1대와 `SANDBOX-NODE=true`인 노드 1대가 Ready다.
- `kata-vm-isolation` RuntimeClass가 있다.

## 트러블슈팅

| 증상 | 확인 명령 | 조치 |
| --- | --- | --- |
| `kubectl get nodes`가 `Forbidden ... User does not have access to the resource in Azure` | `az role assignment list --scope $aksId --assignee $me -o table` | Azure RBAC 클러스터는 Owner라도 데이터 평면 역할이 필요합니다. 5)의 역할 할당 후 약 3.5분 기다립니다 |
| `kubectl`이 브라우저 로그인 창을 띄우거나 `devicecode`를 요구한다 | `kubectl config view --minify` | `kubelogin convert-kubeconfig -l azurecli`를 다시 실행해 Azure CLI 토큰을 쓰게 합니다 |
| `kubectl`이 다른 클러스터를 가리킨다 | `$env:KUBECONFIG`, `kubectl config current-context` | `$env:KUBECONFIG = "$repo\.azure\kubeconfig"`를 다시 설정합니다 |
| `Test-AksRequirements.ps1`에서 `NodeImage`가 False | `az aks nodepool show -g rg-foundry-byoaks-krc --cluster-name aks-foundry-byoaks-krc -n sandbox --query nodeImageVersion` | `az aks nodepool upgrade --node-image-only`로 sandbox 풀 노드 이미지를 올립니다 |
| 스크립트가 VM 크기를 고르지 못한다 | `az vm list-skus -l koreacentral --size Standard_D8as_v5 -o table` | 01장 3)의 quota와 SKU 제한을 다시 확인합니다 |

이전 모듈: [01. 사전 준비](./01-prerequisites.md) · 다음 모듈: [03. Foundry 프로비저닝](./03-provision-foundry.md)
