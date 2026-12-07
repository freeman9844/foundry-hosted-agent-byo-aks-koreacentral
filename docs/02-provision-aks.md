# 02. AKS 프로비저닝 — az CLI로 BYO AKS 클러스터 만들기

> `az aks create`와 `az aks nodepool add`를 한 단계씩 실행해 Kata 격리 sandbox 노드 풀이 있는 AKS 클러스터를 Korea Central에 만들고, 이 저장소의 `Test-AksRequirements.ps1`로 BYO AKS 요구사항 11개를 판정한 뒤 `kubectl`로 노드와 RuntimeClass를 확인합니다.
>
> 공식 문서: [Prerequisites and AKS requirements](https://learn.microsoft.com/en-us/azure/foundry/agents/how-to/hosted-agent-own-aks-prerequisites), [Quickstart: Deploy a hosted agent to AKS](https://learn.microsoft.com/en-us/azure/foundry/agents/quickstarts/quickstart-hosted-agent-own-aks)


## 목표

이 모듈을 완료하면 다음을 할 수 있습니다.

- 공식 샘플을 검증 커밋(`7f7e4c3`)으로 클론하고, 이후 모듈에서 쓸 `$repo` 경로를 정할 수 있습니다.
- BYO AKS 요구사항이 각각 어떤 `az aks create`/`az aks nodepool add` 옵션에 대응하는지 설명할 수 있습니다.
- az CLI 명령으로 System 풀이 있는 클러스터를 만들고 Kata sandbox 풀을 추가할 수 있습니다.
- `Test-AksRequirements.ps1`로 BYO AKS 요구사항을 항목별로 판정할 수 있습니다.
- Azure RBAC 클러스터에서 `kubectl` 권한을 받고, sandbox 노드 레이블과 `kata-vm-isolation` RuntimeClass를 확인할 수 있습니다.

## 예상 소요 시간

20분 (클러스터와 sandbox 풀 생성 약 7분, RBAC 반영 대기 최대 약 4분 포함)

## 시작 전 상태

- [01. 사전 준비](01-prerequisites.md)의 완료 체크포인트를 모두 통과했다.
- PowerShell 작업 폴더가 이 저장소 루트다.
- 같은 구독을 여러 사람이 함께 써도 됩니다. 2)에서 리소스 그룹 이름 끝에 사용자별 임의 접미사(`rg-foundry-byoaks-krc-<suffix>`)를 붙여 서로 겹치지 않게 합니다.


## 태그 범례

| 태그 | 의미 |
|------|------|
| 🟢 **실행** | 직접 입력하거나 수행하는 단계 |
| 👁️ **설명** | 왜 이 단계를 하는지 이해하기 위한 읽기 전용 안내 |
| 📋 **예상 출력** | 2026-12-05\~06 검증 때 실제로 나온 출력(가림 처리)이며, 결과를 비교하는 기준 |
| ⚠️ **주의** | 비용, 순서, 권한, 해석 제한 안내 |


## 진행 순서

1. 샘플을 클론하고 `$repo`를 정합니다.
2. 변수를 정하고 Kubernetes 버전과 VM 크기를 확인합니다.
3. 리소스 그룹과 AKS 클러스터를 만듭니다.
4. Kata sandbox 노드 풀을 추가합니다.
5. BYO AKS 요구사항을 검사합니다.
6. `kubectl` 권한을 받고 kubeconfig를 준비합니다.
7. sandbox 노드 레이블과 RuntimeClass를 확인합니다.

## 0. 새 셸에서 상태 복구 (선택)

<details>
<summary>02 진행 중에 새 PowerShell 창을 열었을 때 실행할 명령 보기</summary>

👁️ **설명**

같은 창을 계속 쓰면 건너뜁니다. 새 창에서는 `$repo`와 2)에서 정한 변수가 사라지므로 먼저 다시 설정합니다.

🟢 **실행**

```powershell
# 저장소 루트로 이동하고 이후 명령의 기준 경로를 $repo에 저장
Set-Location <이 저장소를 클론한 경로>
$repo   = (Get-Location).Path
# 2)에서 저장한 사용자별 접미사를 읽어 리소스 그룹 이름 복구
$suffix = Get-Content "$repo\.azure\suffix.txt"
# 2)에서 정한 공통 변수 복구(구독 ID, 리전, 리소스 이름, 버전, VM 크기)
$sub    = az account show --query id -o tsv
$loc    = 'koreacentral'
$rg     = "rg-foundry-byoaks-krc-$suffix"
$aks    = 'aks-foundry-byoaks-krc'
$k8sVer = '1.36.3'
$sysVm  = 'Standard_D4ds_v5'
$sbxVm  = 'Standard_D8as_v5'
# 6)에서 만든 전용 kubeconfig가 있으면 이 창의 kubectl이 쓰도록 지정
if (Test-Path "$repo\.azure\kubeconfig") { $env:KUBECONFIG = "$repo\.azure\kubeconfig" }
```

📋 **예상 출력**

- 출력은 없습니다. `$repo`가 저장소 루트 경로를 가리키고 `$rg`가 `rg-foundry-byoaks-krc-<suffix>`이면 됩니다.

</details>

### 1) 샘플 클론과 `$repo` 지정

👁️ **설명**

샘플은 이 저장소에 복사하지 않고 `work\sample`에 직접 클론해서 씁니다(`work\`는 git에서 제외됩니다). 이후 모듈의 명령은 작업 폴더가 바뀌어도 동작하도록 저장소 루트를 `$repo`에 저장하고 `$repo` 기준 경로를 씁니다.

🟢 **실행**

```powershell
# 현재 위치(저장소 루트)를 이후 모듈의 기준 경로로 저장
$repo = (Get-Location).Path
# 공식 샘플을 git 제외 폴더인 work\sample에 클론
git clone https://github.com/Azure-Samples/foundry-hosted-agents-on-your-aks work\sample
# 가이드 검증에 쓴 커밋으로 고정해 샘플 변경의 영향을 차단
git -C work\sample checkout 7f7e4c3
# 체크아웃된 커밋이 7f7e4c3인지 확인
git -C work\sample log --oneline -1
```

📋 **예상 출력**

```text
7f7e4c3 Add copyright and license headers
```

⚠️ **주의**

새 PowerShell 창을 열 때마다 저장소 루트에서 `$repo = (Get-Location).Path`를 다시 실행해야 합니다. 각 모듈의 `0. 새 셸에서 상태 복구`에 이 명령이 들어 있습니다.

### 2) 변수 설정과 버전·VM 크기 확인

👁️ **설명**

이후 명령에서 반복해서 쓰는 값을 PowerShell 변수로 정합니다. VM 크기는 BYO AKS 최소 사양(System 풀 4 vCPU / 16 GiB 이상, sandbox 풀 8 vCPU / 32 GiB 이상)을 만족하면서 Korea Central에서 제한 없이 쓸 수 있는 크기로 정했습니다.

| 변수 | 값 | 용도 |
| --- | --- | --- |
| `$sub` | 현재 구독 ID | `az aks create --subscription` |
| `$loc` | `koreacentral` | 리소스 그룹과 클러스터 리전 |
| `$suffix` | 임의 소문자·숫자 5자(예: `52i4y`) | 사용자별로 리소스 그룹과 03장의 전역 고유 이름(스토리지, ACR, Foundry)이 겹치지 않게 하는 접미사 |
| `$rg` | `rg-foundry-byoaks-krc-$suffix` | 리소스 그룹. 03장에서 Foundry 리소스도 같은 그룹에 만듭니다 |
| `$aks` | `aks-foundry-byoaks-krc` | AKS 클러스터 이름 |
| `$k8sVer` | `1.36.3` | Kubernetes 버전(요구사항: 1.31 이상) |
| `$sysVm` | `Standard_D4ds_v5` | System 풀 VM 크기(4 vCPU / 16 GiB) |
| `$sbxVm` | `Standard_D8as_v5` | sandbox 풀 VM 크기(8 vCPU / 32 GiB) |

🟢 **실행**

```powershell
# 현재 로그인한 구독 ID를 변수에 저장
$sub    = az account show --query id -o tsv
# 소문자 a-z와 숫자 0-9 중 5자를 임의로 뽑아 사용자별 접미사 생성
$suffix = -join ((97..122) + (48..57) | Get-Random -Count 5 | ForEach-Object { [char]$_ })
# 새 창에서도 같은 값을 쓰도록 git 제외 폴더 .azure\에 저장
New-Item -ItemType Directory -Force "$repo\.azure" | Out-Null
Set-Content "$repo\.azure\suffix.txt" $suffix
# 리전과 리소스 그룹·클러스터 이름(클러스터는 그룹 안에서만 고유하면 되므로 접미사 없음)
$loc    = 'koreacentral'
$rg     = "rg-foundry-byoaks-krc-$suffix"
$aks    = 'aks-foundry-byoaks-krc'
# Kubernetes 버전(1.31 이상)과 System/sandbox 풀 VM 크기
$k8sVer = '1.36.3'
$sysVm  = 'Standard_D4ds_v5'
$sbxVm  = 'Standard_D8as_v5'
# 이번에 정해진 리소스 그룹 이름 확인
$rg
```

📋 **예상 출력**

접미사는 실행할 때마다 달라집니다. 이 가이드의 출력 예시는 `<suffix>`로 표기합니다.

```text
rg-foundry-byoaks-krc-<suffix>
```

⚠️ **주의**

- `$suffix`를 잃어버리면 이후 모듈에서 리소스를 찾지 못합니다. 값은 `.azure\suffix.txt`에 저장되고, 각 모듈의 `0. 새 셸에서 상태 복구`가 이 파일을 읽습니다.
- 2)를 다시 실행하면 새 접미사가 만들어져 파일을 덮어씁니다. 이미 리소스를 만든 뒤라면 2)를 다시 실행하지 말고 0.의 복구 명령을 쓰세요.

🟢 **실행**

정한 Kubernetes 버전을 Korea Central에서 지원하는지 확인합니다.

```powershell
# 리전에서 지원하는 모든 패치 버전(예: 1.36.3)을 목록으로 추출
$versions = (az aks get-versions -l $loc -o json | ConvertFrom-Json).values |
  ForEach-Object { $_.patchVersions.PSObject.Properties.Name }
# 정한 버전이 목록에 있으면 True
$versions -contains $k8sVer
```

📋 **예상 출력**

```text
WARNING: The behavior of this command has been altered by the following extension: aks-preview
True
```

🟢 **실행**

두 VM 크기에 리전 제한이 없는지 확인합니다.

```powershell
# System/sandbox 풀 VM 크기의 가용 영역과 리전 제한(Restrictions) 조회
az vm list-skus -l $loc --resource-type virtualMachines --size $sysVm -o table
az vm list-skus -l $loc --resource-type virtualMachines --size $sbxVm -o table
```

📋 **예상 출력**

2026-12-06 실제 출력:

```text
ResourceType     Locations     Name              Zones    Restrictions
---------------  ------------  ----------------  -------  --------------
virtualMachines  KoreaCentral  Standard_D4ds_v5  1,2,3    None
ResourceType     Locations     Name              Zones    Restrictions
---------------  ------------  ----------------  -------  --------------
virtualMachines  KoreaCentral  Standard_D8as_v5  1,2,3    None
```

⚠️ **주의**

`False`가 나오면 `$versions`에서 1.31 이상 버전을 골라 `$k8sVer`를 바꿉니다. `Restrictions`가 `None`이 아니면 같은 사양의 다른 크기(예: `Standard_D8ds_v5`)로 바꾸고, [01장 3)](01-prerequisites.md#3-권한-quota-리전-가용성-확인)에서 그 VM 패밀리의 quota를 다시 확인합니다.

### 3) 리소스 그룹과 AKS 클러스터 생성

👁️ **설명**

BYO AKS 요구사항 중 클러스터 수준 항목을 `az aks create` 옵션으로 한 번에 맞춥니다. 각 옵션은 다음과 같이 요구사항에 대응합니다.

| 옵션 | 의미 | 대응하는 요구사항 |
| --- | --- | --- |
| `--kubernetes-version $k8sVer` | Kubernetes 1.36.3 | 1.31 이상 |
| `--node-vm-size $sysVm --node-count 1` | 기본 풀(`nodepool1`)을 System 모드 1대로 생성 | System 풀 1개 이상 |
| `--network-plugin azure --network-plugin-mode overlay` | Azure CNI Overlay | Azure CNI Overlay 또는 pod subnet |
| `--network-policy azure` | Azure Network Policy Manager | network policy 엔진 필수(`none` 불가) |
| `--enable-managed-identity` | 시스템 할당 관리 ID | 관리 ID 사용 |
| `--enable-oidc-issuer --enable-workload-identity` | OIDC issuer와 Workload Identity | Foundry 에이전트 ID 연동에 필수 |
| `--enable-aad --enable-azure-rbac` | Entra ID 통합과 Kubernetes Azure RBAC | 필수는 아니지만 로컬 계정 대신 Entra ID로 접근을 통제합니다 |
| `--no-ssh-key` | 노드에 SSH 키를 넣지 않음 | 보안 기본값 |

ACR 생성, NSG 규칙 변경, ACR 이미지 admission 정책은 이 단계에서 설정하지 않습니다.

🟢 **실행**

```powershell
# Korea Central에 실습용 리소스 그룹 생성
az group create -n $rg -l $loc -o table

# 요구사항(CNI Overlay, network policy, OIDC·Workload Identity 등)을 갖춘 클러스터 생성
# System 풀 1대로 시작하며 완료까지 약 5분 소요, --output none으로 결과 JSON 생략
az aks create --subscription $sub -g $rg -n $aks --location $loc `
  --kubernetes-version $k8sVer --node-vm-size $sysVm --node-count 1 `
  --network-plugin azure --network-plugin-mode overlay --network-policy azure `
  --enable-managed-identity --enable-oidc-issuer --enable-workload-identity `
  --enable-aad --enable-azure-rbac --no-ssh-key --output none
```

📋 **예상 출력**

2026-12-06 실제 출력입니다. `az aks create`는 `--output none`이라 경고만 출력하고, 완료될 때까지 프롬프트가 돌아오지 않습니다.

```text
Location      Name
------------  ------------------------------
koreacentral  rg-foundry-byoaks-krc-<suffix>
WARNING: The behavior of this command has been altered by the following extension: aks-preview
WARNING: The new node pool will enable SSH access, recommended to use '--ssh-access disabled' option to disable SSH access for the node pool to make it more secure.
```

Korea Central에서 `az aks create`가 끝나기까지 **5분 23초**가 걸렸습니다.

🟢 **실행**

클러스터 설정이 의도대로 들어갔는지 확인합니다. Windows의 `az.cmd`는 `{}`가 들어간 `--query`를 제대로 넘기지 못하므로 JSON을 받아 PowerShell에서 필드를 고릅니다.

```powershell
# 클러스터 정보를 JSON으로 받아 PowerShell 객체로 변환
$c = az aks show -g $rg -n $aks -o json | ConvertFrom-Json
# 요구사항과 관련된 필드만 골라 한눈에 출력
[pscustomobject]@{
  Name       = $c.name
  Location   = $c.location
  Version    = $c.currentKubernetesVersion
  State      = $c.provisioningState
  Network    = "$($c.networkProfile.networkPlugin)/$($c.networkProfile.networkPluginMode)/$($c.networkProfile.networkPolicy)"
  Oidc       = $c.oidcIssuerProfile.enabled
  WorkloadId = $c.securityProfile.workloadIdentity.enabled
  AzureRbac  = $c.aadProfile.enableAzureRbac
} | Format-List
```

📋 **예상 출력**

```text
Name       : aks-foundry-byoaks-krc
Location   : koreacentral
Version    : 1.36.3
State      : Succeeded
Network    : azure/overlay/azure
Oidc       : True
WorkloadId : True
AzureRbac  : True
```

⚠️ **주의**

- 이 시점부터 System 노드 비용이 발생하고, 4)를 마치면 노드 2대(시간당 약 USD 0.70, [README 비용 개요](../README.md#비용-개요) 참고)가 됩니다. 실습을 중단할 때는 [06장 정리](06-troubleshooting-cleanup.md#2-리소스-그룹-삭제와-foundry-계정-purge)를 실행하세요.
- SSH 경고는 System 풀의 SSH 서비스가 켜진다는 안내입니다. `--no-ssh-key`로 키를 넣지 않았으므로 이 실습에서는 그대로 둡니다. 운영 환경에서는 `--ssh-access disabled`를 함께 지정하는 것을 검토하세요(이 가이드에서는 검증하지 않음).
- 터미널을 오래 붙잡아 두기 싫다면 `--no-wait`를 붙이고 `az aks wait -g $rg -n $aks --created`로 완료를 기다려도 됩니다.

### 4) Kata sandbox 노드 풀 추가

👁️ **설명**

Foundry는 세션 Pod를 Kata VM 격리 노드에만 올립니다. 그래서 sandbox 전용 User 풀을 따로 추가합니다.

| 옵션 | 의미 | 대응하는 요구사항 |
| --- | --- | --- |
| `-n sandbox --mode User` | 이름이 `sandbox`인 User 모드 풀 | sandbox 풀은 User 모드 |
| `--node-vm-size $sbxVm --node-count 1` | 8 vCPU / 32 GiB 노드 1대 | 8 vCPU / 32 GiB 이상, 노드 1개 이상 |
| `--os-sku AzureLinux` | Azure Linux 3 노드 이미지 | Azure Linux 필수 |
| `--workload-runtime KataVmIsolation` | Pod마다 경량 VM으로 격리하는 Kata 런타임. `kata-vm-isolation` RuntimeClass가 생깁니다 | Kata VM 격리 필수 |
| `--labels agents.ai.azure.com/sandbox-node=true` | Foundry가 sandbox 노드를 고르는 레이블 | 레이블 필수 |
| `--ssh-access disabled` | 노드 SSH 비활성(preview 옵션) | 보안 기본값 |

🟢 **실행**

```powershell
# Azure Linux + Kata VM 격리 런타임의 sandbox User 풀 추가(약 2분)
# Foundry가 sandbox 노드를 찾는 레이블을 붙이고 노드 SSH는 비활성
az aks nodepool add -g $rg --cluster-name $aks -n sandbox --mode User `
  --node-vm-size $sbxVm --node-count 1 --os-sku AzureLinux `
  --workload-runtime KataVmIsolation `
  --labels agents.ai.azure.com/sandbox-node=true `
  --ssh-access disabled --output none
# System 풀과 sandbox 풀이 모두 Succeeded인지 목록으로 확인
az aks nodepool list -g $rg --cluster-name $aks -o table
```

📋 **예상 출력**

2026-12-06 실제 출력:

```text
WARNING: Argument '--ssh-access' is in preview and under development. Reference and support levels: https://aka.ms/CLI_refstatus
WARNING: The behavior of this command has been altered by the following extension: aks-preview
Name       OsType    VmSize            Count    MaxPods    ProvisioningState    Mode
---------  --------  ----------------  -------  ---------  -------------------  ------
nodepool1  Linux     Standard_D4ds_v5  1        250        Succeeded            System
sandbox    Linux     Standard_D8as_v5  1        250        Succeeded            User
```

sandbox 풀 추가에는 **1분 46초**가 걸렸습니다. 클러스터 생성과 합쳐 약 7분입니다.

🟢 **실행**

sandbox 풀의 런타임, 레이블, 노드 이미지를 확인합니다.

```powershell
# sandbox 풀 정보를 JSON으로 받아 PowerShell 객체로 변환
$p = az aks nodepool show -g $rg --cluster-name $aks -n sandbox -o json | ConvertFrom-Json
# 모드, OS, 런타임, 레이블, SSH, 노드 이미지 등 요구사항 관련 필드 출력
[pscustomobject]@{
  Mode            = $p.mode
  OsSku           = $p.osSku
  WorkloadRuntime = $p.workloadRuntime
  SandboxLabel    = $p.nodeLabels.'agents.ai.azure.com/sandbox-node'
  SshAccess       = $p.securityProfile.sshAccess
  NodeImage       = $p.nodeImageVersion
  State           = $p.provisioningState
} | Format-List
```

📋 **예상 출력**

```text
Mode            : User
OsSku           : AzureLinux
WorkloadRuntime : KataVmIsolation
SandboxLabel    : true
SshAccess       : Disabled
NodeImage       : AKSAzureLinux-V3katagen2-202611.13.0
State           : Succeeded
```

⚠️ **주의**

`--workload-runtime KataVmIsolation`과 `--ssh-access`는 [01장 1)](01-prerequisites.md#1-도구와-확장-업데이트)에서 설치한 `aks-preview` 확장이 있어야 인식됩니다. `unrecognized arguments` 오류가 나면 확장을 다시 설치합니다. 클러스터 리소스 ID는 03장에서 `az aks show --query id`로 다시 조회하므로 따로 적어 두지 않아도 됩니다.

👁️ **설명**

Azure Portal에서도 같은 결과를 확인할 수 있습니다. 클러스터의 **Settings > Node pools**에서 `sandbox`(User, Azure Linux)와 `nodepool1`(System, Ubuntu Linux)이 모두 `Succeeded`, `Running`이면 됩니다. 아래 화면은 접미사를 붙이기 전 검증 환경이라 리소스 그룹 이름에 접미사가 없습니다.

![Azure Portal의 AKS Node pools 화면. sandbox(User, Azure Linux)와 nodepool1(System, Ubuntu Linux)이 Succeeded, Running 상태](images/02-portal-node-pools.png)

### 5) BYO AKS 요구사항 검사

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
# 읽기 전용 검사 스크립트로 BYO AKS 요구사항 11개를 항목별 판정
# 실패 항목이 하나라도 있으면 exit code 1 반환
& "$repo\scripts\Test-AksRequirements.ps1" -ResourceGroup $rg -Name $aks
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

### 6) `kubectl` 권한과 kubeconfig 준비

👁️ **설명**

3)에서 `--enable-aad --enable-azure-rbac`로 클러스터를 만들었습니다. 이 경우 Kubernetes API 접근은 Azure RBAC의 **데이터 평면 역할**로 판단하므로, 구독 Owner라도 `kubectl`이 거부됩니다. 검증용 클러스터에 한해 본인에게 클러스터 범위로 `Azure Kubernetes Service RBAC Cluster Admin`을 할당합니다.

🟢 **실행**

```powershell
# 역할 할당 범위로 쓸 클러스터 리소스 ID 조회
$aksId = az aks show -g $rg -n $aks --query id -o tsv
# 로그인한 사용자의 Entra 개체 ID 조회
$me    = az ad signed-in-user show --query id -o tsv
# Azure RBAC 클러스터라 Owner라도 데이터 평면 역할이 필요하므로 클러스터 범위로 할당
az role assignment create --assignee-object-id $me --assignee-principal-type User `
  --role "Azure Kubernetes Service RBAC Cluster Admin" --scope $aksId
```

🟢 **실행**

kubeconfig는 이 저장소의 `.azure\kubeconfig`(git에서 제외)에 따로 저장해 기본 `~\.kube\config`를 건드리지 않습니다.

```powershell
# 클러스터 자격 증명을 기본 ~\.kube\config 대신 저장소 전용 파일에 저장
az aks get-credentials -g $rg -n $aks --file "$repo\.azure\kubeconfig" --overwrite-existing
# 현재 PowerShell 세션의 kubectl이 전용 kubeconfig를 쓰도록 지정
$env:KUBECONFIG = "$repo\.azure\kubeconfig"
# 브라우저 로그인 없이 az CLI 토큰으로 인증하도록 kubeconfig 변환
kubelogin convert-kubeconfig -l azurecli
# 노드 목록에 sandbox 레이블과 노드 풀 이름을 열로 추가해 조회
kubectl get nodes -L agents.ai.azure.com/sandbox-node,kubernetes.azure.com/agentpool
```

📋 **예상 출력**

```text
NAME                                STATUS   ROLES    AGE     VERSION   SANDBOX-NODE   AGENTPOOL
aks-nodepool1-11184876-vmss000000   Ready    <none>   7m44s   v1.36.3                  nodepool1
aks-sandbox-21153894-vmss000000     Ready    <none>   5m29s   v1.36.3   true           sandbox
```

⚠️ **주의**

역할이 반영되기까지 2026-12-05에는 **약 3.5분**, 2026-12-06에는 수 초가 걸렸습니다. 반영 전에는 다음 오류가 납니다. 기다렸다가 `kubectl get nodes`만 다시 실행하면 됩니다. 운영 환경에서는 필요한 범위와 역할(예: 네임스페이스 범위 Reader)로 좁히세요.

```text
Error from server (Forbidden): nodes is forbidden: User "<user-upn>" cannot list resource "nodes" in API group "" at the cluster scope: User does not have access to the resource in Azure. Update role assignment to allow access.
```

### 7) sandbox 노드 레이블과 RuntimeClass 확인

👁️ **설명**

Foundry가 세션 Pod를 올릴 노드는 레이블로 고릅니다. sandbox 노드에 두 레이블이 있는지, 클러스터에 Kata RuntimeClass가 생겼는지 확인합니다.

🟢 **실행**

```powershell
# Kata 런타임 사용에 필요한 kata-vm-isolation RuntimeClass 존재 확인
kubectl get runtimeclass
# sandbox 레이블이 붙은 노드만 골라 전체 레이블 출력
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
- `az aks nodepool list`에서 `nodepool1`(System)과 `sandbox`(User)가 모두 `Succeeded`다.
- sandbox 풀이 `AzureLinux`, `KataVmIsolation`, 레이블 `agents.ai.azure.com/sandbox-node=true`로 만들어졌다.
- `Test-AksRequirements.ps1`이 `All BYO AKS requirement checks passed.`를 출력했다.
- `kubectl get nodes`에서 System 노드 1대와 `SANDBOX-NODE=true`인 노드 1대가 Ready다.
- `kata-vm-isolation` RuntimeClass가 있다.

## 트러블슈팅

| 증상 | 확인 명령 | 조치 |
| --- | --- | --- |
| `kubectl get nodes`가 `Forbidden ... User does not have access to the resource in Azure` | `az role assignment list --scope $aksId --assignee $me -o table` | Azure RBAC 클러스터는 Owner라도 데이터 평면 역할이 필요합니다. 6)의 역할 할당 후 최대 약 4분 기다립니다 |
| `kubectl`이 브라우저 로그인 창을 띄우거나 `devicecode`를 요구한다 | `kubectl config view --minify` | `kubelogin convert-kubeconfig -l azurecli`를 다시 실행해 Azure CLI 토큰을 쓰게 합니다 |
| `kubectl`이 다른 클러스터를 가리킨다 | `$env:KUBECONFIG`, `kubectl config current-context` | `$env:KUBECONFIG = "$repo\.azure\kubeconfig"`를 다시 설정합니다 |
| `Test-AksRequirements.ps1`에서 `NodeImage`가 False | `az aks nodepool show -g rg-foundry-byoaks-krc --cluster-name aks-foundry-byoaks-krc -n sandbox --query nodeImageVersion` | `az aks nodepool upgrade --node-image-only`로 sandbox 풀 노드 이미지를 올립니다 |
| `az aks create`/`az aks nodepool add`가 SKU 제한(`SkuNotAvailable`)이나 quota 부족으로 실패한다 | `az vm list-skus -l koreacentral --size Standard_D8as_v5 -o table`, `az vm list-usage -l koreacentral -o table` | 2)의 VM 크기를 제한 없는 같은 사양 크기로 바꾸고, 01장 3)의 quota를 다시 확인합니다 |
| `az aks nodepool add`가 `unrecognized arguments: --workload-runtime` 또는 `--ssh-access` | `az extension list -o table` | `az extension add --name aks-preview --upgrade`로 확장을 설치합니다 |

이전 모듈: [01. 사전 준비](./01-prerequisites.md) · 다음 모듈: [03. Foundry 프로비저닝](./03-provision-foundry.md)
