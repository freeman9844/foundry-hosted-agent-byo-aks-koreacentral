# 03. Foundry 프로비저닝 — `azd provision`으로 AKS 연결하기

이제 02 단계에서 만든 AKS를 Foundry 계정의 **agent hosting 대상**으로 지정해 Foundry 계정, 프로젝트, 모델 배포와 지원 리소스를 만듭니다. 이 단계가 이번 검증의 **두 번째 게이트**입니다. 공개된 preview 지원 리전 목록이 없어서, Korea Central과 이 구독이 허용되는지는 `azd provision`을 실행해야 알 수 있습니다.

> 공식 문서: [Quickstart: Deploy a hosted agent to AKS](https://learn.microsoft.com/en-us/azure/foundry/agents/quickstarts/quickstart-hosted-agent-own-aks), [Hosted agent on your own AKS cluster (preview)](https://learn.microsoft.com/en-us/azure/foundry/agents/concepts/hosted-agent-own-aks)

## 1. 샘플이 BYO AKS를 지정하는 방법

샘플 `azure.yaml`의 `ai-project` 서비스에 `agentHosting.clusterResourceId`가 있습니다. 이 값이 BYO AKS를 쓰겠다는 선언입니다.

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

## 2. azd 환경 구성

```powershell
Set-Location "$repo\work\sample"
$sub   = az account show --query id -o tsv
$aksId = az aks show -g rg-foundry-byoaks-krc -n aks-foundry-byoaks-krc --query id -o tsv

azd env new byoaks-krc --subscription $sub --location koreacentral --no-prompt
azd env set AKS_RESOURCE_ID       $aksId
azd env set AZURE_RESOURCE_GROUP  rg-foundry-byoaks-krc
azd env set AZURE_SUBSCRIPTION_ID $sub
azd env set AZURE_LOCATION        koreacentral
```

| 변수 | 값 | 설명 |
| --- | --- | --- |
| `AKS_RESOURCE_ID` | `/subscriptions/<subscription-id>/resourcegroups/rg-foundry-byoaks-krc/providers/Microsoft.ContainerService/managedClusters/aks-foundry-byoaks-krc` | `azure.yaml`의 `${AKS_RESOURCE_ID}`로 들어갑니다. |
| `AZURE_RESOURCE_GROUP` | `rg-foundry-byoaks-krc` | Foundry 리소스도 AKS와 같은 그룹에 만들어 정리를 쉽게 합니다. |
| `AZURE_LOCATION` | `koreacentral` | Foundry와 AKS는 같은 리전·같은 구독이어야 합니다. |

Owner 권한이 있으면 hosting identity, workload identity, Storage 계정은 `azd provision`이 자동으로 만듭니다. 권한이 없다면 관리자가 미리 만들고 `HOSTING_IDENTITY_RESOURCE_ID`, `WORKLOAD_IDENTITY_RESOURCE_ID`, `STORAGE_ACCOUNT_RESOURCE_ID`를 설정해야 합니다(샘플 README 참고).

## 3. Preview flag와 `azd provision`

BYO AKS는 azd에서 alpha 기능이라, `azd provision`을 실행하는 **같은 셸**에 환경 변수를 켜야 합니다.

```powershell
$env:AZD_ALPHA_ENABLE_AGENTS_BYO_AKS = "true"
azd provision --no-prompt
```

실제 출력(가림 처리):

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

확인한 내용: `azd`가 먼저 AKS와 노드 풀, 네트워크, 권한을 검사(preflight)하고, 통과한 뒤 ARM 배포를 시작했습니다. **Korea Central에서 BYO AKS 프로비저닝이 성공했습니다(9분 40초).** 리전이나 구독이 preview 대상이 아니었다면 이 preflight나 ARM 배포 단계에서 오류가 났을 것입니다.

ARM 배포 기록을 보면 `azd`가 내부적으로 어떤 순서로 작업했는지 알 수 있습니다.

```powershell
az deployment group list -g rg-foundry-byoaks-krc -o table
```

```text
Policy-Get-aks-foundry-byoaks-krc        Succeeded
Policy-Update-aks-foundry-byoaks-krc     Succeeded
foundry-resources                        Succeeded
byo-cluster-<...>                        Succeeded   (2건)
byo-federation-access                    Succeeded
byo-storage-access                       Succeeded
byo-prerequisites                        Succeeded
```

`Policy-*` 배포는 이 구독에 적용된 Azure Policy가 AKS에 Azure Policy 애드온(Gatekeeper)을 붙이면서 생긴 것으로, BYO AKS와 직접 관련은 없습니다. 클러스터에 `gatekeeper-system` namespace가 생긴 것도 같은 이유입니다.

## 4. 생성된 리소스

```powershell
az resource list -g rg-foundry-byoaks-krc -o table
```

| 이름 | 종류 | 역할 |
| --- | --- | --- |
| `aks-foundry-byoaks-krc` | AKS | 02 단계에서 만든 클러스터 |
| `aks-cog-sif6d27f3zpag` | Foundry 계정 (`Microsoft.CognitiveServices/accounts`) | agent hosting 구성이 들어가는 계정 |
| `aks-cog-sif6d27f3zpag/byoaks-krc` | Foundry 프로젝트 | 에이전트가 배포되는 프로젝트 |
| `cog-sif6d27f3zpag-hosting-mi` | User-assigned managed identity | Foundry가 AKS에 확장을 설치·관리할 때 쓰는 hosting identity |
| `cog-sif6d27f3zpag-workload-mi` | User-assigned managed identity | 클러스터 안 Foundry 구성 요소가 Workload Identity로 쓰는 identity |
| `stsif6d27f3zpag` | Storage 계정 | 세션 상태 스냅샷 저장소(고객 소유) |
| `crsif6d27f3zpag` | Container Registry | 에이전트 이미지(원격 빌드) |
| `appi-wccq2a3fwbnts`, `log-wccq2a3fwbnts` | App Insights, Log Analytics | 에이전트 트레이스·로그 |

모든 리소스가 `koreacentral`에 만들어졌습니다. 모델 배포도 확인합니다.

```text
gpt-oss-120b model=gpt-oss-120b v1 sku=GlobalStandard cap=10 state=Succeeded
```

### Foundry 계정의 agent hosting 구성

```powershell
az cognitiveservices account show -g rg-foundry-byoaks-krc -n aks-cog-sif6d27f3zpag --query properties.agentHostingConfigurations
```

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

확인한 내용: Foundry 계정의 `agentHostingConfigurations`에 클러스터, 두 identity, Storage 계정이 연결되어 있습니다. 포털의 Foundry 리소스 Agent hosting 화면에서도 같은 정보를 볼 수 있습니다.

### Storage 계정 속성

```text
kind=StorageV2 sku=Standard_ZRS accessTier=Hot minTls=TLS1_2 allowSharedKeyAccess=False
allowBlobPublicAccess=False isHnsEnabled=False publicNetworkAccess=Disabled
```

공유 키와 공개 blob 접근은 꺼져 있고, **공용 네트워크 접근도 `Disabled`**로 만들어졌습니다. 그래서 세션 스냅샷을 내 PC에서 직접 조회하려면 별도 조치가 필요합니다([05 단계](05-verify-byo-aks.md)의 V2 참고).

### identity별 역할 할당

| identity | 역할 | 범위 |
| --- | --- | --- |
| hosting identity | `Kubernetes Extension Contributor` | AKS 클러스터 |
| hosting identity | `Reader` | AKS 클러스터 |
| hosting identity | `Managed Identity Federated Identity Credential Contributor` | workload identity |
| workload identity | `Storage Blob Data Contributor` | Storage 계정 |

workload identity에는 federated credential 3개가 생겼습니다. 모두 클러스터 OIDC issuer(`https://koreacentral.oic.prod-aks.azure.com/<tenant-id>/<guid>/`)를 신뢰합니다.

| federated credential subject |
| --- |
| `system:serviceaccount:foundry-system:foundry-controller` |
| `system:serviceaccount:foundry-system:foundry-node-agent` |
| `system:serviceaccount:foundry-system:foundry-telemetry-controller` |

hosting identity는 클러스터에 확장을 설치하고 workload identity에 federated credential을 붙이는 권한만 갖습니다. 클러스터 안 구성 요소는 workload identity로 Storage에 세션 상태를 저장하는 구조입니다.

## 5. 클러스터 쪽 변화

`azd provision`이 끝나면 클러스터에 Foundry hosted agents 확장이 설치됩니다.

```powershell
az k8s-extension list --cluster-type managedClusters -g rg-foundry-byoaks-krc -c aks-foundry-byoaks-krc -o table
```

```text
foundry-hosted-agents-6da51c47ee66 type=Microsoft.Foundry.HostedAgents state=Succeeded autoUpgrade=True releaseTrain=preview
```

```powershell
kubectl get ns
kubectl get deploy,ds -n foundry-system
```

```text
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

확인한 내용:

- `foundry-system` namespace에 Deployment 6개와 DaemonSet 4개가 생겼고 모두 Ready입니다.
- DaemonSet은 `agents.ai.azure.com/sandbox-node=true`와 `kubernetes.azure.com/kata-vm-isolation=true` 레이블이 **모두** 있는 노드에만 배치됩니다. sandbox 풀을 늘리면 새 노드에도 자동으로 배치될 것으로 예상할 수 있고, 이는 V4에서 확인합니다.
- 프로젝트용 namespace `foundry-byoaks-krc-aea73f64d3`가 생겼습니다(레이블 `foundry.ai/hosted-agent-project=true`). 이 안에 프로젝트 텔레메트리 수집기 Pod 1개가 먼저 떠 있습니다.
- `agents.ai.azure.com` 그룹의 CRD `sandboxtemplates.agents.ai.azure.com`이 추가됐습니다.
- 프로젝트 namespace에는 `foundry-sandbox-default-deny`를 포함한 NetworkPolicy가 자동으로 생겼습니다. 02 단계에서 network policy를 필수로 요구한 이유가 여기에 있습니다.

| NetworkPolicy (프로젝트 namespace) | 대상 |
| --- | --- |
| `foundry-sandbox-default-deny` | 모든 Pod (기본 차단) |
| `foundry-sandbox-egress` | sandbox Pod의 허용 egress |
| `foundry-sandbox-egress-partial` | `agents.ai.azure.com/traffic-inspection=Partial` sandbox Pod |
| `foundry-project-<id>` | 프로젝트 텔레메트리 수집기 |
| `foundry-p-<id>-otlp-egress` | 텔레메트리가 켜진 sandbox Pod의 OTLP 전송 |

> 포털 화면 캡처는 이번 검증에서 생략하고 위 CLI 출력으로 대신했습니다.

## 다음 단계

[04. 에이전트 배포와 호출](04-deploy-invoke-agent.md)에서 샘플 에이전트를 이 클러스터에 배포하고 멀티턴 대화를 확인합니다.
