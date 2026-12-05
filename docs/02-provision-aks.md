# 02. AKS 프로비저닝 — 샘플 스크립트로 BYO AKS 클러스터 만들기

이 단계에서는 공식 샘플의 `provision_aks.ps1`로 Foundry hosted agent를 올릴 AKS 클러스터와 Kata 격리 sandbox 노드 풀을 만듭니다. 그다음 이 저장소의 `scripts/Test-AksRequirements.ps1`로 문서에 나온 요구사항을 하나씩 확인합니다.

> 공식 문서: [Prerequisites and AKS requirements](https://learn.microsoft.com/en-us/azure/foundry/agents/how-to/hosted-agent-own-aks-prerequisites), [Quickstart: Deploy a hosted agent to AKS](https://learn.microsoft.com/en-us/azure/foundry/agents/quickstarts/quickstart-hosted-agent-own-aks)

## 1. 샘플 클론

샘플은 이 저장소에 복사하지 않고 직접 클론해서 씁니다. 검증에 사용한 커밋은 `7f7e4c3`입니다. 이 저장소 루트에서 실행하고, 루트 경로를 `$repo`에 저장해 둡니다. 이후 장의 명령은 작업 폴더가 바뀌어도 동작하도록 `$repo` 기준 경로를 씁니다. 새 PowerShell 창을 열었다면 저장소 루트에서 `$repo = (Get-Location).Path`를 다시 실행하세요.

```powershell
$repo = (Get-Location).Path
git clone https://github.com/Azure-Samples/foundry-hosted-agents-on-your-aks work\sample
git -C work\sample checkout 7f7e4c3
```

```text
7f7e4c3 Add copyright and license headers
```

## 2. 스크립트가 하는 일

`provision_aks.ps1`은 환경 변수 5개를 읽어 다음 작업을 합니다. `-Apply` 없이 실행하면 계획만 출력합니다.

| 단계 | 내용 |
| --- | --- |
| VM 크기 선택 | 구독에서 쓸 수 있는 SKU를 조회해 System 풀(4 vCPU / 16 GiB 이상)과 sandbox 풀(8 vCPU / 32 GiB 이상)에 맞는 크기를 고릅니다. |
| 클러스터 생성 | `az aks create` — Azure CNI Overlay, network policy `azure`, managed identity, OIDC issuer, Workload Identity, Entra ID 통합 + Azure RBAC |
| sandbox 풀 생성 | `az aks nodepool add -n sandbox` — `User` 모드, `AzureLinux`, `--workload-runtime KataVmIsolation`, 레이블 `agents.ai.azure.com/sandbox-node=true`, SSH 비활성 |
| 하지 않는 일 | ACR 생성, NSG 규칙 변경, ACR 이미지 admission 정책 설정 |

## 3. 리소스 그룹 생성과 미리보기

```powershell
$env:AZURE_SUBSCRIPTION_ID = az account show --query id -o tsv
$env:AZURE_LOCATION      = 'koreacentral'
$env:RESOURCE_GROUP      = 'rg-foundry-byoaks-krc'
$env:AKS_NAME            = 'aks-foundry-byoaks-krc'
$env:KUBERNETES_VERSION  = '1.36.3'

az group create -n $env:RESOURCE_GROUP -l $env:AZURE_LOCATION
.\work\sample\provision_aks.ps1
```

실제 출력(가림 처리):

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

확인한 내용: 리전, 이름, 버전이 의도한 값인지 보고, `AKS_RESOURCE_ID` 값을 기록해 둡니다. 다음 단계의 `azd` 환경에 이 값을 넣습니다.

## 4. Apply

```powershell
.\work\sample\provision_aks.ps1 -Apply
```

실제 출력(발췌, 가림 처리):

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

확인한 내용: Korea Central에서 클러스터와 sandbox 풀이 모두 `Succeeded`가 되기까지 **약 6.6분**이 걸렸습니다. VM 크기는 자동으로 `Standard_D4ds_v5`(System)와 `Standard_D8as_v5`(sandbox)가 선택됐습니다.

## 5. 요구사항 검사

문서의 AKS 요구사항을 사람이 하나씩 비교하면 빠뜨리기 쉽습니다. 그래서 `az aks show`와 `az aks nodepool list`의 JSON을 받아 항목별로 판정하는 읽기 전용 스크립트를 만들었습니다. 실패 항목이 있으면 exit code 1을 돌려줍니다.

```powershell
.\scripts\Test-AksRequirements.ps1 -ResourceGroup rg-foundry-byoaks-krc -Name aks-foundry-byoaks-krc
```

실제 출력:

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

확인한 내용: 11개 항목이 모두 통과했습니다. sandbox 노드 이미지는 `AKSAzureLinux-V3katagen2-202611.13.0`으로, 문서가 요구하는 `202608.14.0`보다 최신입니다.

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

## 6. 노드 확인 (`kubectl`)

### Azure RBAC 권한 부여

샘플 스크립트는 `--enable-aad --enable-azure-rbac`로 클러스터를 만듭니다. 이 경우 Kubernetes API 접근은 Azure RBAC의 **데이터 평면 역할**로 판단하므로, 구독 Owner라도 `kubectl`이 거부됩니다.

```text
Error from server (Forbidden): nodes is forbidden: User "<user-upn>" cannot list resource "nodes" in API group "" at the cluster scope: User does not have access to the resource in Azure. Update role assignment to allow access.
```

검증용 클러스터에 한해 본인에게 클러스터 범위로 `Azure Kubernetes Service RBAC Cluster Admin`을 할당했습니다. 운영 환경에서는 필요한 범위와 역할(예: 네임스페이스 범위 Reader)로 좁히는 것이 좋습니다.

```powershell
$aksId = az aks show -g rg-foundry-byoaks-krc -n aks-foundry-byoaks-krc --query id -o tsv
$me    = az ad signed-in-user show --query id -o tsv
az role assignment create --assignee-object-id $me --assignee-principal-type User `
  --role "Azure Kubernetes Service RBAC Cluster Admin" --scope $aksId
```

역할이 반영되기까지 **약 3.5분**이 걸렸습니다. 그 전까지는 같은 Forbidden 오류가 납니다.

### kubeconfig 준비와 노드 목록

```powershell
az aks get-credentials -g rg-foundry-byoaks-krc -n aks-foundry-byoaks-krc --file "$repo\.azure\kubeconfig" --overwrite-existing
$env:KUBECONFIG = "$repo\.azure\kubeconfig"
kubelogin convert-kubeconfig -l azurecli
kubectl get nodes -L agents.ai.azure.com/sandbox-node,kubernetes.azure.com/agentpool
```

```text
NAME                                STATUS   ROLES    AGE     VERSION   SANDBOX-NODE   AGENTPOOL
aks-nodepool1-11184876-vmss000000   Ready    <none>   7m44s   v1.36.3                  nodepool1
aks-sandbox-21153894-vmss000000     Ready    <none>   5m29s   v1.36.3   true           sandbox
```

### Kata 관련 레이블과 RuntimeClass

```powershell
kubectl get runtimeclass
kubectl get node aks-sandbox-21153894-vmss000000 --show-labels
```

```text
NAME                HANDLER   AGE
kata-vm-isolation   kata      8m23s
runc                runc      8m23s

agents.ai.azure.com/sandbox-node=true
kubernetes.azure.com/kata-vm-isolation=true
kubernetes.azure.com/node-image-version=AKSAzureLinux-V3katagen2-202611.13.0
kubernetes.azure.com/os-sku-effective=AzureLinux3
```

확인한 내용: sandbox 노드에는 `agents.ai.azure.com/sandbox-node=true`와 `kubernetes.azure.com/kata-vm-isolation=true` 레이블이 붙어 있고, 클러스터에 `kata-vm-isolation` RuntimeClass(handler `kata`)가 생겼습니다. System 노드(Ubuntu 24.04)에는 두 레이블이 모두 없습니다. 이 시점에는 아직 `foundry-system` namespace가 없습니다. Foundry를 연결하면 생깁니다.

## 다음 단계

[03. Foundry 프로비저닝](03-provision-foundry.md)에서 이 클러스터를 `agentHosting`으로 지정해 Foundry 계정과 프로젝트를 만듭니다.
