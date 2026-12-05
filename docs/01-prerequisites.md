# 01. 사전 준비 — 도구, 확장, 권한, Korea Central 가용성

> 과금되는 AKS를 만들기 전에 도구와 확장을 최신으로 맞추고, 이 구독과 Korea Central에서 BYO AKS에 필요한 권한, quota, 모델, AKS 버전, VM SKU가 모두 갖춰졌는지 확인합니다.
>
> 공식 문서: [Prerequisites and AKS requirements](https://learn.microsoft.com/en-us/azure/foundry/agents/how-to/hosted-agent-own-aks-prerequisites)


## 목표

이 모듈을 완료하면 다음을 할 수 있습니다.

- `azd`, `azd` 확장, Azure CLI 확장, `kubectl`, `kubelogin`을 이 가이드의 검증 버전 이상으로 맞출 수 있습니다.
- 설치된 `azure.ai.projects` 확장이 BYO AKS(`agentHosting`) 수정을 포함하는지 CHANGELOG로 확인할 수 있습니다.
- 권한, quota, 모델 SKU, AKS 버전, VM SKU 제한을 Korea Central 기준으로 점검하고 표로 판정할 수 있습니다.
- `gpt-oss-120b` GlobalStandard 배포가 데이터 처리 위치에 어떤 의미인지 설명할 수 있습니다.

## 예상 소요 시간

15분

## 시작 전 상태

- Windows에서 PowerShell 7을 사용하고, `az login`과 `azd auth login`으로 같은 계정에 로그인되어 있다.
- 실습 전용 구독을 선택해 두었다(`az account show`). 운영 구독이나 공유 클러스터에서는 실습하지 않는다.
- 이 저장소를 클론했고, PowerShell 작업 폴더가 저장소 루트다.
- 아직 리소스 그룹이나 AKS 클러스터를 만들지 않았다.


## 태그 범례

| 태그 | 의미 |
|------|------|
| 🟢 **실행** | 직접 입력하거나 수행하는 단계 |
| 👁️ **설명** | 왜 이 단계를 하는지 이해하기 위한 읽기 전용 안내 |
| 📋 **예상 출력** | 2026-12-05 검증 때 실제로 나온 출력(가림 처리)이며, 결과를 비교하는 기준 |
| ⚠️ **주의** | 비용, 순서, 권한, 해석 제한 안내 |


## 진행 순서

1. 도구와 확장을 최신으로 올립니다.
2. 설치된 버전을 확인합니다.
3. BYO AKS 지원 여부를 확장 CHANGELOG로 확인합니다(첫 번째 게이트).
4. 권한, quota, 모델, AKS 버전, VM SKU를 확인합니다.
5. 결과를 표로 판정하고 데이터 처리 위치를 확인합니다.

### 1) 도구와 확장 업데이트

👁️ **설명**

BYO AKS는 preview 기능이라 `azd`와 확장 버전 차이가 그대로 동작 차이로 이어집니다. 그래서 시작 전에 모두 최신으로 맞춥니다. 이 가이드를 검증할 때 사용한 버전은 다음과 같습니다.

| 도구 | 검증 버전 | 비고 |
| --- | --- | --- |
| PowerShell | 7.x (Windows) | 가이드의 모든 명령 기준 |
| Azure CLI (`az`) | 2.94.0 | `aks-preview` 22.0.0b17, `application-insights` 1.2.3 확장 |
| Azure Developer CLI (`azd`) | 1.40.1 | `microsoft.foundry` 확장 번들 1.3.0 |
| azd 확장 `azure.ai.agents` | 1.3.0 | `azd ai agent ...` 명령 |
| azd 확장 `azure.ai.projects` | 1.1.2 | BYO AKS(`agentHosting`) 프로비저닝 |
| `kubectl` | v1.37.2 | |
| `kubelogin` | v0.2.22 | Entra ID 기반 AKS kubeconfig 변환 |

🟢 **실행**

```powershell
winget upgrade --id Microsoft.Azd --silent --accept-package-agreements --accept-source-agreements
az extension add --name aks-preview --upgrade --only-show-errors
az extension add --name application-insights --upgrade --only-show-errors
azd extension install microsoft.foundry --source azd
azd extension upgrade --all
```

📋 **예상 출력**

- 오류 없이 끝나면 됩니다. 이미 최신이면 `No available upgrade` 같은 메시지가 나옵니다.

⚠️ **주의**

`winget`으로 `azd`를 올렸다면 **새 터미널**을 열어야 새 버전이 잡힙니다. 새 터미널에서는 저장소 루트로 다시 이동합니다.

### 2) 버전 확인

👁️ **설명**

확장이 실제로 올라갔는지 확인합니다. 특히 `azure.ai.agents`와 `azure.ai.projects`가 `Up to date`여야 합니다.

🟢 **실행**

```powershell
azd version
azd extension list
az extension list -o table
kubectl version --client
kubelogin --version
```

📋 **예상 출력**

2026-12-05 실제 출력(발췌):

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

⚠️ **주의**

처음 확인했을 때는 `azure.ai.agents`가 `1.0.0-beta.22`, `azure.ai.projects`가 `1.0.0-beta.15`였습니다. 이 버전에는 다음 단계에서 확인하는 BYO AKS 수정이 빠져 있으니, beta 버전이 보이면 1)을 다시 실행합니다.

### 3) BYO AKS 지원 여부 확인 (게이트)

👁️ **설명**

설치된 확장이 BYO AKS(`agentHosting`)를 실제로 지원하는지는 도움말만으로는 알기 어렵습니다. 그래서 `Azure/azure-dev` 저장소의 확장 CHANGELOG에서 관련 항목을 찾습니다.

🟢 **실행**

```powershell
gh api repos/Azure/azure-dev/contents/cli/azd/extensions/azure.ai.projects/CHANGELOG.md `
  -H "Accept: application/vnd.github.raw" | Select-String 'agentHosting|BYO|AKS'
```

📋 **예상 출력**

2026-12-05 실제 결과(요약):

| 확장 버전 | 내용 |
| --- | --- |
| `azure.ai.projects` 1.1.1 (2026-11-17) | AKS hosting을 쓰지 않으면 Bicep export에서 AKS 전용 리소스를 빼도록 수정 (#10915) |
| `azure.ai.projects` 1.1.2 (2026-12-03) | BYO AKS `azd down` 삭제 순서 수정 (#11037), `hostingPrincipalId`/`workloadPrincipalId` 자동 바인딩 수정 (#11049), Bicep에 `agentHosting` 매개변수가 없으면 조용히 무시하지 않고 거부 (#11036), BYO AKS preflight 오류 메시지 정리 (#10998) |
| `azure.ai.agents` 1.2.0 (2026-11-17) | #10915와 같은 수정 |

BYO AKS 관련 수정은 `azure.ai.projects` 1.1.1과 1.1.2에 들어 있고, 설치된 버전은 1.1.2입니다. **게이트 통과**로 판단하고 다음 단계로 진행했습니다.

⚠️ **주의**

이 구독과 리전이 실제로 preview 대상인지는 [03. Foundry 프로비저닝](03-provision-foundry.md)의 `azd provision`에서 최종 확인됩니다(두 번째 게이트).

### 4) 권한, quota, 리전 가용성 확인

👁️ **설명**

AKS와 Foundry를 만들고 역할을 할당할 수 있는지, Korea Central에 필요한 VM과 모델이 있는지 한 번에 확인합니다. Windows PowerShell에서 `az`는 `az.cmd` 배치 파일로 실행되어 `--query "[?name=='x']"`처럼 `[?`, `'`, `@`가 들어간 JMESPath가 깨지기 쉽습니다. 그래서 이 가이드는 JSON으로 받아 PowerShell에서 거르는 방식을 씁니다.

🟢 **실행**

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
foreach ($size in 'Standard_D8as_v5','Standard_D4ds_v5') {
  az vm list-skus -l koreacentral --size $size -o json | ConvertFrom-Json |
    ForEach-Object { "{0} restrictions={1}" -f $_.name, $_.restrictions.Count }
}
```

📋 **예상 출력**

2026-12-05 실제 출력(가림 처리):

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

⚠️ **주의**

quota는 sandbox 풀을 2대로 늘리는 [05장 V4](05-verify-byo-aks.md#4-v4-sandbox-노드-풀-스케일링)까지 고려해 `standardDASv5Family`에 16 vCPU 이상 여유가 있어야 합니다.

### 5) 결과 판정과 데이터 처리 위치

👁️ **설명**

4)의 출력을 아래 기준과 비교합니다. 하나라도 실패하면 02로 넘어가지 않습니다.

| 항목 | 필요 조건 | Korea Central 결과 | 판정 |
| --- | --- | --- | --- |
| 권한 | 역할 할당을 만들 수 있는 권한(Owner 또는 User Access Administrator + Contributor) | 관리 그룹에서 상속된 Owner | 성공 |
| quota | System 풀 `Standard_D4ds_v5` ×1(4 vCPU), sandbox 풀 `Standard_D8as_v5` ×1\~2(8\~16 vCPU) | DDSv5 0/100, DASv5 0/100 | 성공 |
| 모델 | 샘플 기본값 `gpt-oss-120b` v1 GlobalStandard | GlobalStandard, DeveloperTier 제공 | 성공 |
| AKS 버전 | 문서 권장 `1.36.3` | 1.36.0\~1.36.5 지원 | 성공 |
| VM SKU | `Standard_D4ds_v5`, `Standard_D8as_v5` | 제한 없음 | 성공 |

⚠️ **주의**

- **데이터 처리 위치:** Korea Central에서 `gpt-oss-120b`는 GlobalStandard와 DeveloperTier로만 제공되고, 리전 내 처리(Standard) SKU는 없습니다. 이 가이드는 샘플 기본값인 **GlobalStandard**를 쓰므로, Foundry 리소스와 AKS가 Korea Central에 있더라도 **모델 추론은 Korea Central 밖에서 처리될 수 있습니다.** 데이터 상주 요구사항이 있다면 리전 내 처리 SKU를 제공하는 모델로 바꿔야 합니다.
- **Preview 승인:** 샘플 README에는 "BYO AKS preview가 승인된 구독·리전"이 필요하다고 되어 있지만, 공개된 지원 리전 목록은 없습니다. 위 확인을 모두 통과해도 Korea Central 허용 여부는 `azd provision`을 실행해야 알 수 있습니다.

## 완료 체크포인트

- `azd extension list`에서 `azure.ai.agents` 1.3.0 이상, `azure.ai.projects` 1.1.2 이상이 `Up to date`로 보인다.
- `azure.ai.projects` CHANGELOG에서 BYO AKS 관련 수정(#11037, #11049, #11036)을 확인했다.
- 구독 또는 상위 범위에서 Owner(또는 User Access Administrator + Contributor)를 확인했다.
- Korea Central에서 DASv5, DDSv5 quota 여유와 `gpt-oss-120b` GlobalStandard 제공을 확인했다.
- 모델 추론이 Korea Central 밖에서 처리될 수 있다는 점을 설명할 수 있다.

## 트러블슈팅

| 증상 | 확인 명령 | 조치 |
| --- | --- | --- |
| `azd extension list`에 `1.0.0-beta.*` 버전이 보인다 | `azd extension list` | `azd extension upgrade --all`을 실행하고, 그래도 안 되면 `azd` 자체를 `winget upgrade`로 올린 뒤 새 터미널에서 다시 확인합니다 |
| `azd version`이 업그레이드 전 버전을 보여 준다 | `Get-Command azd \| Select-Object Source` | 기존 터미널은 이전 PATH를 쥐고 있습니다. 새 터미널을 엽니다 |
| `--query`의 JMESPath가 `az.cmd`에서 깨진다 | 같은 명령을 `-o json`으로 실행 | `-o json \| ConvertFrom-Json`으로 받아 `Where-Object`로 거릅니다 |
| 역할 목록에 Owner가 없다 | `az role assignment list --include-inherited ...` | 구독 관리자에게 Owner 또는 User Access Administrator + Contributor를 요청합니다. 03장의 `azd provision`이 identity와 역할 할당을 만듭니다 |
| DASv5 quota 여유가 16 vCPU 미만이다 | `az vm list-usage -l koreacentral -o table` | 포털의 할당량 화면에서 증설을 요청하거나, V4 확장 단계를 건너뜁니다 |

이전 모듈: [00. 개요](../README.md) · 다음 모듈: [02. AKS 프로비저닝](./02-provision-aks.md)
