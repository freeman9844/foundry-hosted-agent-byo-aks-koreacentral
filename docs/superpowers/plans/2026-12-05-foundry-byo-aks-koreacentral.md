# Foundry Hosted Agent on BYO AKS — Korea Central 검증 가이드 구현 계획

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Korea Central에 Foundry와 AKS를 실제로 배포해 BYO AKS hosted agent의 기본 동작과 V1\~V4를 검증하고, 그 결과를 한국어 실습 가이드로 만들어 `freeman9844` private 저장소에 올린다.

**Architecture:** 공식 샘플(`Azure-Samples/foundry-hosted-agents-on-your-aks`, 커밋 `7f7e4c3`)의 `provision_aks.ps1`과 `azd provision`/`azd deploy`를 그대로 사용한다. 이 저장소에는 가이드 문서(`README.md`, `docs/0N-*.md`)와 PowerShell 도우미를 둔다. 도우미는 순수 함수 모듈(Pester로 단위 테스트)과 Azure·`kubectl`을 호출하는 얇은 래퍼 스크립트로 나눈다. 실제 실행 로그는 저장소 밖에 저장하고, 가림 처리한 발췌만 문서에 싣는다.

**Tech Stack:** PowerShell 7 / Windows, Pester 6.2.0, Azure CLI 2.94.0(+`aks-preview`, `application-insights`), azd(+`microsoft.foundry` 확장 번들), `kubectl`, `kubelogin`, `gh`

**Spec:** `docs/superpowers/specs/2026-12-05-foundry-byo-aks-koreacentral-design.md`

## Global Constraints

- 모든 리소스는 리전 `koreacentral`에 배포한다. 리전 우회는 금지한다.
- 리소스 그룹: `rg-foundry-byoaks-krc` / AKS: `aks-foundry-byoaks-krc` / azd 환경: `byoaks-krc` / Kubernetes: `1.36.3`
- 샘플 클론 위치: `work\sample` (gitignore 대상, 커밋 `7f7e4c3`로 checkout). 샘플은 이 저장소에 복사하지 않는다.
- 모델: `gpt-oss-120b` GlobalStandard(샘플 기본값). 추론이 Korea Central 밖에서 처리될 수 있다는 점을 가이드에 명시한다.
- 원본 로그 위치: `$LogDir = "C:\Users\jungwoonlee\.copilot\session-state\62aaa3ee-c500-4c6b-a087-48a81da62df3\files\logs"`. 명령 출력은 `| Tee-Object -FilePath "$LogDir\<task>-<step>.log"`로 저장한다.
- 문서에 싣는 출력은 반드시 `ConvertTo-RedactedText`(Task 1)를 거친다. 커밋 전에는 `Find-SensitiveText`로 검사해 결과가 0건이어야 한다. 테스트 코드와 픽스처에도 실제 ID를 쓰지 않고 더미 GUID만 쓴다.
- 자리표시자: `<subscription-id>`, `<tenant-id>`, `<user-upn>`, `<principal-id>`, `<guid>`, `<token>`, `<redacted>`
- 문서는 한국어로 쓰고, 제품명·명령어·코드는 원문을 유지한다. 단계 형식은 목적 1\~2줄 → 명령 → 실제 출력 → 확인한 내용 → 다음 단계 순서이며, 해당 Learn 문서 링크를 단다.
- Markdown: 같은 문단에서 범위 표기 `~`는 `\~`로 쓰고, 표 셀 안의 `|`는 백틱 안이라도 `\|`로 쓴다.
- 실행하지 않은 결과를 성공으로 적지 않는다. 결과는 `성공`, `부분 성공`, `실패`, `차단됨`, `미검증` 중 하나로 표기한다.
- GitHub: `freeman9844/foundry-hosted-agent-byo-aks-koreacentral`를 **private**으로 만든다. 명령마다 `$env:GH_TOKEN = gh auth token -u freeman9844`를 쓰고 `gh auth switch`는 금지한다. public 전환은 사용자 승인 후에만 한다.
- 커밋 trailer: `Co-authored-by: Copilot <223556219+Copilot@users.noreply.github.com>`, `Copilot-Session: 62aaa3ee-c500-4c6b-a087-48a81da62df3`
- **게이트:** Task 2(확장 지원)나 Task 4(`azd provision`)에서 preview 미지원 또는 미승인으로 차단되면 Task 8의 "차단 경로"로 바로 간다. 차단 내용 기록 → 리소스 그룹 삭제 → 사용자에게 보고 → 중단 순서다.

## Review Focus

1. **리소스 ID·URL·연결 문자열 안의 GUID**(예: `/subscriptions/<GUID>/...`, `InstrumentationKey=<GUID>;`)도 가려져야 한다 → Task 1 `redacts guid embedded in resource id and connection string`
2. **대문자 GUID와 이미 가린 텍스트를 다시 처리하는 경우**: 대소문자와 관계없이 가려지고, 두 번 적용해도 결과가 같아야 한다 → Task 1 `redacts uppercase guid`, `is idempotent`
3. **JWT, `AccountKey=`, `SharedAccessSignature`** 같은 비밀 값이 출력에 섞인 경우에도 가려지고, 검사에서 걸려야 한다 → Task 1 `redacts bearer token and account key`, `Find-SensitiveText flags guid and account key`
4. **sandbox 레이블은 있지만 Kata가 아닌 노드, 또는 Kata 노드인데 Pod가 다른 노드에 있는 경우**: V1 보고서가 "통과"로 잘못 표시하면 안 된다 → Task 6 `marks pod on non-sandbox node as fail`, `marks runc runtime as fail`
5. **AKS 요구사항 중 하나만 빠진 경우**(예: network policy `none`, OIDC 비활성): 해당 항목만 실패로 표시되어야 한다 → Task 3 `fails only network policy check when policy is none`

---

### Task 1: 저장소 골격과 민감 정보 가림 모듈

**Files:**
- Create: `.gitignore`, `scripts/lib/Redaction.psm1`, `tests/Redaction.Tests.ps1`

**Interfaces:**
- Produces:
  - `ConvertTo-RedactedText -Text <string> [-Known <hashtable>] -> string`. `-Known`은 원문을 자리표시자로 바꾸는 맵이다(예: `@{ '<구독 GUID>' = '<subscription-id>'; '<테넌트 GUID>' = '<tenant-id>'; '<UPN>' = '<user-upn>' }`). Known 맵을 먼저 적용한다. 그다음 남은 GUID는 `<guid>`, `eyJ...` JWT는 `<token>`, `AccountKey=...;`·`SharedAccessSignature=...`·`sig=...` 값은 `<redacted>`, 남은 `*@*.onmicrosoft.com`은 `<user-upn>`으로 바꾼다.
  - `Find-SensitiveText -Path <string[]> -> [pscustomobject]@{ Path; Line; Match }[]`. 위와 같은 패턴을 찾고, 자리표시자 문자열은 무시한다.

- [ ] **Step 1: `.gitignore` 작성**: `work/`, `.azure/`, `*.log`, `.env`, `kubeconfig*`
- [ ] **Step 2: 실패하는 테스트 작성** (`tests/Redaction.Tests.ps1`, `BeforeAll { Import-Module "$PSScriptRoot/../scripts/lib/Redaction.psm1" -Force }`)

```powershell
It 'replaces known subscription id' {
  ConvertTo-RedactedText -Text '/subscriptions/aaaaaaaa-0000-0000-0000-000000000001/rg' -Known @{ 'aaaaaaaa-0000-0000-0000-000000000001' = '<subscription-id>' } |
    Should -Be '/subscriptions/<subscription-id>/rg'
}
It 'redacts guid embedded in resource id and connection string' {
  ConvertTo-RedactedText -Text 'InstrumentationKey=11111111-2222-3333-4444-555555555555;IngestionEndpoint=https://x' |
    Should -Be 'InstrumentationKey=<guid>;IngestionEndpoint=https://x'
}
It 'redacts uppercase guid' { ConvertTo-RedactedText -Text 'id: AAAAAAAA-BBBB-CCCC-DDDD-EEEEEEEEEEEE' | Should -Be 'id: <guid>' }
It 'is idempotent' { $once = ConvertTo-RedactedText -Text 'x 11111111-2222-3333-4444-555555555555'; ConvertTo-RedactedText -Text $once | Should -Be $once }
It 'redacts bearer token and account key' {
  $r = ConvertTo-RedactedText -Text "Bearer eyJhbGciOiJIUzI1NiJ9.eyJzdWIiOiIxIn0.abc AccountKey=Zm9vYmFy==;"
  $r | Should -Not -Match 'eyJ'; $r | Should -Not -Match 'Zm9vYmFy'
}
It 'redacts upn' { ConvertTo-RedactedText -Text 'user: a.b@Contoso123.onmicrosoft.com' | Should -Be 'user: <user-upn>' }
It 'Find-SensitiveText flags guid and account key but ignores placeholders' {
  $f = Join-Path $TestDrive 'd.md'
  Set-Content $f "ok <subscription-id>`nbad 11111111-2222-3333-4444-555555555555`nAccountKey=abc;"
  (Find-SensitiveText -Path $f).Line | Should -Be @(2,3)
}
```

- [ ] **Step 3: 실패 확인** — Run: `Invoke-Pester tests/Redaction.Tests.ps1 -Output Detailed` / Expected: 모듈이 없어 FAIL
- [ ] **Step 4: `scripts/lib/Redaction.psm1` 구현** (위 Interfaces의 두 함수를 export, 정규식은 대소문자 구분 없음)
- [ ] **Step 5: 통과 확인** — 같은 명령 / Expected: 7 passed, 0 failed
- [ ] **Step 6: 커밋** — `chore: add repo skeleton and redaction helpers`

### Task 2: 도구·확장 준비와 BYO AKS 지원 게이트 + `docs/01-prerequisites.md`

**Files:**
- Create: `docs/01-prerequisites.md`

**Interfaces:**
- Consumes: Task 1 `ConvertTo-RedactedText`, `Find-SensitiveText`
- Produces: 게이트 결과(통과/차단)와 `$Known` 맵 구성 방법(구독 ID, 테넌트 ID, UPN을 `az account show`에서 가져옴). 이후 모든 Task가 같은 방식으로 `$Known`을 만든다.

- [ ] **Step 1: 도구 업데이트** — `winget upgrade Microsoft.Azd`, `az extension add --name aks-preview --upgrade`, `az extension add --name application-insights --upgrade`, `azd extension install microsoft.foundry --source azd`, `azd extension upgrade --all`. 출력은 `$LogDir\02-tools.log`에 저장한다.
- [ ] **Step 2: 버전 확인** — Run: `azd version; azd extension list; az extension show --name aks-preview -o table; kubectl version --client; kubelogin --version` / Expected: `azure.ai.agents`·`azure.ai.projects`가 `Installed` 상태이고 최신 버전이다(작성 시점 기준 1.3.0 / 1.1.2 이상).
- [ ] **Step 3: BYO AKS 지원 게이트** — `Azure/azure-dev` 저장소의 `cli/azd/extensions/azure.ai.projects/CHANGELOG.md`와 `azure.ai.agents/CHANGELOG.md`에서 `agentHosting`, `BYO`, `AKS`를 검색한다(`gh api repos/Azure/azure-dev/contents/...`). 지원이 들어간 버전이 설치 버전 이하인지 확인한다. / 통과: 지원 근거가 확인된다. 근거가 없으면 Task 4의 `azd provision`이 최종 판정이므로, "근거 미확인"으로 기록하고 진행 여부를 사용자에게 묻는다(AKS 생성 전).
- [ ] **Step 4: 권한·quota·가용성 재확인** — 구독 Owner 상속, `standardDASv5Family`/`standardDDSv5Family` quota, `gpt-oss-120b` GlobalStandard, AKS `1.36.3`. 설계 문서 §3의 확인 방법을 따르고, Windows `az.cmd`의 JMESPath 인용 문제를 피하려고 `-o json | ConvertFrom-Json`으로 필터링한다.
- [ ] **Step 5: `docs/01-prerequisites.md` 작성** — 도구 표, 설치 명령, 가림 처리한 실제 출력, 리전 가용성 결과, 데이터 처리 위치 주의(GlobalStandard), Windows `az.cmd` 인용 팁
- [ ] **Step 6: 검사와 커밋** — Run: `Find-SensitiveText -Path docs/*.md` / Expected: 0건 → 커밋 `docs: add prerequisites guide`

### Task 3: AKS 프로비저닝과 요구사항 검사 + `docs/02-provision-aks.md`

**Files:**
- Create: `scripts/lib/AksRequirements.psm1`, `scripts/Test-AksRequirements.ps1`, `tests/AksRequirements.Tests.ps1`, `tests/fixtures/aks-cluster.json`, `tests/fixtures/aks-nodepools.json`, `docs/02-provision-aks.md`

**Interfaces:**
- Produces:
  - `Test-AksRequirement -Cluster <psobject> -NodePools <psobject[]> -> [pscustomobject]@{ Check; Expected; Actual; Pass }[]` (순수 함수). 입력은 `az aks show`와 `az aks nodepool list`의 JSON이다. Check 이름은 `KubernetesVersion`(>= 1.31), `Sku`(Automatic 아님), `NetworkPlugin`(`azure` + `networkPluginMode=overlay` 또는 pod subnet), `NetworkPolicy`(`none`/null이면 실패), `Identity`(SystemAssigned 또는 UserAssigned), `OidcIssuer`, `WorkloadIdentity`, `SystemPool`(mode System 1개 이상), `SandboxPool`(mode User, osSku `AzureLinux`, workloadRuntime `KataVmIsolation`, count >= 1, 레이블 `agents.ai.azure.com/sandbox-node=true`), `ProvisioningState`(클러스터와 sandbox 풀 모두 `Succeeded`), `NodeImage`(sandbox 풀 `nodeImageVersion`이 `AKSAzureLinux-V3katagen2-202608.14.0` 이상)
  - `scripts/Test-AksRequirements.ps1 -ResourceGroup <string> -Name <string>`: az로 JSON을 가져와 표로 출력하고, 실패가 있으면 exit 1

- [ ] **Step 1: 픽스처 작성** — 모든 요구사항을 만족하는 cluster·nodepool JSON(필요한 필드만, 더미 GUID)
- [ ] **Step 2: 실패하는 테스트 작성**

```powershell
It 'passes all checks for compliant fixture' { (Test-AksRequirement -Cluster $c -NodePools $p | Where-Object { -not $_.Pass }) | Should -BeNullOrEmpty }
It 'fails only network policy check when policy is none' {
  $c.networkProfile.networkPolicy = 'none'
  (Test-AksRequirement -Cluster $c -NodePools $p | Where-Object { -not $_.Pass }).Check | Should -Be @('NetworkPolicy')
}
It 'fails sandbox pool when workload runtime is OCIContainer' {
  ($p | Where-Object name -eq 'sandbox').workloadRuntime = 'OCIContainer'
  (Test-AksRequirement -Cluster $c -NodePools $p | Where-Object { -not $_.Pass }).Check | Should -Be @('SandboxPool')
}
It 'fails node image older than katagen2-202608.14.0' {
  ($p | Where-Object name -eq 'sandbox').nodeImageVersion = 'AKSAzureLinux-V3katagen2-202607.01.0'
  (Test-AksRequirement -Cluster $c -NodePools $p | Where-Object { -not $_.Pass }).Check | Should -Be @('NodeImage')
}
```

- [ ] **Step 3: 실패 확인** — `Invoke-Pester tests/AksRequirements.Tests.ps1 -Output Detailed` / Expected: FAIL
- [ ] **Step 4: 모듈과 래퍼 구현** — 노드 이미지는 `katagen2-` 뒤의 `YYYYMM.DD.N`을 `[version]`으로 비교한다.
- [ ] **Step 5: 통과 확인** — Expected: 4 passed
- [ ] **Step 6: 샘플 클론** — `git clone https://github.com/Azure-Samples/foundry-hosted-agents-on-your-aks work\sample; git -C work\sample checkout 7f7e4c3`
- [ ] **Step 7: 리소스 그룹 생성과 미리보기** — 환경 변수 5개(`AZURE_SUBSCRIPTION_ID`, `AZURE_LOCATION=koreacentral`, `RESOURCE_GROUP`, `AKS_NAME`, `KUBERNETES_VERSION=1.36.3`)를 설정하고, `az group create -n rg-foundry-byoaks-krc -l koreacentral` → `work\sample\provision_aks.ps1` / Expected: 계획 출력과 `AKS_RESOURCE_ID=` 줄
- [ ] **Step 8: Apply** — `work\sample\provision_aks.ps1 -Apply` (`$LogDir\03-provision-aks.log`) / Expected: 클러스터와 `sandbox` 풀 생성. `AKS_RESOURCE_ID` 값을 기록한다.
- [ ] **Step 9: 요구사항 검사** — Run: `scripts\Test-AksRequirements.ps1 -ResourceGroup rg-foundry-byoaks-krc -Name aks-foundry-byoaks-krc` / Expected: 모든 항목 Pass, exit 0. 실패 항목이 있으면 원인을 기록하고, `az aks update`/`az aks nodepool` 명령으로 보정한 뒤 문서에 적는다.
- [ ] **Step 10: `docs/02-provision-aks.md` 작성** — 스크립트가 하는 일, 미리보기와 Apply 출력, 요구사항 검사 표, 노드 목록(`kubectl get nodes -L agents.ai.azure.com/sandbox-node`)
- [ ] **Step 11: 검사와 커밋** — `Find-SensitiveText` 0건 → `feat: add AKS requirement checker and AKS provisioning guide`

### Task 4: Foundry 프로비저닝 + `docs/03-provision-foundry.md`

**Files:**
- Create: `docs/03-provision-foundry.md`

**Interfaces:**
- Consumes: Task 3 `AKS_RESOURCE_ID`
- Produces: Foundry 계정 리소스 ID, 프로젝트 엔드포인트, 자동 생성된 Storage 계정·hosting/workload identity·ACR·App Insights 이름(Task 5\~7에서 사용)

- [ ] **Step 1: azd 환경 구성** — `work\sample`에서 `azd env new byoaks-krc --subscription <sub> --location koreacentral`, `azd env set AKS_RESOURCE_ID ...`, `AZURE_RESOURCE_GROUP rg-foundry-byoaks-krc`, `AZURE_SUBSCRIPTION_ID`, `AZURE_LOCATION koreacentral`
- [ ] **Step 2: 프로비저닝** — `$env:AZD_ALPHA_ENABLE_AGENTS_BYO_AKS = "true"; azd provision` (`$LogDir\04-provision.log`) → `azd show` / Expected: 성공하고 프로젝트 정보가 출력된다. **게이트:** agentHosting 미인식, 리전·구독 미승인 오류가 나면 Task 8의 차단 경로로 간다.
- [ ] **Step 3: 생성 리소스 확인** — `az resource list -g rg-foundry-byoaks-krc -o table`, Foundry 계정의 agent hosting 관련 속성(`az resource show --ids <account-id>` 출력에서 hosting 관련 필드), Storage 계정 속성(StorageV2, Hot, TLS1_2, `allowSharedKeyAccess=false`, `allowBlobPublicAccess=false`, `isHnsEnabled=false`), identity 2개의 역할 할당
- [ ] **Step 4: 클러스터 쪽 변화 확인** — `az aks get-credentials --file .azure\kubeconfig ...` → `kubelogin convert-kubeconfig -l azurecli` → `kubectl get ns`, `kubectl get pods -A`, `az k8s-extension list --cluster-type managedClusters ...` / Expected: `foundry-system` namespace와 Foundry 확장이 보인다.
- [ ] **Step 5: 포털 확인(보조)** — Foundry 리소스의 Agent hosting(Connected AKS) 화면 스크린샷 1장을 `docs/images/03-agent-hosting.png`로 저장한다. 구독 ID 등 민감 정보는 가린다. 캡처할 수 없으면 생략하고 CLI 출력으로 대신한다.
- [ ] **Step 6: `docs/03-provision-foundry.md` 작성** — 환경 변수 표, preview flag 설명, 출력, 자동 생성 리소스와 역할 표, BYO AKS 구성 요소 설명
- [ ] **Step 7: 검사와 커밋** — `docs: add Foundry provisioning guide`

### Task 5: 에이전트 배포·호출 + `docs/04-deploy-invoke-agent.md`

**Files:**
- Create: `docs/04-deploy-invoke-agent.md`

**Interfaces:**
- Consumes: Task 4 Foundry 계정 리소스 ID
- Produces: 에이전트 이름 `agent-framework-agent-basic-responses-byoaks`, 세션 ID(Task 6·7에서 사용), 에이전트 instance principal ID

- [ ] **Step 1: 배포** — `azd deploy` → `azd ai agent show --output json` / Expected: `instance_identity.principal_id`가 있다.
- [ ] **Step 2: 모델 권한 부여** — `az role assignment create --assignee-object-id <principal> --assignee-principal-type ServicePrincipal --role "Cognitive Services OpenAI User" --scope <foundry-account-id>`
- [ ] **Step 3: 진단** — `azd ai agent doctor` / Expected: 차단 실패 없음, 버전 active
- [ ] **Step 4: 멀티턴 호출** — `azd ai agent invoke --new-session "Remember the test word ORCHID. Reply with a brief acknowledgment."` → `azd ai agent invoke "What test word did I ask you to remember?"` / Expected: 두 번째 응답에 `ORCHID`. 권한 오류가 나면 5분 간격으로 최대 3회 다시 시도하고, 기다린 시간을 기록한다.
- [ ] **Step 5: 로그** — `azd ai agent monitor --session-id <id> --type system --tail 100`, `--type console` / Expected: 요청과 성공 응답
- [ ] **Step 6: 문서 작성** — 배포, 권한, 호출, 로그 단계별로 가림 처리한 출력과 걸린 시간을 싣는다.
- [ ] **Step 7: 검사와 커밋** — `docs: add agent deploy and invoke guide`

### Task 6: V1 Kata 배치 · V4 스케일링 검증

**Files:**
- Create: `scripts/lib/SandboxPlacement.psm1`, `scripts/Get-SandboxPlacement.ps1`, `tests/SandboxPlacement.Tests.ps1`, `tests/fixtures/pods.json`, `tests/fixtures/nodes.json`
- Create: `docs/05-verify-byo-aks.md` (V1·V4 섹션)

**Interfaces:**
- Produces:
  - `Get-SandboxPlacementReport -Pods <psobject> -Nodes <psobject> [-Namespace <string[]>] -> [pscustomobject]@{ Namespace; Pod; Node; RuntimeClass; NodeIsSandbox; NodeIsKata; Pass }[]` (순수 함수, 입력은 `kubectl get pods -A -o json`과 `kubectl get nodes -o json`). `NodeIsSandbox`는 레이블 `agents.ai.azure.com/sandbox-node=true`가 있는 경우다. `NodeIsKata`는 모듈 상수 `$KataNodeLabels`(초기값 `kubernetes.azure.com/kata-mshv-vm-isolation`, `kubernetes.azure.com/kata-vm-isolation`) 중 하나가 `true`인 경우다. `Pass` = `NodeIsSandbox -and NodeIsKata -and RuntimeClass -match 'kata'`
  - `scripts/Get-SandboxPlacement.ps1 [-Namespace <string[]>] [-Kubeconfig <string>]`: 보고서를 표로 출력한다.

- [ ] **Step 1: 실패하는 테스트 작성** (픽스처: `agent-ok`는 sandbox·kata 노드와 kata runtime, `agent-on-system`은 system 노드, `agent-runc`는 sandbox 노드와 runtime 없음, namespace는 `proj-ns`·`foundry-system`)

```powershell
It 'passes pod on kata sandbox node with kata runtime class' { ($r | Where-Object Pod -eq 'agent-ok').Pass | Should -BeTrue }
It 'marks pod on non-sandbox node as fail' { ($r | Where-Object Pod -eq 'agent-on-system').Pass | Should -BeFalse }
It 'marks runc runtime as fail' { ($r | Where-Object Pod -eq 'agent-runc').Pass | Should -BeFalse }
It 'filters by namespace' { (Get-SandboxPlacementReport -Pods $pods -Nodes $nodes -Namespace 'proj-ns').Namespace | Select-Object -Unique | Should -Be 'proj-ns' }
```

- [ ] **Step 2: 실패 확인** → **Step 3: 구현** → **Step 4: 통과 확인** (Expected: 4 passed)
- [ ] **Step 5: V1 실제 실행** — Task 5 호출 직후 Pod가 살아 있을 때 실행한다: `kubectl get pods -A -o wide`, `scripts\Get-SandboxPlacement.ps1 -Kubeconfig .azure\kubeconfig`, `kubectl get runtimeclass`, `kubectl get node <sandbox-node> -o jsonpath='{.metadata.labels}'`. 에이전트 Pod가 없으면 새 세션으로 invoke한 뒤 다시 확인한다. / 통과: 에이전트 Pod의 `Pass=True`
- [ ] **Step 6: Kata 레이블 이름 확정** — Step 5의 실제 노드 레이블로 `$KataNodeLabels`와 픽스처를 맞추고 테스트를 다시 실행한다(4 passed).
- [ ] **Step 7: V4 스케일링** — `az aks nodepool scale -g rg-foundry-byoaks-krc --cluster-name aks-foundry-byoaks-krc -n sandbox --node-count 2` → `kubectl get nodes -L agents.ai.azure.com/sandbox-node` → `kubectl get ds -A`, `kubectl get pods -A -o wide --field-selector spec.nodeName=<new-node>` → 새 세션 2개를 invoke하고 `Get-SandboxPlacement.ps1`로 배치를 관찰한다. / 통과: 새 노드가 Ready이고 레이블이 있으며 Foundry DaemonSet Pod가 배치된다. 세션 Pod가 새 노드에 배치되었는지는 관찰 결과로만 적는다(보장 여부는 주장하지 않음).
- [ ] **Step 8: 원복** — `--node-count 1`
- [ ] **Step 9: 문서 작성** — `docs/05-verify-byo-aks.md`의 V1·V4 섹션(명령, 기대 결과, 실제 결과, 판정)
- [ ] **Step 10: 검사와 커밋** — `feat: add sandbox placement verifier and V1/V4 results`

### Task 7: V2 세션 스냅샷 · V3 App Insights 검증

**Files:**
- Create: `scripts/Get-SessionSnapshot.ps1`, `scripts/Get-AgentTelemetry.ps1`
- Modify: `docs/05-verify-byo-aks.md` (V2·V3 섹션 추가)

**Interfaces:**
- Consumes: Task 4 Storage 계정·App Insights 이름, Task 5 세션 ID
- Produces:
  - `scripts/Get-SessionSnapshot.ps1 -StorageAccount <string> [-Since <datetime>]`: `az storage container list`/`az storage blob list --auth-mode login`으로 `Since` 이후 변경된 blob(container, name, size, lastModified)을 출력한다.
  - `scripts/Get-AgentTelemetry.ps1 -ResourceGroup <string> -AppInsights <string> [-Minutes <int>=60]`: `az monitor app-insights query`로 `requests`, `dependencies`, `traces`의 건수와 최근 10건(operation name, resultCode, duration)을 출력한다.

- [ ] **Step 1: 조회 권한** — 실행 사용자에게 Storage 계정 범위의 `Storage Blob Data Reader`를 부여한다(공유 키가 비활성화되어 있으므로 필요). 이 내용을 문서에 적는다.
- [ ] **Step 2: 스크립트 2개 작성** (얇은 래퍼라 단위 테스트는 없음. Step 3·4의 실제 실행으로 검증한다.)
- [ ] **Step 3: V2 실행** — 새 세션으로 `"Remember the test word MAGNOLIA."`를 invoke하고 `$t0`를 기록한다. 5분 간격으로 최대 60분까지 `Get-SessionSnapshot.ps1 -Since $t0`를 실행해 blob이 처음 보이는 시점을 기록한다. 그다음 같은 세션으로 `"What test word did I ask you to remember?"`를 invoke한다. / 통과: blob이 생성되고 응답에 `MAGNOLIA`가 있다. 60분 안에 blob이 없으면 `미검증`으로 기록하고 관찰 내용을 남긴다.
- [ ] **Step 4: V3 실행** — `Get-AgentTelemetry.ps1 -Minutes 120` / 통과: invoke 시각과 맞는 `requests` 또는 루트 span이 있다. 모델 호출 `dependencies`가 있는지는 따로 기록한다(없으면 "GPT-OSS 경로에서 보장되지 않음").
- [ ] **Step 5: 문서 작성** — V2·V3 섹션(대기 시간, GUID를 가린 blob 경로 패턴, KQL과 결과)
- [ ] **Step 6: 검사와 커밋** — `feat: add snapshot and telemetry verifiers with V2/V3 results`

### Task 8: README·트러블슈팅·정리(cleanup)

**Files:**
- Create: `README.md`, `docs/06-troubleshooting-cleanup.md`

**Interfaces:**
- Consumes: Task 2\~7의 판정 결과와 로그

- [ ] **Step 1: README 작성** — 한 줄 요약, preview·비용·데이터 처리 위치 주의, mermaid 아키텍처(Foundry account/project ↔ AKS(system 풀, sandbox Kata 풀, `foundry-system`) ↔ ACR·Storage·App Insights, identity 3종), 검증 결과 요약표(열: 항목, 판정, 근거 문서 링크 / 행: 기본 배포·호출, V1\~V4), 문서 목차, 검증 환경(날짜, 도구·확장 버전, 샘플 커밋 `7f7e4c3`)
- [ ] **Step 2: 트러블슈팅 작성** — 실제로 겪은 문제마다 증상 → 원인 → 해결을 적는다. BYO AKS 비지원 기능 요약과 Learn 링크를 단다.
- [ ] **Step 3: 정리 실행** — `work\sample`에서 `azd down --purge --force` → 남은 리소스는 `az group delete -n rg-foundry-byoaks-krc --yes` → `az cognitiveservices account list-deleted`로 soft-delete를 확인하고 남아 있으면 purge → `az group exists -n rg-foundry-byoaks-krc`가 `false`이고 AKS 노드 리소스 그룹(`MC_rg-foundry-byoaks-krc_*`)이 없는지 확인 / Expected: 모두 삭제
- [ ] **Step 4: 정리 섹션 작성** — 위 명령과 실제 출력
- [ ] **차단 경로 (게이트에서 들어온 경우):** 판정 `차단됨`, 오류 메시지, 시도한 확인 절차를 README 요약표와 `docs/06`에 적는다 → Step 3 정리 → Task 9로 private push → 사용자에게 보고하고 중단한다.
- [ ] **Step 5: 최종 검사** — `Find-SensitiveText -Path README.md,docs/*.md,scripts/**/*.ps1,tests/**/*` 0건 → `Invoke-Pester tests -Output Detailed` 전체 통과 → 코드 블록 밖의 이스케이프되지 않은 이중 `~`와 표 행 안의 이스케이프되지 않은 `|`를 눈으로 확인한다.
- [ ] **Step 6: 커밋** — `docs: add README, troubleshooting and cleanup`

### Task 9: private 저장소 게시

**Files:** 없음

- [ ] **Step 1: 저장소 생성** — `$env:GH_TOKEN = gh auth token -u freeman9844; gh repo create freeman9844/foundry-hosted-agent-byo-aks-koreacentral --private --source . --remote origin`
- [ ] **Step 2: push** — 같은 셸에서 `git -c credential.helper= -c "credential.helper=!gh auth git-credential" push -u origin HEAD:main` (gh가 `GH_TOKEN`을 사용하므로 활성 계정은 바뀌지 않는다)
- [ ] **Step 3: 확인** — `gh repo view freeman9844/foundry-hosted-agent-byo-aks-koreacentral --json visibility,url` / Expected: `"visibility":"PRIVATE"`
- [ ] **Step 4: 사용자에게 검토 요청** — 저장소 URL과 검증 결과 요약을 전달한다. public 전환(`gh repo edit --visibility public --accept-visibility-change-consequences`)은 사용자가 승인한 뒤에만 한다.
