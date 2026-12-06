# 03. Foundry 프로비저닝 — `azd provision`으로 AKS 연결하기

> 02에서 만든 AKS를 Foundry 계정의 **agent hosting 대상**으로 지정해 Foundry 계정, 프로젝트, 모델 배포와 지원 리소스를 Korea Central에 만들고, Foundry 확장이 클러스터에 무엇을 설치했는지 확인합니다. 이 모듈의 `azd provision`이 성공하면 Korea Central에서 BYO AKS를 쓸 수 있다는 것이 확인됩니다.
>
> 공식 문서: [Quickstart: Deploy a hosted agent to AKS](https://learn.microsoft.com/en-us/azure/foundry/agents/quickstarts/quickstart-hosted-agent-own-aks), [Hosted agent on your own AKS cluster (preview)](https://learn.microsoft.com/en-us/azure/foundry/agents/concepts/hosted-agent-own-aks)


## 목표

이 모듈을 완료하면 다음을 할 수 있습니다.

- 샘플 `azure.yaml`의 `agentHosting.clusterResourceId`가 BYO AKS를 선언하는 방식을 설명할 수 있습니다.
- `azd` 환경을 만들고 preview flag를 켠 뒤 `azd provision`으로 Foundry 리소스를 만들 수 있습니다.
- Foundry 계정의 `agentHostingConfigurations`, 두 managed identity와 역할, Storage 계정 속성을 확인할 수 있습니다.
- 클러스터에 설치된 `Microsoft.Foundry.HostedAgents` 확장과 `foundry-system` 구성 요소, 프로젝트 namespace의 NetworkPolicy를 확인할 수 있습니다.

## 예상 소요 시간

20분 (`azd provision` 약 10분 포함)

## 시작 전 상태

- [02. AKS 프로비저닝](02-provision-aks.md)의 완료 체크포인트를 모두 통과했다.
- `$repo`가 저장소 루트를 가리키고, `$env:KUBECONFIG`가 `$repo\.azure\kubeconfig`다.
- 이 셸에서 아직 `azd env new`를 실행하지 않았다.


## 태그 범례

| 태그 | 의미 |
|------|------|
| 🟢 **실행** | 직접 입력하거나 수행하는 단계 |
| 👁️ **설명** | 왜 이 단계를 하는지 이해하기 위한 읽기 전용 안내 |
| 📋 **예상 출력** | 2026-12-05 검증 때 실제로 나온 출력(가림 처리)이며, 결과를 비교하는 기준 |
| ⚠️ **주의** | 비용, 순서, 권한, 해석 제한 안내 |


## 진행 순서

1. 샘플이 BYO AKS를 지정하는 방법을 확인합니다.
2. `azd` 환경을 만듭니다.
3. preview flag를 켜고 `azd provision`을 실행합니다.
4. 생성된 리소스와 agent hosting 구성을 확인합니다.
5. identity, 역할, Storage 속성을 확인합니다.
6. 클러스터 쪽 변화를 확인합니다.

## 0. 새 셸에서 상태 복구 (선택)

<details>
<summary>새 PowerShell 창에서 다시 시작할 때 실행할 명령 보기</summary>

👁️ **설명**

같은 창을 계속 쓰면 건너뜁니다. 새 창에서는 `$repo`, kubeconfig 경로, preview flag가 사라집니다. 2)를 이미 마쳤다면 `azd env select`로 환경도 다시 고릅니다.

🟢 **실행**

```powershell
# 저장소 루트로 이동하고 경로를 $repo에 저장
Set-Location <이 저장소를 클론한 경로>
$repo = (Get-Location).Path
# kubectl이 02에서 받은 kubeconfig 파일을 쓰도록 지정
$env:KUBECONFIG = "$repo\.azure\kubeconfig"
# BYO AKS는 azd alpha 기능이라 이 셸에서 preview flag를 다시 켬
$env:AZD_ALPHA_ENABLE_AGENTS_BYO_AKS = 'true'
# 샘플 폴더로 이동해 기존 azd 환경 목록을 확인
Set-Location "$repo\work\sample"
azd env list
# 클러스터 접속과 노드 Ready 상태를 확인
kubectl get nodes
```

📋 **예상 출력**

- `azd env list`에 `byoaks-krc`가 있으면 `azd env select byoaks-krc`를 실행합니다. 없으면 2)부터 진행합니다.
- `kubectl get nodes`가 노드 2대를 `Ready`로 보여 줍니다.

</details>

### 1) 샘플이 BYO AKS를 지정하는 방법

👁️ **설명**

샘플 `azure.yaml`의 `ai-project` 서비스에 `agentHosting.clusterResourceId`가 있습니다. 이 값이 "Foundry가 관리하는 호스팅 대신 내 AKS를 쓰겠다"는 선언입니다. 모델은 `gpt-oss-120b` GlobalStandard 10 capacity로 배포됩니다.

🟢 **실행**

```powershell
# 샘플 azure.yaml에서 agentHosting.clusterResourceId 선언을 확인
Get-Content "$repo\work\sample\azure.yaml"
```

📋 **예상 출력**

핵심 부분(발췌):

```yaml
services:
  ai-project:
    host: azure.ai.project
    agentHosting:
      clusterResourceId: ${AKS_RESOURCE_ID}
    deployments:
      - name: gpt-oss-120b
        model: { format: OpenAI-OSS, name: gpt-oss-120b, version: '1' }
        sku: { name: GlobalStandard, capacity: 10 }
infra:
  provider: microsoft.foundry
```

### 2) azd 환경 구성

👁️ **설명**

`azd` 환경 `byoaks-krc`를 만들고, `azure.yaml`의 `${AKS_RESOURCE_ID}`에 들어갈 값과 리소스 그룹, 리전을 넣습니다.

| 변수 | 값 | 설명 |
| --- | --- | --- |
| `AKS_RESOURCE_ID` | `/subscriptions/<subscription-id>/resourcegroups/rg-foundry-byoaks-krc/providers/Microsoft.ContainerService/managedClusters/aks-foundry-byoaks-krc` | `azure.yaml`의 `${AKS_RESOURCE_ID}`로 들어갑니다. |
| `AZURE_RESOURCE_GROUP` | `rg-foundry-byoaks-krc` | Foundry 리소스도 AKS와 같은 그룹에 만들어 정리를 쉽게 합니다. |
| `AZURE_LOCATION` | `koreacentral` | Foundry와 AKS는 같은 리전·같은 구독이어야 합니다. |

🟢 **실행**

```powershell
# azure.yaml이 있는 샘플 폴더에서 azd 명령을 실행
Set-Location "$repo\work\sample"
# 현재 구독 ID와 02에서 만든 AKS 리소스 ID를 변수에 저장
$sub   = az account show --query id -o tsv
$aksId = az aks show -g rg-foundry-byoaks-krc -n aks-foundry-byoaks-krc --query id -o tsv

# 구독과 리전을 지정해 azd 환경 byoaks-krc를 대화형 입력 없이 생성
azd env new byoaks-krc --subscription $sub --location koreacentral --no-prompt
# azure.yaml의 ${AKS_RESOURCE_ID}와 배포 대상 그룹·구독·리전을 환경에 저장
azd env set AKS_RESOURCE_ID       $aksId
azd env set AZURE_RESOURCE_GROUP  rg-foundry-byoaks-krc
azd env set AZURE_SUBSCRIPTION_ID $sub
azd env set AZURE_LOCATION        koreacentral
# AKS 리소스 ID가 제대로 저장됐는지 확인
azd env get-value AKS_RESOURCE_ID
```

📋 **예상 출력**

- 마지막 줄에 `.../managedClusters/aks-foundry-byoaks-krc`로 끝나는 리소스 ID가 나옵니다.

⚠️ **주의**

Owner 권한이 있으면 hosting identity, workload identity, Storage 계정은 `azd provision`이 자동으로 만듭니다. 권한이 없다면 관리자가 미리 만들고 `HOSTING_IDENTITY_RESOURCE_ID`, `WORKLOAD_IDENTITY_RESOURCE_ID`, `STORAGE_ACCOUNT_RESOURCE_ID`를 설정해야 합니다(샘플 README 참고).

### 3) Preview flag와 `azd provision`

👁️ **설명**

BYO AKS는 azd에서 alpha 기능이라, `azd provision`을 실행하는 **같은 셸**에 환경 변수를 켜야 합니다. `azd`는 먼저 AKS, 노드 풀, 네트워크, 권한을 검사(preflight)하고, 통과하면 ARM 배포를 시작합니다.

🟢 **실행**

```powershell
# BYO AKS alpha 기능을 켬. azd provision과 같은 셸이어야 적용됨
$env:AZD_ALPHA_ENABLE_AGENTS_BYO_AKS = "true"
# AKS preflight 검사 후 Foundry 계정·프로젝트·모델·지원 리소스를 배포
azd provision --no-prompt
```

📋 **예상 출력**

2026-12-05 실제 출력(가림 처리):

```text
Provisioning Azure resources (azd provision)
Subscription: <subscription-name> (<subscription-id>)
Location: Korea Central

Preparing Foundry provisioning template...
Checking AKS and supporting resources: reading subscription tenants...
Checking AKS and supporting resources: reading AKS...
Checking AKS and supporting resources: reading node pools...
Checking AKS and supporting resources: checking AKS agent pool and network...
Checking AKS and supporting resources: validating AKS hosting configuration...
Checking required permissions...
Resolving deployment identity and role bindings...
Resolving Foundry monitoring target
Starting ARM deployment "azd-foundry-byoaks-krc-0a7c1206"...
Foundry deployment in progress
Foundry deployment complete

SUCCESS: Your application was provisioned in Azure in 9 minutes 40 seconds.
```

**Korea Central에서 BYO AKS 프로비저닝이 성공했습니다(9분 40초).** 별도의 preview 등록 없이 진행했습니다.

🟢 **실행**

ARM 배포 기록으로 `azd`가 내부적으로 어떤 순서로 작업했는지 봅니다.

```powershell
# 리소스 그룹의 ARM 배포 기록과 각 배포의 성공 여부를 표로 조회
az deployment group list -g rg-foundry-byoaks-krc -o table
```

📋 **예상 출력**

```text
Policy-Get-aks-foundry-byoaks-krc        Succeeded
Policy-Update-aks-foundry-byoaks-krc     Succeeded
foundry-resources                        Succeeded
byo-cluster-<...>                        Succeeded   (2건)
byo-federation-access                    Succeeded
byo-storage-access                       Succeeded
byo-prerequisites                        Succeeded
```

⚠️ **주의**

`Policy-*` 배포는 이 구독에 적용된 Azure Policy가 AKS에 Azure Policy 애드온(Gatekeeper)을 붙이면서 생긴 것으로, BYO AKS와 직접 관련은 없습니다. 클러스터에 `gatekeeper-system` namespace가 생긴 것도 같은 이유입니다. 구독에 따라 보이지 않을 수 있습니다.

### 4) 생성된 리소스와 agent hosting 구성

👁️ **설명**

리소스 그룹에 무엇이 생겼는지, Foundry 계정이 어떤 클러스터·identity·Storage와 연결되었는지 확인합니다. 리소스 이름의 접미사(`sif6d27f3zpag` 등)는 환경마다 다릅니다.

🟢 **실행**

```powershell
# azd provision이 리소스 그룹에 만든 리소스 전체를 표로 조회
az resource list -g rg-foundry-byoaks-krc -o table
```

📋 **예상 출력**

검증 때 나온 목록을 역할별로 정리한 표입니다.

| 이름 | 종류 | 역할 |
| --- | --- | --- |
| `aks-foundry-byoaks-krc` | AKS | 02에서 만든 클러스터 |
| `aks-cog-sif6d27f3zpag` | Foundry 계정 (`Microsoft.CognitiveServices/accounts`) | agent hosting 구성이 들어가는 계정 |
| `aks-cog-sif6d27f3zpag/byoaks-krc` | Foundry 프로젝트 | 에이전트가 배포되는 프로젝트 |
| `cog-sif6d27f3zpag-hosting-mi` | User-assigned managed identity | Foundry가 AKS에 확장을 설치·관리할 때 쓰는 hosting identity |
| `cog-sif6d27f3zpag-workload-mi` | User-assigned managed identity | 클러스터 안 Foundry 구성 요소가 Workload Identity로 쓰는 identity |
| `stsif6d27f3zpag` | Storage 계정 | 세션 상태 스냅샷 저장소(고객 소유) |
| `crsif6d27f3zpag` | Container Registry | 에이전트 이미지(원격 빌드) |
| `appi-wccq2a3fwbnts`, `log-wccq2a3fwbnts` | App Insights, Log Analytics | 에이전트 트레이스·로그 |

모든 리소스가 `koreacentral`에 만들어졌습니다. 모델 배포도 `Succeeded`입니다.

```text
gpt-oss-120b model=gpt-oss-120b v1 sku=GlobalStandard cap=10 state=Succeeded
```

🟢 **실행**

`<foundry-account>`는 위 목록의 Foundry 계정 이름(예: `aks-cog-sif6d27f3zpag`)으로 바꿉니다.

```powershell
# Foundry 계정에 연결된 클러스터·identity·Storage 구성만 골라 조회
az cognitiveservices account show -g rg-foundry-byoaks-krc -n <foundry-account> --query properties.agentHostingConfigurations
```

📋 **예상 출력**

```json
[
  {
    "name": "default",
    "hostingType": "ManagedCluster",
    "clusterResourceId": "/subscriptions/<subscription-id>/resourcegroups/rg-foundry-byoaks-krc/providers/Microsoft.ContainerService/managedClusters/aks-foundry-byoaks-krc",
    "hostingManagementIdentityResourceId": ".../userAssignedIdentities/cog-sif6d27f3zpag-hosting-mi",
    "workloadIdentityResourceId": ".../userAssignedIdentities/cog-sif6d27f3zpag-workload-mi",
    "storageAccountResourceId": ".../storageAccounts/stsif6d27f3zpag"
  }
]
```

Foundry 계정의 `agentHostingConfigurations`에 클러스터, 두 identity, Storage 계정이 연결되어 있습니다. 포털의 Foundry 리소스 Agent hosting 화면에서도 같은 정보를 볼 수 있습니다.

### 5) identity, 역할, Storage 속성

👁️ **설명**

`azd`가 만든 두 identity가 어떤 권한을 받았는지, 세션 스냅샷이 저장될 Storage가 어떤 설정인지 확인합니다. hosting identity는 클러스터에 확장을 설치하고 workload identity에 federated credential을 붙이는 권한만 갖고, 클러스터 안 구성 요소는 workload identity로 Storage에 세션 상태를 저장하는 구조입니다.

🟢 **실행**

`<storage-account>`는 4)의 Storage 계정 이름으로 바꿉니다.

```powershell
# 그룹의 managed identity마다 할당된 역할을 "이름 | 역할 | 범위 끝 이름"으로 출력
foreach ($mi in az identity list -g rg-foundry-byoaks-krc -o json | ConvertFrom-Json) {
  # --all로 구독 전체에서 이 identity의 역할 할당을 조회
  az role assignment list --assignee $mi.principalId --all -o json | ConvertFrom-Json |
    ForEach-Object { "{0} | {1} | {2}" -f $mi.name, $_.roleDefinitionName, ($_.scope -split '/')[-1] }
}
# 이름이 -workload-mi로 끝나는 workload identity 이름을 변수에 저장
$wmi = (az identity list -g rg-foundry-byoaks-krc -o json | ConvertFrom-Json | Where-Object name -like '*-workload-mi').name
# workload identity의 federated credential이 신뢰하는 ServiceAccount(subject) 목록 조회
az identity federated-credential list -g rg-foundry-byoaks-krc --identity-name $wmi --query "[].subject" -o tsv
# 세션 스냅샷용 Storage의 종류·SKU·공유 키·공개 접근·공용 네트워크 설정 조회
az storage account show -g rg-foundry-byoaks-krc -n <storage-account> `
  --query "{kind:kind,sku:sku.name,sharedKey:allowSharedKeyAccess,blobPublic:allowBlobPublicAccess,publicNetwork:publicNetworkAccess}"
```

📋 **예상 출력**

검증 때 확인한 결과를 정리했습니다. 명령의 실제 출력 형식(목록, JSON)과는 다릅니다.

| identity | 역할 | 범위 |
| --- | --- | --- |
| hosting identity | `Kubernetes Extension Contributor` | AKS 클러스터 |
| hosting identity | `Reader` | AKS 클러스터 |
| hosting identity | `Managed Identity Federated Identity Credential Contributor` | workload identity |
| workload identity | `Storage Blob Data Contributor` | Storage 계정 |

workload identity에는 federated credential 3개가 생겼습니다. 모두 클러스터 OIDC issuer(`https://koreacentral.oic.prod-aks.azure.com/<tenant-id>/<guid>/`)를 신뢰합니다.

```text
system:serviceaccount:foundry-system:foundry-controller
system:serviceaccount:foundry-system:foundry-node-agent
system:serviceaccount:foundry-system:foundry-telemetry-controller
```

Storage 계정 속성:

```text
kind=StorageV2 sku=Standard_ZRS accessTier=Hot minTls=TLS1_2 allowSharedKeyAccess=False
allowBlobPublicAccess=False isHnsEnabled=False publicNetworkAccess=Disabled
```

⚠️ **주의**

공유 키와 공개 blob 접근은 꺼져 있고, **공용 네트워크 접근도 `Disabled`**로 만들어졌습니다. 이 검증 구독에서는 조직 정책이 공용 접근을 강제로 껐기 때문입니다. 이 상태로는 클러스터가 Storage에 닿지 못해 세션 스냅샷이 동작하지 않습니다. 해결 방법은 [05장 V2](05-verify-byo-aks.md#2-v2-세션-스냅샷과-복원)에서 다룹니다.

### 6) 클러스터 쪽 변화

👁️ **설명**

`azd provision`이 끝나면 클러스터에 Foundry hosted agents 확장이 설치되고, `foundry-system` namespace와 프로젝트 namespace가 생깁니다.

🟢 **실행**

```powershell
# AKS에 설치된 클러스터 확장(Microsoft.Foundry.HostedAgents) 상태를 조회
az k8s-extension list --cluster-type managedClusters -g rg-foundry-byoaks-krc -c aks-foundry-byoaks-krc -o table
# foundry-system과 프로젝트 namespace가 생겼는지 확인
kubectl get ns
# foundry-system의 Deployment와 DaemonSet이 모두 Ready인지 확인
kubectl get deploy,ds -n foundry-system
```

📋 **예상 출력**

```text
foundry-hosted-agents-6da51c47ee66 type=Microsoft.Foundry.HostedAgents state=Succeeded autoUpgrade=True releaseTrain=preview

NAME                            STATUS   AGE
foundry-byoaks-krc-aea73f64d3   Active   3m27s
foundry-system                  Active   8m17s
gatekeeper-system               Active   12m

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
```

- `foundry-system` namespace에 Deployment 6개와 DaemonSet 4개가 생겼고 모두 Ready입니다.
- DaemonSet은 `agents.ai.azure.com/sandbox-node=true`와 `kubernetes.azure.com/kata-vm-isolation=true` 레이블이 **모두** 있는 노드에만 배치됩니다. sandbox 풀을 늘리면 새 노드에도 자동으로 배치되는지는 05장 V4에서 확인합니다.
- 프로젝트용 namespace `foundry-byoaks-krc-<id>`가 생겼습니다(레이블 `foundry.ai/hosted-agent-project=true`). 이 안에 프로젝트 텔레메트리 수집기 Pod 1개가 먼저 떠 있습니다.
- `agents.ai.azure.com` 그룹의 CRD `sandboxtemplates.agents.ai.azure.com`이 추가됐습니다.

🟢 **실행**

프로젝트 namespace의 NetworkPolicy를 확인합니다. `<project-namespace>`는 위 `kubectl get ns`의 `foundry-byoaks-krc-<id>`입니다.

```powershell
# Foundry가 프로젝트 namespace에 만든 기본 차단·허용 egress 정책을 조회
kubectl get networkpolicy -n <project-namespace>
```

📋 **예상 출력**

검증 때 나온 NetworkPolicy를 대상별로 정리한 표입니다.

| NetworkPolicy (프로젝트 namespace) | 대상 |
| --- | --- |
| `foundry-sandbox-default-deny` | 모든 Pod (기본 차단) |
| `foundry-sandbox-egress` | sandbox Pod의 허용 egress |
| `foundry-sandbox-egress-partial` | `agents.ai.azure.com/traffic-inspection=Partial` sandbox Pod |
| `foundry-project-<id>` | 프로젝트 텔레메트리 수집기 |
| `foundry-p-<id>-otlp-egress` | 텔레메트리가 켜진 sandbox Pod의 OTLP 전송 |

⚠️ **주의**

02에서 network policy를 필수로 요구한 이유가 여기에 있습니다. Foundry가 프로젝트 namespace에 기본 차단(`default-deny`) 정책을 만들고, 허용할 egress만 따로 엽니다. 포털 화면 캡처는 이번 검증에서 생략하고 CLI 출력으로 대신했습니다.

## 완료 체크포인트

- `azd provision`이 `SUCCESS: Your application was provisioned in Azure ...`로 끝났다.
- Foundry 계정의 `agentHostingConfigurations`에 `hostingType: ManagedCluster`와 내 클러스터 ID가 있다.
- hosting identity에 `Kubernetes Extension Contributor`, workload identity에 `Storage Blob Data Contributor`가 할당되어 있다.
- `Microsoft.Foundry.HostedAgents` 확장이 `Succeeded`이고, `foundry-system`의 Deployment 6개와 DaemonSet 4개가 Ready다.
- 프로젝트 namespace 이름(`<project-namespace>`)을 적어 두었다. 04, 05장에서 씁니다.

## 트러블슈팅

| 증상 | 확인 명령 | 조치 |
| --- | --- | --- |
| `azd provision`이 `agentHosting`을 무시하고 관리형 호스팅으로 진행하거나 매개변수 오류가 난다 | `azd extension list`, `$env:AZD_ALPHA_ENABLE_AGENTS_BYO_AKS` | `azure.ai.projects` 1.1.2 이상인지, 같은 셸에 preview flag가 `true`인지 확인합니다 |
| preflight가 AKS 요구사항 오류로 멈춘다 | `& "$repo\scripts\Test-AksRequirements.ps1" -ResourceGroup rg-foundry-byoaks-krc -Name aks-foundry-byoaks-krc` | 실패한 항목을 02장 4) 기준으로 고친 뒤 다시 실행합니다 |
| 권한 오류(역할 할당 실패)로 배포가 멈춘다 | `az role assignment list --include-inherited ...` | Owner 또는 User Access Administrator가 필요합니다. 권한이 없으면 2)의 주의대로 identity와 Storage를 미리 만들어 지정합니다 |
| `foundry-system` DaemonSet의 DESIRED가 0이다 | `kubectl get nodes -L agents.ai.azure.com/sandbox-node,kubernetes.azure.com/kata-vm-isolation` | sandbox 노드에 두 레이블이 모두 있는지 확인합니다 |
| `foundry-controller` 로그에 `InitializeSnapshotStorage Outcome=Degraded`가 반복된다 | `kubectl logs -n foundry-system deploy/foundry-controller --since=10m` | Storage 공용 접근이 막혀 있습니다. 05장 V2의 Blob private endpoint를 추가합니다 |

이전 모듈: [02. AKS 프로비저닝](./02-provision-aks.md) · 다음 모듈: [04. 에이전트 배포와 호출](./04-deploy-invoke-agent.md)
