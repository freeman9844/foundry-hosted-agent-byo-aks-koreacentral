# 03. Foundry 프로비저닝 — az CLI로 Foundry 계정을 AKS에 연결하기

> 02에서 만든 AKS를 Foundry 계정의 **agent hosting 대상**으로 연결합니다. 샘플의 `azd provision`이 한 번에 처리하는 작업을 az CLI 명령으로 나눠, identity, Storage, 역할, Foundry 계정, 모델, 프로젝트, ACR, 모니터링을 하나씩 만들고 연결 결과를 단계마다 확인합니다.
>
> 공식 문서: [Quickstart: Deploy a hosted agent to AKS](https://learn.microsoft.com/en-us/azure/foundry/agents/quickstarts/quickstart-hosted-agent-own-aks), [Hosted agent on your own AKS cluster (preview)](https://learn.microsoft.com/en-us/azure/foundry/agents/concepts/hosted-agent-own-aks), [`az cognitiveservices account create`](https://learn.microsoft.com/en-us/cli/azure/cognitiveservices/account#az-cognitiveservices-account-create)


## 목표

이 모듈을 완료하면 다음을 할 수 있습니다.

- Foundry 계정이 AKS와 연결되는 데 필요한 구성 요소(hosting identity, workload identity, Storage, 역할 4개)와, 스냅샷에 필요한 Blob private endpoint를 설명할 수 있습니다.
- `az cognitiveservices account create --agent-hosting-*` 옵션으로 Foundry 계정을 내 AKS에 연결할 수 있습니다.
- 계정의 `agentHostingConfigurations`, 클러스터의 `Microsoft.Foundry.HostedAgents` 확장, federated credential, `foundry-system` 구성 요소로 연결 결과를 확인할 수 있습니다.
- 모델 배포, 프로젝트, ACR, App Insights 연결과 데이터 평면 역할까지 04장에 필요한 준비를 마칠 수 있습니다.

## 예상 소요 시간

35분 (Foundry 계정 생성 약 8분 30초, Blob private endpoint 생성 약 3분 포함)

## 시작 전 상태

- [02. AKS 프로비저닝](02-provision-aks.md)의 완료 체크포인트를 모두 통과했다.
- `$repo`가 저장소 루트를 가리키고, `$repo\.azure\suffix.txt`에 02장 2)의 접미사가 저장되어 있다.
- `$env:KUBECONFIG`가 `$repo\.azure\kubeconfig`다.
- 리소스 그룹에 역할을 할당할 수 있다(구독 Owner, 또는 Contributor + User Access Administrator).


## 태그 범례

| 태그 | 의미 |
|------|------|
| 🟢 **실행** | 직접 입력하거나 수행하는 단계 |
| 👁️ **설명** | 왜 이 단계를 하는지 이해하기 위한 읽기 전용 안내 |
| 📋 **예상 출력** | 2026-12-07 검증 때 실제로 나온 출력(가림 처리)이며, 결과를 비교하는 기준 |
| ⚠️ **주의** | 비용, 순서, 권한, 해석 제한 안내 |


## 연결 구조 한눈에 보기

Foundry 계정은 `agentHostingConfigurations`라는 속성으로 AKS와 연결됩니다. 이 속성에는 클러스터 외에 두 managed identity와 Storage 계정이 함께 들어가고, 각 identity는 아래 역할로 클러스터와 Storage에 접근합니다.

```mermaid
flowchart LR
    acct["Foundry 계정<br/>agentHostingConfigurations"]
    host["hosting identity<br/>id-byoaks-&lt;suffix&gt;-hosting"]
    wl["workload identity<br/>id-byoaks-&lt;suffix&gt;-workload"]
    aks["AKS<br/>aks-foundry-byoaks-krc"]
    st["Storage<br/>stbyoaks&lt;suffix&gt;"]
    ext["foundry-system<br/>(클러스터 확장)"]
    acct -- "clusterResourceId" --> aks
    acct -- "hostingManagementIdentity" --> host
    acct -- "workloadIdentity" --> wl
    acct -- "storageAccount" --> st
    host -- "Reader<br/>Kubernetes Extension Contributor" --> aks
    host -- "Federated Identity Credential Contributor" --> wl
    wl -- "Storage Blob Data Contributor" --> st
    aks -. "Blob private endpoint<br/>(사설 IP)" .-> st
    aks -- "확장 설치" --> ext
    ext -. "federated credential(OIDC)" .-> wl
```

샘플의 `azd provision`도 같은 일을 합니다. 검증 때 `azd provision`이 남긴 ARM 배포와 이 모듈의 단계는 다음과 같이 대응합니다.

| `azd provision` ARM 배포 | 하는 일 | 이 모듈 |
| --- | --- | --- |
| `byo-prerequisites` | hosting/workload identity, Storage 생성 | 2) |
| (템플릿에 없음) | Blob private endpoint, 사설 DNS 영역 | 2) |
| `byo-cluster-*`(2건), `byo-federation-access`, `byo-storage-access` | 위 그림의 역할 4개 할당 | 3) |
| `foundry-resources` | `agentHostingConfigurations`가 들어간 Foundry 계정, 모델, 프로젝트, ACR | 4), 5), 7) |
| `foundry-monitoring` | Log Analytics, App Insights, 프로젝트 연결 | 7) |


## 진행 순서

1. 변수를 정합니다.
2. hosting identity, workload identity, Storage와 Blob private endpoint를 만듭니다.
3. identity에 역할 4개를 할당합니다.
4. Foundry 계정을 AKS에 연결해 만듭니다.
5. 모델 배포와 프로젝트를 만듭니다.
6. 계정과 클러스터에서 연결 결과를 확인합니다.
7. ACR과 모니터링을 준비합니다.
8. 본인에게 Foundry 데이터 평면 역할을 줍니다.
9. 프로젝트 namespace의 NetworkPolicy를 확인합니다.

## 0. 새 셸에서 상태 복구 (선택)

<details>
<summary>새 PowerShell 창에서 다시 시작할 때 실행할 명령 보기</summary>

👁️ **설명**

같은 창을 계속 쓰면 건너뜁니다. 새 창에서는 `$repo`, kubeconfig 경로와 1)·2)의 변수가 사라지므로 다시 설정합니다.

🟢 **실행**

```powershell
# 저장소 루트로 이동하고 경로를 $repo에 저장
Set-Location <이 저장소를 클론한 경로>
$repo = (Get-Location).Path
# kubectl이 02에서 받은 kubeconfig 파일을 쓰도록 지정
$env:KUBECONFIG = "$repo\.azure\kubeconfig"
# 02장 2)에서 저장한 접미사로 1)의 변수 복구
$suffix = Get-Content "$repo\.azure\suffix.txt"
$sub    = az account show --query id -o tsv
$loc    = 'koreacentral'
$rg     = "rg-foundry-byoaks-krc-$suffix"
$aks    = 'aks-foundry-byoaks-krc'
$acct   = "cog-byoaks-$suffix"
$proj   = 'byoaks-krc'
$hostMi = "id-byoaks-$suffix-hosting"
$wlMi   = "id-byoaks-$suffix-workload"
$st     = "stbyoaks$suffix"
$acr    = "crbyoaks$suffix"
$law    = "log-byoaks-$suffix"
$appi   = "appi-byoaks-$suffix"
$model  = 'gpt-oss-120b'
$aksId  = az aks show -g $rg -n $aks --query id -o tsv
$projEp = "https://$acct.services.ai.azure.com/api/projects/$proj"
# 2) 이후 단계에서 시작한다면 이미 만든 리소스의 ID를 다시 조회(아직 없는 리소스는 빈 값)
$hostId  = az identity show -g $rg -n $hostMi --query id -o tsv 2>$null
$hostPid = az identity show -g $rg -n $hostMi --query principalId -o tsv 2>$null
$wlId    = az identity show -g $rg -n $wlMi   --query id -o tsv 2>$null
$wlPid   = az identity show -g $rg -n $wlMi   --query principalId -o tsv 2>$null
$stId    = az storage account show -g $rg -n $st --query id -o tsv 2>$null
$acctId  = az cognitiveservices account show -g $rg -n $acct --query id -o tsv 2>$null
$projNs  = kubectl get ns -l foundry.ai/hosted-agent-project=true -o jsonpath='{.items[0].metadata.name}' 2>$null
# 클러스터 접속과 노드 Ready 상태를 확인
kubectl get nodes
```

📋 **예상 출력**

- `kubectl get nodes`가 노드 2대를 `Ready`로 보여 줍니다.

</details>

### 1) 변수 설정

👁️ **설명**

이 모듈에서 만들 리소스 이름을 변수로 정합니다. Storage, ACR, Foundry 계정 이름은 Azure 전체에서 고유해야 하므로 02장의 접미사를 붙입니다.

| 변수 | 값 | 용도 |
| --- | --- | --- |
| `$acct` | `cog-byoaks-<suffix>` | Foundry 계정(`kind=AIServices`). 사용자 지정 도메인 이름으로도 씁니다 |
| `$proj` | `byoaks-krc` | Foundry 프로젝트 |
| `$hostMi` | `id-byoaks-<suffix>-hosting` | hosting identity. Foundry가 클러스터에 확장을 설치·관리할 때 씁니다 |
| `$wlMi` | `id-byoaks-<suffix>-workload` | workload identity. 클러스터 안 Foundry 구성 요소가 Workload Identity로 씁니다 |
| `$st` | `stbyoaks<suffix>` | 세션 상태 스냅샷 저장소(고객 소유) |
| `$acr` | `crbyoaks<suffix>` | 에이전트 이미지 레지스트리 |
| `$law`, `$appi` | `log-byoaks-<suffix>`, `appi-byoaks-<suffix>` | 에이전트 trace·로그 |
| `$model` | `gpt-oss-120b` | 샘플 에이전트가 호출하는 모델 배포 |

🟢 **실행**

```powershell
# 02장 2)에서 저장한 접미사를 읽고 02의 공통 변수를 다시 맞춤
$suffix = Get-Content "$repo\.azure\suffix.txt"
$sub    = az account show --query id -o tsv
$loc    = 'koreacentral'
$rg     = "rg-foundry-byoaks-krc-$suffix"
$aks    = 'aks-foundry-byoaks-krc'
# 이 모듈에서 만들 리소스 이름(전역 고유 이름에는 접미사 포함)
$acct   = "cog-byoaks-$suffix"
$proj   = 'byoaks-krc'
$hostMi = "id-byoaks-$suffix-hosting"
$wlMi   = "id-byoaks-$suffix-workload"
$st     = "stbyoaks$suffix"
$acr    = "crbyoaks$suffix"
$law    = "log-byoaks-$suffix"
$appi   = "appi-byoaks-$suffix"
$model  = 'gpt-oss-120b'
# 역할 할당과 계정 연결에 쓸 AKS 리소스 ID
$aksId  = az aks show -g $rg -n $aks --query id -o tsv
$aksId
```

📋 **예상 출력**

```text
/subscriptions/<subscription-id>/resourcegroups/rg-foundry-byoaks-krc-<suffix>/providers/Microsoft.ContainerService/managedClusters/aks-foundry-byoaks-krc
```

### 2) hosting identity, workload identity, Storage와 Blob private endpoint 생성

👁️ **설명**

Foundry 계정이 AKS와 연결되려면 user-assigned managed identity 2개와 Storage 계정 1개가 필요합니다. Storage는 세션 sandbox의 상태 스냅샷을 저장하며, 공유 키와 공개 blob 접근을 끈 Entra ID 전용 계정으로 만듭니다. 클러스터가 사설 네트워크로 Storage에 접근하도록 Blob private endpoint도 이 단계에서 함께 만듭니다.

🟢 **실행**

```powershell
# hosting identity와 workload identity 생성(각 10초 안팎)
az identity create -g $rg -n $hostMi -l $loc -o none
az identity create -g $rg -n $wlMi   -l $loc -o none
# 세션 스냅샷용 Storage: ZRS, TLS 1.2, HTTPS 전용, 공개 blob·공유 키 비활성
az storage account create -g $rg -n $st -l $loc --kind StorageV2 --sku Standard_ZRS `
  --access-tier Hot --min-tls-version TLS1_2 --https-only true `
  --allow-blob-public-access false --allow-shared-key-access false -o none
# 다음 단계에서 쓸 리소스 ID와 principal ID를 변수에 저장
$hostId  = az identity show -g $rg -n $hostMi --query id -o tsv
$hostPid = az identity show -g $rg -n $hostMi --query principalId -o tsv
$wlId    = az identity show -g $rg -n $wlMi   --query id -o tsv
$wlPid   = az identity show -g $rg -n $wlMi   --query principalId -o tsv
$stId    = az storage account show -g $rg -n $st --query id -o tsv
# 두 identity가 만들어졌는지 확인
az identity list -g $rg --query "[].name" -o tsv
```

📋 **예상 출력**

identity 2개 생성에 **20초**, Storage 생성에 **27초**가 걸렸습니다.

```text
id-byoaks-<suffix>-hosting
id-byoaks-<suffix>-workload
```

🟢 **실행**

Storage 속성을 확인합니다.

```powershell
# Storage 설정을 JSON으로 받아 BYO AKS와 관련된 필드만 출력
$s = az storage account show -g $rg -n $st -o json | ConvertFrom-Json
[pscustomobject]@{
  Kind          = $s.kind
  Sku           = $s.sku.name
  MinTls        = $s.minimumTlsVersion
  SharedKey     = $s.allowSharedKeyAccess
  BlobPublic    = $s.allowBlobPublicAccess
  PublicNetwork = $s.publicNetworkAccess
} | Format-List
```

📋 **예상 출력**

```text
Kind          : StorageV2
Sku           : Standard_ZRS
MinTls        : TLS1_2
SharedKey     : False
BlobPublic    : False
PublicNetwork : Disabled
```

⚠️ **주의**

명령에 지정하지 않았는데도 **`PublicNetwork`가 `Disabled`**입니다. 검증 구독에 할당된 관리 그룹 정책 `StorageAccount_PublicNetwork_Modify`(Modify 효과)가 Storage 공용 네트워크 접근을 강제로 껐기 때문이며, `azd provision`으로 만들었을 때도 같았습니다. 이 상태로 두면 클러스터에서 Blob 호출이 HTTP 403으로 막혀 세션 스냅샷이 동작하지 않습니다. 그래서 아래에서 Blob private endpoint를 함께 만듭니다.

#### Blob private endpoint 만들기

👁️ **설명**

AKS가 만든 VNet(`MC_*` 리소스 그룹)의 `aks-subnet`에 Blob private endpoint를 만들고, `privatelink.blob.core.windows.net` 사설 DNS 영역을 VNet에 연결합니다. 클러스터는 사설 IP로 Blob에 접근하고, 공용 접근은 그대로 `Disabled`이므로 조직 정책과도 충돌하지 않습니다. BYO AKS의 공동 운영 모델에서 VNet, DNS, private endpoint는 고객 책임입니다.

🟢 **실행**

```powershell
# AKS 노드 리소스 그룹(MC_*)을 찾아 그 안의 AKS VNet ID 조회
$mc     = az aks show -g $rg -n $aks --query nodeResourceGroup -o tsv
$vnetId = az network vnet list -g $mc --query [0].id -o tsv
# Blob용 사설 DNS 영역 생성 후 AKS VNet에 연결(-e false: 자동 등록 끔)
az network private-dns zone create -g $rg -n privatelink.blob.core.windows.net -o none
az network private-dns link vnet create -g $rg -z privatelink.blob.core.windows.net -n link-aks-vnet -v $vnetId -e false -o none
# aks-subnet에 Storage의 blob 하위 리소스를 가리키는 private endpoint 생성
az network private-endpoint create -g $rg -n "pe-$st-blob" -l $loc `
  --subnet "$vnetId/subnets/aks-subnet" --private-connection-resource-id $stId --group-id blob --connection-name pec-blob -o none
# DNS zone group으로 private endpoint의 사설 IP A 레코드를 DNS 영역에 자동 등록
az network private-endpoint dns-zone-group create -g $rg --endpoint-name "pe-$st-blob" -n default `
  --private-dns-zone privatelink.blob.core.windows.net --zone-name blob -o none
```

🟢 **실행**

클러스터 안에서 Blob 엔드포인트가 사설 IP로 해석되는지 확인합니다.

```powershell
# system 풀(nodepool1)에 일회용 Pod를 띄워 Blob 호스트의 DNS 해석 결과와 HTTP 응답 코드 확인
# --rm으로 실행이 끝나면 Pod는 자동 삭제
kubectl run netcheck --rm -i --restart=Never --image=mcr.microsoft.com/azurelinux/base/core:3.0 `
  --overrides='{"spec":{"nodeSelector":{"kubernetes.azure.com/agentpool":"nodepool1"}}}' --command -- `
  sh -c "getent hosts $st.blob.core.windows.net; curl -s -o /dev/null -w 'HTTP %{http_code}\n' 'https://$st.blob.core.windows.net/?comp=list'"
```

📋 **예상 출력**

2026-12-05 검증 때 같은 명령으로 확인한 결과입니다. private endpoint 생성에 약 3분이 걸렸습니다.

```text
10.224.0.6      stbyoaks<suffix>.privatelink.blob.core.windows.net stbyoaks<suffix>.blob.core.windows.net
HTTP 409
```

- `privatelink` 이름의 사설 IP(`10.224.x.x`)로 해석되면 정상입니다. private endpoint가 없을 때는 공용 IP로 해석되고 `HTTP 403`(네트워크 차단)이 반환되었습니다.
- `HTTP 409`는 인증 없이 호출해서 나온 응답으로, 네트워크로는 Blob에 도달했다는 뜻입니다.

⚠️ **주의**

- `PublicNetwork`가 `Enabled`인 구독이라도 private endpoint를 만들어 두면 같은 경로로 동작합니다.
- private endpoint는 시간당 요금이 붙습니다. private endpoint, 네트워크 인터페이스, 사설 DNS 영역은 `$rg`에 있어 리소스 그룹을 지울 때 함께 삭제됩니다.
- private endpoint가 없으면 `foundry-controller` 로그에 `InitializeSnapshotStorage Outcome=Degraded`가 5분마다 반복되고, 자동 일시 중지가 건너뛰어집니다.

### 3) identity 역할 할당

👁️ **설명**

연결 구조 그림의 역할 4개를 할당합니다. hosting identity는 클러스터를 읽고 확장을 설치하며, workload identity에 federated credential을 붙일 수 있어야 합니다. workload identity는 Storage에 세션 상태를 씁니다.

| identity | 역할 | 범위 | 이유 |
| --- | --- | --- | --- |
| hosting | `Reader` | AKS | 클러스터 상태와 OIDC issuer 조회 |
| hosting | `Kubernetes Extension Contributor` | AKS | `Microsoft.Foundry.HostedAgents` 확장 설치·업그레이드 |
| hosting | `Managed Identity Federated Identity Credential Contributor` | workload identity | `foundry-system` ServiceAccount용 federated credential 생성 |
| workload | `Storage Blob Data Contributor` | Storage | 세션 스냅샷 읽기·쓰기 |

🟢 **실행**

```powershell
# 새 identity는 Graph 복제가 늦을 수 있어 principal-type을 지정해 조회를 건너뜀
# hosting identity: AKS 읽기, 확장 설치 권한
az role assignment create --assignee-object-id $hostPid --assignee-principal-type ServicePrincipal `
  --role "Reader" --scope $aksId -o none
az role assignment create --assignee-object-id $hostPid --assignee-principal-type ServicePrincipal `
  --role "Kubernetes Extension Contributor" --scope $aksId -o none
# hosting identity: workload identity에 federated credential을 만들 권한
az role assignment create --assignee-object-id $hostPid --assignee-principal-type ServicePrincipal `
  --role "Managed Identity Federated Identity Credential Contributor" --scope $wlId -o none
# workload identity: 세션 스냅샷 Storage 읽기·쓰기 권한
az role assignment create --assignee-object-id $wlPid --assignee-principal-type ServicePrincipal `
  --role "Storage Blob Data Contributor" --scope $stId -o none
```

🟢 **실행**

identity별로 할당된 역할과 범위를 확인합니다.

```powershell
# 그룹의 managed identity마다 "이름 | 역할 | 범위 끝 이름"으로 출력
foreach ($mi in az identity list -g $rg -o json | ConvertFrom-Json) {
  # --all로 구독 전체에서 이 identity의 역할 할당을 조회
  az role assignment list --assignee $mi.principalId --all -o json | ConvertFrom-Json |
    ForEach-Object { "{0} | {1} | {2}" -f $mi.name, $_.roleDefinitionName, ($_.scope -split '/')[-1] }
}
```

📋 **예상 출력**

역할 4개 할당에 **27초**가 걸렸습니다.

```text
id-byoaks-<suffix>-hosting | Reader | aks-foundry-byoaks-krc
id-byoaks-<suffix>-hosting | Kubernetes Extension Contributor | aks-foundry-byoaks-krc
id-byoaks-<suffix>-hosting | Managed Identity Federated Identity Credential Contributor | id-byoaks-<suffix>-workload
id-byoaks-<suffix>-workload | Storage Blob Data Contributor | stbyoaks<suffix>
```

### 4) Foundry 계정을 AKS에 연결해 생성

👁️ **설명**

이 모듈의 핵심 단계입니다. `az cognitiveservices account create`의 preview 옵션 4개가 계정의 `agentHostingConfigurations`를 채웁니다.

| 옵션 | 값 | 들어가는 속성 |
| --- | --- | --- |
| `--agent-hosting-cluster` | `$aksId` | `clusterResourceId` |
| `--agent-hosting-management-identity` | `$hostId` | `hostingManagementIdentityResourceId` |
| `--agent-hosting-workload-identity` | `$wlId` | `workloadIdentityResourceId` |
| `--agent-hosting-storage` | `$stId` | `storageAccountResourceId` |

Azure CLI는 계정을 만들기 전에 AKS를 사전 검사(kubelet identity, OIDC issuer, Workload Identity, network policy, `KataVmIsolation` sandbox 풀과 레이블, Storage 설정)합니다. 지정한 identity와 Storage는 검증 후 그대로 쓰고, 3)의 역할이 없으면 직접 할당합니다. 계정이 만들어지면 Foundry가 hosting identity로 클러스터에 `Microsoft.Foundry.HostedAgents` 확장을 설치합니다. 그래서 확장 설치가 끝날 때까지 명령이 돌아오지 않습니다.

`--allow-project-management`는 이 계정 아래에 프로젝트를 만들 수 있게 하고, `--custom-domain`은 `https://<account>.services.ai.azure.com` 형식의 엔드포인트를 만듭니다.

🟢 **실행**

```powershell
# AKS를 agent hosting 대상으로 지정해 Foundry 계정 생성(약 8분 30초)
# 사전 검사 → 계정 생성 → 클러스터 확장 설치 순서로 진행되며 완료까지 프롬프트가 돌아오지 않음
az cognitiveservices account create -g $rg -n $acct -l $loc --kind AIServices --sku S0 `
  --custom-domain $acct --allow-project-management --yes `
  --agent-hosting-cluster $aksId `
  --agent-hosting-management-identity $hostId `
  --agent-hosting-workload-identity $wlId `
  --agent-hosting-storage $stId -o none
```

📋 **예상 출력**

2026-12-07 실제 출력입니다. preview 경고만 나오고 **8분 32초** 뒤에 끝났습니다.

```text
WARNING: Argument '--agent-hosting-cluster' is in preview and under development. Reference and support levels: https://aka.ms/CLI_refstatus
WARNING: Argument '--agent-hosting-management-identity' is in preview and under development. Reference and support levels: https://aka.ms/CLI_refstatus
WARNING: Argument '--agent-hosting-workload-identity' is in preview and under development. Reference and support levels: https://aka.ms/CLI_refstatus
WARNING: Argument '--agent-hosting-storage' is in preview and under development. Reference and support levels: https://aka.ms/CLI_refstatus
```

⚠️ **주의**

- `--agent-hosting-*` 옵션은 Azure CLI 2.94.0에서 확인했습니다. `unrecognized arguments`가 나오면 [01장 1)](01-prerequisites.md#1-도구와-확장-업데이트)대로 Azure CLI를 업데이트합니다.
- 다른 창에서 `kubectl get ns -w`를 실행해 두면 명령이 도는 동안 `foundry-system` namespace가 생기는 것을 볼 수 있습니다.

👁️ **설명**

Azure Portal에서도 연결 관계를 확인할 수 있습니다. Foundry 계정의 **Resource visualizer**를 열면 계정이 hosting identity, workload identity, AKS 클러스터, Storage 계정과 연결된 것이 보입니다.

![Azure Portal Resource visualizer. Foundry 계정 cog-byoaks-<suffix>에서 hosting identity, workload identity, AKS 클러스터, Storage 계정으로 화살표가 이어진 화면](images/03-portal-account-visualizer.png)

### 5) 모델 배포와 프로젝트 생성

👁️ **설명**

샘플 에이전트가 호출할 `gpt-oss-120b`를 GlobalStandard 10 capacity로 배포하고, 에이전트를 올릴 프로젝트를 만듭니다. 프로젝트가 만들어지면 Foundry가 클러스터에 그 프로젝트 전용 namespace를 만듭니다.

🟢 **실행**

```powershell
# 샘플 azure.yaml과 같은 모델(OpenAI-OSS gpt-oss-120b v1, GlobalStandard 10) 배포
az cognitiveservices account deployment create -g $rg -n $acct --deployment-name $model `
  --model-format OpenAI-OSS --model-name $model --model-version 1 `
  --sku-name GlobalStandard --sku-capacity 10 -o none
# 시스템 할당 identity를 켠 프로젝트 생성
az cognitiveservices account project create -g $rg -n $acct --project-name $proj -l $loc `
  --assign-identity --display-name $proj --description "$proj Project" -o none
# 04장에서 쓸 프로젝트 엔드포인트 조회
$projEp = "https://$acct.services.ai.azure.com/api/projects/$proj"
az cognitiveservices account project show -g $rg -n $acct --project-name $proj `
  --query "properties.endpoints" -o json
```

📋 **예상 출력**

모델 배포에 **7초**, 프로젝트 생성에 **32초**가 걸렸습니다.

```json
{
  "AI Foundry API": "https://cog-byoaks-<suffix>.services.ai.azure.com/api/projects/byoaks-krc"
}
```

### 6) 연결 결과 확인

👁️ **설명**

계정 쪽(ARM 속성)과 클러스터 쪽(확장, federated credential, Pod)에서 연결이 실제로 이루어졌는지 확인합니다.

🟢 **실행**

먼저 계정의 `agentHostingConfigurations`와 identity를 봅니다.

```powershell
# 계정 정보를 JSON으로 받아 PowerShell 객체로 변환
$a = az cognitiveservices account show -g $rg -n $acct -o json | ConvertFrom-Json
# 계정 identity 종류(시스템 할당 + hosting identity)
$a.identity.type
# AKS·identity·Storage가 연결된 agent hosting 구성
$a.properties.agentHostingConfigurations | ConvertTo-Json
```

📋 **예상 출력**

```text
SystemAssigned, UserAssigned
```

```json
{
  "clusterResourceId": "/subscriptions/<subscription-id>/resourcegroups/rg-foundry-byoaks-krc-<suffix>/providers/Microsoft.ContainerService/managedClusters/aks-foundry-byoaks-krc",
  "hostingManagementIdentityResourceId": "/subscriptions/<subscription-id>/resourcegroups/rg-foundry-byoaks-krc-<suffix>/providers/Microsoft.ManagedIdentity/userAssignedIdentities/id-byoaks-<suffix>-hosting",
  "hostingType": "ManagedCluster",
  "name": "default",
  "storageAccountResourceId": "/subscriptions/<subscription-id>/resourceGroups/rg-foundry-byoaks-krc-<suffix>/providers/Microsoft.Storage/storageAccounts/stbyoaks<suffix>",
  "workloadIdentityResourceId": "/subscriptions/<subscription-id>/resourcegroups/rg-foundry-byoaks-krc-<suffix>/providers/Microsoft.ManagedIdentity/userAssignedIdentities/id-byoaks-<suffix>-workload"
}
```

- `hostingType: ManagedCluster`가 "Foundry 관리형 호스팅이 아니라 내 AKS를 쓴다"는 뜻입니다.
- hosting identity는 계정의 user-assigned identity로도 붙어서 `identity.type`이 `SystemAssigned, UserAssigned`입니다.

🟢 **실행**

클러스터 쪽에서 확장과 federated credential을 확인합니다.

```powershell
# AKS에 설치된 Foundry hosted agents 확장 상태
az k8s-extension list --cluster-type managedClusters -g $rg -c $aks -o table
# 확장 설치 과정에서 workload identity에 생긴 federated credential의 subject
az identity federated-credential list -g $rg --identity-name $wlMi --query "[].subject" -o tsv
```

📋 **예상 출력**

확장 목록은 앞 세 열만 발췌했습니다.

```text
Name                                ExtensionType                   ProvisioningState
----------------------------------  ------------------------------  -------------------
foundry-hosted-agents-9f1bd34967be  Microsoft.Foundry.HostedAgents  Succeeded
system:serviceaccount:foundry-system:foundry-node-agent
system:serviceaccount:foundry-system:foundry-controller
system:serviceaccount:foundry-system:foundry-telemetry-controller
```

- 3)에서 hosting identity에 준 `Kubernetes Extension Contributor`로 확장이, `Federated Identity Credential Contributor`로 federated credential 3개가 만들어졌습니다.
- federated credential은 클러스터 OIDC issuer를 신뢰하므로, `foundry-system`의 세 ServiceAccount가 workload identity 토큰을 받아 Storage에 접근할 수 있습니다.

🟢 **실행**

`foundry-system` 구성 요소와 프로젝트 namespace를 확인합니다.

```powershell
# foundry-system과 프로젝트 namespace가 생겼는지 확인
kubectl get ns
# foundry-system의 Deployment와 DaemonSet이 모두 Ready인지 확인
kubectl get deploy,ds -n foundry-system
# 프로젝트 레이블로 프로젝트 namespace 이름을 찾아 저장(04\~06장에서 사용)
$projNs = kubectl get ns -l foundry.ai/hosted-agent-project=true -o jsonpath='{.items[0].metadata.name}'
kubectl get pods -n $projNs
```

📋 **예상 출력**

```text
NAME                            STATUS   AGE
default                         Active   35m
foundry-byoaks-krc-527cb8e2df   Active   18m
foundry-system                  Active   26m
gatekeeper-system               Active   25m
kube-node-lease                 Active   35m
kube-public                     Active   35m
kube-system                     Active   35m

NAME                                           READY   UP-TO-DATE   AVAILABLE
deployment.apps/foundry-activity-service       1/1     1            1
deployment.apps/foundry-certificate-manager    2/2     2            2
deployment.apps/foundry-controller             2/2     2            2
deployment.apps/foundry-identity-proxy         2/2     2            2
deployment.apps/foundry-router                 3/3     3            3
deployment.apps/foundry-telemetry-controller   2/2     2            2

NAME                                          DESIRED   READY   NODE SELECTOR
daemonset.apps/foundry-egress-proxy           1         1       agents.ai.azure.com/sandbox-node=true,kubernetes.azure.com/kata-vm-isolation=true
daemonset.apps/foundry-node-agent             1         1       agents.ai.azure.com/sandbox-node=true,kubernetes.azure.com/kata-vm-isolation=true
daemonset.apps/foundry-system-log-collector   1         1       agents.ai.azure.com/sandbox-node=true,kubernetes.azure.com/kata-vm-isolation=true
daemonset.apps/foundry-user-telemetry         1         1       agents.ai.azure.com/sandbox-node=true,kubernetes.azure.com/kata-vm-isolation=true

NAME                                                              READY   STATUS    RESTARTS   AGE
foundry-project-2b034aa4eae0651d06303585-6b14d7f51672-64ffkpsfj   1/1     Running   0          15m
```

- `foundry-system`은 4)의 계정 생성 중에, `foundry-byoaks-krc-<id>`는 5)의 프로젝트 생성 직후에 생겼습니다. 이 이름이 `<project-namespace>`(`$projNs`)입니다.
- `foundry-system`에 Deployment 6개와 DaemonSet 4개가 생겼고 모두 Ready입니다. DaemonSet은 `agents.ai.azure.com/sandbox-node=true`와 `kubernetes.azure.com/kata-vm-isolation=true` 레이블이 **모두** 있는 sandbox 노드에만 배치됩니다.
- 프로젝트 namespace에는 프로젝트 텔레메트리 수집기 Pod 1개가 먼저 떠 있습니다. 5) 직후 바로 실행하면 수집기 Pod가 아직 없어 `No resources found in <project-namespace> namespace.`가 나올 수 있습니다(2026-12-08 재검증에서 namespace 생성 38초 시점). 1분쯤 뒤 `kubectl get pods -n $projNs`를 다시 실행하면 보입니다. `agents.ai.azure.com` 그룹의 CRD `sandboxtemplates.agents.ai.azure.com`도 추가됐습니다.

### 7) ACR과 모니터링 준비

👁️ **설명**

04장에서 에이전트 이미지를 빌드해 올릴 ACR과, 에이전트 trace를 받을 App Insights를 만듭니다.

- **ACR**: sandbox Pod는 AKS 노드(kubelet identity)가 이미지를 받아 실행하므로, kubelet identity에 `AcrPull`을 줍니다.
- **App Insights**: Log Analytics 기반으로 만들고, 프로젝트에 `AppInsights` 연결을 추가합니다. 에이전트의 trace와 로그가 이 연결을 통해 App Insights로 전송됩니다(06장에서 egress 결정 기록을 조회할 때도 사용).

🟢 **실행**

```powershell
# 에이전트 이미지 레지스트리(Premium, 관리자 계정 비활성) 생성
az acr create -g $rg -n $acr -l $loc --sku Premium --admin-enabled false -o none
$acrId = az acr show -g $rg -n $acr --query id -o tsv
# AKS 노드가 이미지를 받을 수 있도록 kubelet identity에 AcrPull 할당
$kubeletOid = az aks show -g $rg -n $aks --query identityProfile.kubeletidentity.objectId -o tsv
az role assignment create --assignee-object-id $kubeletOid --assignee-principal-type ServicePrincipal `
  --role "AcrPull" --scope $acrId -o none
```

🟢 **실행**

```powershell
# Log Analytics 작업 영역과 작업 영역 기반 App Insights 생성
az monitor log-analytics workspace create -g $rg -n $law -l $loc --retention-time 30 -o none
$lawId = az monitor log-analytics workspace show -g $rg -n $law --query id -o tsv
az monitor app-insights component create -g $rg --app $appi -l $loc --kind web `
  --application-type web --workspace $lawId -o none
# 프로젝트 연결에 넣을 App Insights 리소스 ID와 연결 문자열 조회
$appiId   = az monitor app-insights component show -g $rg --app $appi --query id -o tsv
$appiConn = az monitor app-insights component show -g $rg --app $appi --query connectionString -o tsv
```

🟢 **실행**

프로젝트에 App Insights 연결을 추가합니다. `az cognitiveservices account project connection create`는 아직 `AppInsights` 범주를 받지 못해서 ARM REST API를 `az rest`로 직접 호출합니다.

```powershell
# 연결 정의(범주 AppInsights, 연결 문자열을 키로 사용)를 임시 파일로 작성
$body = @{ properties = @{
  category      = 'AppInsights'
  authType      = 'ApiKey'
  target        = $appiId
  isSharedToAll = $true
  credentials   = @{ key = $appiConn }
  metadata      = @{ ApiType = 'Azure'; ResourceId = $appiId }
} } | ConvertTo-Json -Depth 5
$tmp = New-TemporaryFile
Set-Content $tmp $body
# 프로젝트 하위 connections 리소스로 PUT
$acctId = az cognitiveservices account show -g $rg -n $acct --query id -o tsv
az rest --method put --url "https://management.azure.com$acctId/projects/$proj/connections/$appi-conn?api-version=2025-06-01" `
  --body "@$tmp" -o none
# 연결 문자열이 들어 있는 임시 파일 삭제
Remove-Item $tmp
# 프로젝트 연결 목록 확인
az cognitiveservices account project connection list -g $rg -n $acct --project-name $proj -o table
```

📋 **예상 출력**

ACR 생성에 **26초**, Log Analytics와 App Insights 생성에 약 **1분**이 걸렸습니다.

```text
Name                           ResourceGroup
-----------------------------  ------------------------------
appi-byoaks-<suffix>-conn      rg-foundry-byoaks-krc-<suffix>
```

⚠️ **주의**

`azd provision`은 ACR을 프로젝트 연결로도 등록하고 프로젝트 identity에도 `AcrPull`을 주지만, 이 수동 절차에서는 kubelet identity의 `AcrPull`만으로 04장의 배포와 호출이 성공했습니다.

👁️ **설명**

Azure Portal의 리소스 그룹 **Overview**에서도 지금까지 만든 리소스를 한눈에 확인할 수 있습니다. 아래 화면은 Blob private endpoint를 만들기 전에 캡처해서 private endpoint, 네트워크 인터페이스, 사설 DNS 영역은 보이지 않습니다.

![Azure Portal 리소스 그룹 rg-foundry-byoaks-krc-<suffix> Overview. AKS, Application Insights, Foundry 계정과 프로젝트, Container registry, Managed Identity 2개, Log Analytics 작업 영역, Storage 계정이 Korea Central에 있는 화면](images/03-portal-resource-group.png)

### 8) 본인에게 Foundry 데이터 평면 역할 부여

👁️ **설명**

04장에서 에이전트 버전을 만들고 호출하는 API는 Foundry **데이터 평면** API입니다. 구독 Owner라도 데이터 평면 역할이 없으면 `403`이 납니다. Foundry 계정 범위로 본인에게 `Foundry User`를 할당합니다.

🟢 **실행**

```powershell
# 로그인한 사용자의 개체 ID와 Foundry 계정 ID 조회
$me     = az ad signed-in-user show --query id -o tsv
$acctId = az cognitiveservices account show -g $rg -n $acct --query id -o tsv
# 에이전트 생성·호출에 필요한 데이터 평면 역할을 계정 범위로 할당
az role assignment create --assignee-object-id $me --assignee-principal-type User `
  --role "Foundry User" --scope $acctId -o none
# 할당된 역할 이름 확인
az role assignment list --assignee $me --scope $acctId --query "[].roleDefinitionName" -o tsv
```

📋 **예상 출력**

```text
Foundry User
```

⚠️ **주의**

Foundry 기본 제공 역할 이름이 바뀌어 예전 이름인 `Azure AI User`로는 할당되지 않습니다. 2026-12-07 기준 이름은 `Foundry User`, `Foundry Project Manager`, `Foundry Owner`, `Foundry Account Owner` 등입니다. 역할이 반영되기까지 1\~2분이 걸릴 수 있습니다.

### 9) 프로젝트 namespace의 NetworkPolicy 확인

👁️ **설명**

02장에서 network policy 엔진을 필수로 요구한 이유를 확인합니다. Foundry는 프로젝트 namespace에 기본 차단(`default-deny`) 정책을 만들고, 허용할 egress만 따로 엽니다.

🟢 **실행**

```powershell
# Foundry가 프로젝트 namespace에 만든 기본 차단·허용 egress 정책 조회
kubectl get networkpolicy -n $projNs
```

📋 **예상 출력**

```text
NAME                                         POD-SELECTOR
foundry-p-e6d62bde853d91e63113-otlp-egress   app.kubernetes.io/component=sandbox,app.kubernetes.io/managed-by=foundry-controller,foundry.ai/telemetry-enabled=true
foundry-project-2b034aa4eae0651d06303585     foundry.ai/project-collector=foundry-project-2b034aa4eae0651d06303585
foundry-sandbox-default-deny                 <none>
foundry-sandbox-egress                       app.kubernetes.io/component=sandbox,app.kubernetes.io/managed-by=foundry-controller
foundry-sandbox-egress-partial               agents.ai.azure.com/traffic-inspection=Partial,app.kubernetes.io/component=sandbox,app.kubernetes.io/managed-by=foundry-controller
```

| NetworkPolicy | 대상 |
| --- | --- |
| `foundry-sandbox-default-deny` | 모든 Pod (기본 차단) |
| `foundry-sandbox-egress` | sandbox Pod의 허용 egress |
| `foundry-sandbox-egress-partial` | `agents.ai.azure.com/traffic-inspection=Partial` sandbox Pod |
| `foundry-project-<id>` | 프로젝트 텔레메트리 수집기 |
| `foundry-p-<id>-otlp-egress` | 텔레메트리가 켜진 sandbox Pod의 OTLP 전송 |

⚠️ **주의**

8)까지 쉬지 않고 진행하면 `foundry-p-<id>-otlp-egress`가 아직 없어 정책이 4개만 보일 수 있습니다. 2026-12-08 재검증에서는 프로젝트 정책(`foundry-project-<id>`)보다 약 30초 늦게 생겼습니다. 잠시 뒤 다시 조회하면 5개가 됩니다.

## 완료 체크포인트

- `az identity list`에 hosting/workload identity 2개가 있고, 3)의 역할 4개가 할당되어 있다.
- 클러스터 안에서 Storage Blob 호스트가 사설 IP로 해석된다(2)의 `netcheck`).
- Foundry 계정의 `agentHostingConfigurations`에 `hostingType: ManagedCluster`와 내 클러스터 ID가 있다.
- `Microsoft.Foundry.HostedAgents` 확장이 `Succeeded`이고, workload identity에 federated credential 3개가 있다.
- `foundry-system`의 Deployment 6개와 DaemonSet 4개가 Ready다.
- 모델 배포 `gpt-oss-120b`와 프로젝트 `byoaks-krc`가 있고, 프로젝트 namespace(`$projNs`)가 생겼다.
- ACR, App Insights 연결이 있고, 본인에게 `Foundry User`가 할당되어 있다.

## 트러블슈팅

| 증상 | 확인 명령 | 조치 |
| --- | --- | --- |
| `--agent-hosting-cluster`가 `unrecognized arguments` | `az version` | Azure CLI를 2.94.0 이상으로 업데이트합니다 |
| `netcheck`가 공용 IP로 해석되고 `HTTP 403` | `az network private-endpoint show -g $rg -n "pe-$st-blob" --query provisioningState` | 사설 DNS 영역의 VNet 링크와 DNS zone group이 만들어졌는지 확인합니다 |
| 4)가 AKS 사전 검사 오류로 멈춘다 | `& "$repo\scripts\Test-AksRequirements.ps1" -ResourceGroup $rg -Name $aks` | 실패한 항목을 02장 기준으로 고친 뒤 다시 실행합니다 |
| 역할 할당이 `AuthorizationFailed`로 실패한다 | `az role assignment list --assignee <내 UPN> --include-inherited -o table` | Owner 또는 User Access Administrator가 필요합니다. 권한이 없으면 관리자에게 2), 3)을 요청하고 4)에서 그 리소스 ID를 지정합니다 |
| 4)가 끝났는데 `foundry-system`이 없다 | `az k8s-extension list --cluster-type managedClusters -g $rg -c $aks -o table` | 확장이 `Creating`이면 기다리고, `Failed`면 3)의 hosting identity 역할을 확인합니다 |
| 7)의 연결 생성이 `400`으로 실패한다 | `$appiConn` 값 | 연결 문자열이 비어 있지 않은지, `api-version=2025-06-01`인지 확인합니다 |
| 04장 API 호출이 `403` | `az role assignment list --assignee $me --scope $acctId -o table` | 8)의 `Foundry User` 할당을 확인하고 1\~2분 뒤 다시 시도합니다 |

이전 모듈: [02. AKS 프로비저닝](./02-provision-aks.md) · 다음 모듈: [04. 에이전트 배포와 호출](./04-deploy-invoke-agent.md)
