# 01. 사전 준비 — 도구, 확장, 권한, Korea Central 가용성

먼저 과금되는 AKS를 만들기 전에 도구와 확장을 최신으로 올리고, 이 구독과 Korea Central에서 필요한 것이 모두 갖춰졌는지 확인합니다. 이 단계에서 하나라도 막히면 이후 단계로 넘어가지 않습니다.

> 공식 문서: [Prerequisites and AKS requirements](https://learn.microsoft.com/en-us/azure/foundry/agents/how-to/hosted-agent-own-aks-prerequisites)

## 1. 사용한 도구와 버전 (2026-12-05 검증 시점)

| 도구 | 검증 버전 | 비고 |
| --- | --- | --- |
| PowerShell | 7.x (Windows) | 가이드의 모든 명령 기준 |
| Azure CLI (`az`) | 2.94.0 | `aks-preview` 22.0.0b17, `application-insights` 1.2.3 확장 |
| Azure Developer CLI (`azd`) | 1.40.1 | `microsoft.foundry` 확장 번들 1.3.0 |
| azd 확장 `azure.ai.agents` | 1.3.0 | `azd ai agent ...` 명령 |
| azd 확장 `azure.ai.projects` | 1.1.2 | BYO AKS(`agentHosting`) 프로비저닝 |
| `kubectl` | v1.37.2 | |
| `kubelogin` | v0.2.22 | Entra ID 기반 AKS kubeconfig 변환 |

## 2. 도구와 확장 업데이트

`azd`와 확장은 preview 기능 특성상 버전 차이가 그대로 동작 차이로 이어집니다. 그래서 시작 전에 모두 최신으로 맞춥니다.

```powershell
winget upgrade --id Microsoft.Azd --silent --accept-package-agreements --accept-source-agreements
az extension add --name aks-preview --upgrade --only-show-errors
az extension add --name application-insights --upgrade --only-show-errors
azd extension install microsoft.foundry --source azd
azd extension upgrade --all
```

`winget`으로 `azd`를 올렸다면 **새 터미널**을 열어야 새 버전이 잡힙니다.

## 3. 버전 확인

```powershell
azd version
azd extension list
az extension list -o table
kubectl version --client
kubelogin --version
```

실제 출력(발췌):

```text
azd version 1.40.1 (commit e4ef7eb74dc701c7c39ac7e3a43609bdc628a092) (stable)
ID                               NAME                                    STATUS          INSTALLED   LATEST
azure.ai.agents                  Foundry agents                          Up to date      1.3.0       1.3.0
azure.ai.connections             Foundry Connections                     Up to date      1.0.2       1.0.2
azure.ai.inspector               Foundry Agent Inspector                 Up to date      1.0.0       1.0.0
azure.ai.projects                Foundry Projects                        Up to date      1.1.2       1.1.2
azure.ai.routines                Foundry Routines                        Up to date      1.0.0       1.0.0
azure.ai.skills                  Foundry skills                          Up to date      1.0.1       1.0.1
azure.ai.toolboxes               Foundry Toolboxes                       Up to date      1.1.1       1.1.1
microsoft.foundry                Microsoft Foundry                       Up to date      1.3.0       1.3.0

aks-preview          22.0.0b17
application-insights 1.2.3

Client Version: v1.37.2
kubelogin version
git hash: v0.2.22/f341e3167eb2c077fd95f73b3c454236262299ce
```

확인한 내용: `azure.ai.agents`와 `azure.ai.projects`가 모두 `Up to date`입니다. 처음 확인했을 때는 각각 `1.0.0-beta.22`, `1.0.0-beta.15`였는데, 이 버전으로는 BYO AKS 관련 수정이 빠져 있습니다(다음 절 참고).

## 4. BYO AKS 지원 여부 확인 (게이트)

설치된 확장이 BYO AKS(`agentHosting`)를 실제로 지원하는지는 도움말만으로는 알기 어렵습니다. 그래서 `Azure/azure-dev` 저장소의 확장 CHANGELOG에서 관련 항목을 찾았습니다.

```powershell
gh api repos/Azure/azure-dev/contents/cli/azd/extensions/azure.ai.projects/CHANGELOG.md `
  -H "Accept: application/vnd.github.raw" | Select-String 'agentHosting|BYO|AKS'
```

실제 결과(요약):

| 확장 버전 | 내용 |
| --- | --- |
| `azure.ai.projects` 1.1.1 (2026-11-17) | AKS hosting을 쓰지 않으면 Bicep export에서 AKS 전용 리소스를 빼도록 수정 (#10915) |
| `azure.ai.projects` 1.1.2 (2026-12-03) | BYO AKS `azd down` 삭제 순서 수정 (#11037), `hostingPrincipalId`/`workloadPrincipalId` 자동 바인딩 수정 (#11049), Bicep에 `agentHosting` 매개변수가 없으면 조용히 무시하지 않고 거부 (#11036), BYO AKS preflight 오류 메시지 정리 (#10998) |
| `azure.ai.agents` 1.2.0 (2026-11-17) | #10915와 같은 수정 |

확인한 내용: BYO AKS 관련 수정은 `azure.ai.projects` 1.1.1과 1.1.2에 들어 있고, 설치된 버전은 1.1.2입니다. **게이트 통과**로 판단하고 다음 단계로 진행했습니다. 실제로 이 구독·리전이 preview 대상인지는 [03 단계](03-provision-foundry.md)의 `azd provision`에서 최종 확인됩니다.

## 5. 권한, quota, 리전 가용성 확인

### Windows `az.cmd` 인용 팁

Windows PowerShell에서 `az`는 `az.cmd` 배치 파일로 실행됩니다. 그래서 `--query "[?name=='x']"`처럼 `[?`, `'`, `@`가 들어간 JMESPath가 중간에 깨지기 쉽습니다. 이 가이드에서는 JSON으로 받아 PowerShell에서 거르는 방식을 씁니다.

```powershell
az vm list-usage -l koreacentral -o json | ConvertFrom-Json |
  Where-Object { $_.name.value -in 'standardDASv5Family','standardDDSv5Family' }
```

### 확인 명령

```powershell
$acct = az account show -o json | ConvertFrom-Json

# 1) 권한: 구독 범위 + 상속된 역할
az role assignment list --scope "/subscriptions/$($acct.id)" --include-inherited --assignee $acct.user.name -o json |
  ConvertFrom-Json | ForEach-Object { "{0} @ {1}" -f $_.roleDefinitionName, $_.scope }

# 2) quota: AKS 노드에 쓰는 VM 패밀리
az vm list-usage -l koreacentral -o json | ConvertFrom-Json |
  Where-Object { $_.name.value -in 'standardDASv5Family','standardDDSv5Family','cores' } |
  ForEach-Object { "{0}: {1}/{2}" -f $_.name.value, $_.currentValue, $_.limit }

# 3) 모델: gpt-oss-120b 제공 SKU
az cognitiveservices model list -l koreacentral -o json | ConvertFrom-Json |
  Where-Object { $_.model.name -eq 'gpt-oss-120b' } |
  ForEach-Object { "{0} v{1} kind={2} skus={3}" -f $_.model.name, $_.model.version, $_.kind, ($_.model.skus.name -join ',') }

# 4) AKS 버전
(az aks get-versions -l koreacentral -o json | ConvertFrom-Json).values |
  ForEach-Object { "{0} patches={1}" -f $_.version, ($_.patchVersions.PSObject.Properties.Name -join ',') }

# 5) VM SKU 제한
az vm list-skus -l koreacentral --size Standard_D8as_v5 -o json | ConvertFrom-Json |
  ForEach-Object { "{0} restrictions={1}" -f $_.name, $_.restrictions.Count }
```

실제 출력(가림 처리):

```text
=== roles (incl. inherited)
Storage Account Contributor @ /subscriptions/<subscription-id>
Foundry Account Owner @ /subscriptions/<subscription-id>
Owner @ /providers/Microsoft.Management/managementGroups/<mg>
=== quota koreacentral
cores: 2/100
standardDASv5Family: 0/100
standardDDSv5Family: 0/100
=== model gpt-oss-120b
gpt-oss-120b v1 kind=AIServices skus=GlobalStandard,DeveloperTier
gpt-oss-120b v4 kind=AIServices skus=GlobalStandard,DeveloperTier
=== AKS versions
1.37 patches=1.37.0,1.37.1
1.36 patches=1.36.0,1.36.1,1.36.2,1.36.3,1.36.4,1.36.5
=== SKU restrictions
Standard_D8as_v5 restrictions=0
Standard_D4ds_v5 restrictions=0
```

### 결과

| 항목 | 필요 조건 | Korea Central 결과 | 판정 |
| --- | --- | --- | --- |
| 권한 | 역할 할당을 만들 수 있는 권한(Owner 또는 User Access Administrator + Contributor) | 관리 그룹에서 상속된 Owner | 성공 |
| quota | System 풀 `Standard_D4ds_v5` ×1(4 vCPU), sandbox 풀 `Standard_D8as_v5` ×1\~2(8\~16 vCPU) | DDSv5 0/100, DASv5 0/100 | 성공 |
| 모델 | 샘플 기본값 `gpt-oss-120b` v1 GlobalStandard | GlobalStandard, DeveloperTier 제공 | 성공 |
| AKS 버전 | 문서 권장 `1.36.3` | 1.36.0\~1.36.5 지원 | 성공 |
| VM SKU | `Standard_D4ds_v5`, `Standard_D8as_v5` | 제한 없음 | 성공 |

> **데이터 처리 위치 주의:** Korea Central에서 `gpt-oss-120b`는 GlobalStandard와 DeveloperTier로만 제공되고, 리전 내 처리(Standard) SKU는 없습니다. 이 가이드는 샘플 기본값인 **GlobalStandard**를 그대로 쓰므로, Foundry 리소스와 AKS가 Korea Central에 있더라도 **모델 추론은 Korea Central 밖에서 처리될 수 있습니다.** 데이터 상주 요구사항이 있다면 리전 내 처리 SKU를 제공하는 모델로 바꿔야 합니다.

> **Preview 승인:** 샘플 README에는 "BYO AKS preview가 승인된 구독·리전"이 필요하다고 되어 있지만, 공개된 지원 리전 목록은 없습니다. 위 확인을 모두 통과해도 Korea Central 허용 여부는 `azd provision`을 실행해야 알 수 있습니다.

## 다음 단계

[02. AKS 프로비저닝](02-provision-aks.md)에서 샘플의 `provision_aks.ps1`로 BYO AKS 요구사항을 만족하는 클러스터를 만듭니다.
