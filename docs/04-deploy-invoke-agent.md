# 04. 에이전트 배포와 호출 — 빌드, 권한, 멀티턴 대화, 로그

> 연결한 클러스터에 샘플 에이전트를 `azd deploy`로 배포하고, 에이전트 identity에 모델 권한을 준 뒤 `doctor` 진단, 멀티턴 호출, 세션 Pod 확인, 로그 확인까지 Quickstart 순서대로 진행합니다.
>
> 공식 문서: [Quickstart: Deploy a hosted agent to AKS](https://learn.microsoft.com/en-us/azure/foundry/agents/quickstarts/quickstart-hosted-agent-own-aks)


## 목표

이 모듈을 완료하면 다음을 할 수 있습니다.

- `azd deploy`로 ACR 원격 빌드와 에이전트 버전 활성화를 마치고 `active` 상태를 확인할 수 있습니다.
- 에이전트 instance identity에 `Cognitive Services OpenAI User`를 할당해야 하는 이유를 설명할 수 있습니다.
- `azd ai agent invoke`로 멀티턴 대화를 확인하고, cold start와 warm 호출의 지연 차이를 읽을 수 있습니다.
- 클러스터에 생긴 `sbx-*` 세션 Pod와 `azd ai agent monitor` 로그를 연결해서 볼 수 있습니다.

## 예상 소요 시간

15분 (`azd deploy` 약 3분 포함)

## 시작 전 상태

- [03. Foundry 프로비저닝](03-provision-foundry.md)의 완료 체크포인트를 모두 통과했다.
- 작업 폴더가 `$repo\work\sample`이고, `azd env`가 `byoaks-krc`다.
- 같은 셸에 `$env:AZD_ALPHA_ENABLE_AGENTS_BYO_AKS = "true"`가 설정되어 있다.
- 로컬에 Docker Desktop이 없어도 된다(원격 빌드).


## 태그 범례

| 태그 | 의미 |
|------|------|
| 🟢 **실행** | 직접 입력하거나 수행하는 단계 |
| 👁️ **설명** | 왜 이 단계를 하는지 이해하기 위한 읽기 전용 안내 |
| 📋 **예상 출력** | 2026-12-05 검증 때 실제로 나온 출력(가림 처리)이며, 결과를 비교하는 기준 |
| ⚠️ **주의** | 비용, 순서, 권한, 해석 제한 안내 |


## 진행 순서

1. `azd deploy`로 에이전트를 배포합니다.
2. 에이전트 버전과 instance identity를 확인합니다.
3. instance identity에 모델 호출 권한을 줍니다.
4. `azd ai agent doctor`로 진단합니다.
5. 멀티턴 호출로 대화 기억을 확인합니다.
6. 클러스터에서 세션 Pod를 확인합니다.
7. `azd ai agent monitor`로 로그를 확인합니다.

## 0. 새 셸에서 상태 복구 (선택)

<details>
<summary>새 PowerShell 창에서 다시 시작할 때 실행할 명령 보기</summary>

👁️ **설명**

같은 창을 계속 쓰면 건너뜁니다. 새 창에서는 `$repo`, kubeconfig 경로, preview flag, azd 환경 선택을 다시 맞춥니다.

🟢 **실행**

```powershell
# 저장소 루트로 이동하고 경로를 $repo에 저장
Set-Location <이 저장소를 클론한 경로>
$repo = (Get-Location).Path
# kubectl이 02에서 받은 kubeconfig 파일을 쓰도록 지정
$env:KUBECONFIG = "$repo\.azure\kubeconfig"
# BYO AKS는 azd alpha 기능이라 이 셸에서 preview flag를 다시 켬
$env:AZD_ALPHA_ENABLE_AGENTS_BYO_AKS = 'true'
# 샘플 폴더로 이동해 03에서 만든 azd 환경을 다시 선택
Set-Location "$repo\work\sample"
azd env select byoaks-krc
# 환경에 저장된 AKS 리소스 ID로 올바른 환경인지 확인
azd env get-value AKS_RESOURCE_ID
# 프로젝트 레이블이 붙은 namespace를 찾아 <project-namespace> 이름 확인
kubectl get ns -l foundry.ai/hosted-agent-project=true
```

📋 **예상 출력**

- `AKS_RESOURCE_ID`가 `.../managedClusters/aks-foundry-byoaks-krc`로 끝납니다.
- 프로젝트 namespace(`foundry-byoaks-krc-<id>`) 하나가 보입니다. 이 이름이 `<project-namespace>`입니다.

</details>

### 1) 배포 (`azd deploy`)

👁️ **설명**

샘플 에이전트는 `docker.remoteBuild: true`라서 이미지를 로컬 PC가 아니라 ACR에서 빌드합니다. `azd`가 이미지를 빌드·push하고, 에이전트 버전을 만든 뒤 활성화될 때까지 기다립니다.

🟢 **실행**

```powershell
# azure.yaml이 있는 샘플 폴더로 이동
Set-Location "$repo\work\sample"
# BYO AKS alpha 기능을 켬. azd deploy와 같은 셸이어야 적용됨
$env:AZD_ALPHA_ENABLE_AGENTS_BYO_AKS = "true"
# ACR 원격 빌드·push 후 에이전트 버전을 만들고 활성화될 때까지 대기
azd deploy --no-prompt
```

📋 **예상 출력**

2026-12-05 실제 출력(발췌):

```text
Deploying services (azd deploy)

  ai-project: Done [5s]
  agent-framework-agent-basic-responses-byoaks: Publishing (Publishing container) [3s]
  agent-framework-agent-basic-responses-byoaks: Deploying (Submitting agent version creation request) [1m41s]
  agent-framework-agent-basic-responses-byoaks: Deploying (Agent version created; waiting for activation) [2m23s]
  agent-framework-agent-basic-responses-byoaks: Deploying (Polling agent status (2/48)) [2m46s]
  agent-framework-agent-basic-responses-byoaks: Done [2m47s]
- Agent endpoint (responses): https://aks-cog-sif6d27f3zpag.services.ai.azure.com/api/projects/byoaks-krc/agents/agent-framework-agent-basic-responses-byoaks/endpoint/protocols/openai/responses?api-version=v1

SUCCESS: Your application was deployed to Azure in 2 minutes 53 seconds.
```

원격 빌드와 이미지 push에 약 1분 40초, 에이전트 버전 생성과 활성화에 약 1분이 걸려 **총 2분 53초**가 걸렸습니다.

### 2) 에이전트 버전과 instance identity 확인

👁️ **설명**

배포된 에이전트 버전이 `active`인지, 에이전트 전용 **instance identity**가 만들어졌는지 확인합니다. 에이전트가 모델을 호출할 때 이 identity를 씁니다.

🟢 **실행**

```powershell
# 배포된 에이전트 버전의 status와 instance_identity를 JSON으로 조회
azd ai agent show --output json
```

📋 **예상 출력**

```json
{
  "id": "agent-framework-agent-basic-responses-byoaks:1",
  "status": "active",
  "definition": {
    "kind": "hosted",
    "cpu": "0.5",
    "memory": "1Gi",
    "container_configuration": {
      "image": "crsif6d27f3zpag.azurecr.io/agent-framework-agent-basic-responses-byoaks/agent-framework-agent-basic-responses-byoaks-byoaks-krc:azd-deploy-1796457729"
    },
    "protocol_versions": [ { "protocol": "responses", "version": "2.0.0" } ]
  },
  "instance_identity": {
    "principal_id": "<principal-id>",
    "client_id": "<principal-id>"
  },
  "blueprint_reference": { "type": "ManagedAgentIdentityBlueprint" }
}
```

### 3) 모델 권한 부여

👁️ **설명**

에이전트 identity에 모델 호출 권한은 자동으로 부여되지 않습니다. Foundry 계정 범위에 **Cognitive Services OpenAI User**를 할당합니다.

🟢 **실행**

`<foundry-account>`는 03장 4)의 Foundry 계정 이름(예: `aks-cog-sif6d27f3zpag`)입니다.

```powershell
# 역할 할당 범위로 쓸 Foundry 계정 리소스 ID를 변수에 저장
$acctId    = az cognitiveservices account show -g rg-foundry-byoaks-krc -n <foundry-account> --query id -o tsv
# 에이전트 instance identity의 principal ID를 변수에 저장
$principal = (azd ai agent show --output json | ConvertFrom-Json).instance_identity.principal_id

# 에이전트 identity에 Foundry 계정 범위로 모델 호출 역할을 할당
# principal-type을 지정해 새 identity의 Graph 조회 지연 문제를 피함
az role assignment create --assignee-object-id $principal --assignee-principal-type ServicePrincipal `
  --role "Cognitive Services OpenAI User" --scope $acctId
```

📋 **예상 출력**

- `roleDefinitionName`이 `Cognitive Services OpenAI User`인 역할 할당 JSON이 출력됩니다.

⚠️ **주의**

이 할당 없이 호출하면 모델 호출이 거부됩니다. 이번 검증에서는 할당 후 약 50초 뒤에 한 첫 호출이 바로 성공해서 재시도가 필요 없었습니다. 권한 반영이 늦으면 1\~2분 뒤 다시 호출합니다.

### 4) 진단 (`azd ai agent doctor`)

👁️ **설명**

`doctor`는 로컬 설정, 인증, 원격 Foundry 프로젝트 상태를 한 번에 점검합니다. 호출 전에 실패 항목이 없는지 확인합니다.

🟢 **실행**

```powershell
# 로컬 설정·인증·원격 Foundry 프로젝트 상태를 한 번에 점검
azd ai agent doctor
```

📋 **예상 출력**

```text
Local
   (✓) azd extension reachable
   (✓) azure.yaml present and parseable
   (✓) azd environment selected
   (✓) agent service in azure.yaml
   (✓) FOUNDRY_PROJECT_ENDPOINT set
   (✓) agent definition valid (per service)
   (✓) manual env vars set
   (-) Configured toolboxes have endpoint env vars set -- skipped (no configured toolbox resources were found.)

Authentication
   (✓) authentication

Remote
   (✓) Foundry project endpoint reachable
   (✓) Developer has required role on Foundry project
   (✓) Agent configuration complies with Foundry Azure Policy
   (✓) Hosted agents are active
   (-) Configured connections exist on Foundry project -- skipped (no enabled connection services found.)
   (-) Project storage permissions -- skipped (no customer-owned Storage connections are bound to the project capability host.)

12 passed, 0 failed, 3 skipped
```

12개 통과, 0개 실패입니다. 건너뛴 3개는 샘플이 쓰지 않는 기능(toolbox, connection, capability host용 Storage 연결)입니다.

### 5) 멀티턴 호출

👁️ **설명**

새 세션에서 테스트 단어를 기억하라고 한 뒤, 같은 세션에서 그 단어를 물어봅니다. 두 번째 호출은 `--new-session` 없이 실행하므로 `azd`가 직전 세션을 이어 씁니다.

🟢 **실행**

```powershell
# 새 세션을 열어 테스트 단어를 기억시킴. 첫 호출이라 sandbox cold start 발생
azd ai agent invoke --new-session "Remember the test word ORCHID. Reply with a brief acknowledgment."
# --new-session 없이 직전 세션을 이어 써서 대화 기억을 확인
azd ai agent invoke "What test word did I ask you to remember?"
```

📋 **예상 출력**

첫 번째 호출(cold):

```text
Agent:        agent-framework-agent-basic-responses-byoaks (remote)
Message:      "Remember the test word ORCHID. Reply with a brief acknowledgment."
Session:      (new -- server will assign)
Conversation: conv_0756505a7d84037a00poStny13MlFLa4ER09gCT3uFoD9qkMsz

Session:      6cd5ff57a669190be0cd87df1761e5c9cb6e7f52f9cdcceb4b10074317e11e0 (assigned by server)
Trace ID:     7b1d998017cb4c53776aad9f902103ac
[agent-framework-agent-basic-responses-byoaks] Acknowledged: ORCHID.

Client elapsed: 33.637s
Platform latency (cold): response headers 31123 ms
  preprocess 216 ms | infra 28484 ms | readiness 37 ms | container 2386 ms
```

두 번째 호출(warm):

```text
Agent:        agent-framework-agent-basic-responses-byoaks (remote)
Message:      "What test word did I ask you to remember?"
Session:      6cd5ff57a669190be0cd87df1761e5c9cb6e7f52f9cdcceb4b10074317e11e0

Trace ID:     626e6ed390b99b777ac3f55518e2092d
[agent-framework-agent-basic-responses-byoaks] You asked me to remember the word **ORCHID**.

Client elapsed: 2.408s
Platform latency (warm): response headers 471 ms
  preprocess 104 ms | container 367 ms
```

- 두 번째 응답이 **ORCHID**를 정확히 기억했습니다. 멀티턴 대화가 정상입니다.
- 첫 호출은 **cold start**로 33.6초가 걸렸습니다. 대부분은 `infra 28484 ms`로, AKS 클러스터에 새 sandbox를 띄우는 시간입니다.
- 같은 세션의 두 번째 호출은 **warm** 상태라 2.4초(응답 헤더 471 ms)가 걸렸습니다.

⚠️ **주의**

`Session` 값(`<session-id>`)과 `Trace ID`를 적어 두세요. 7)의 로그 조회와 05장 V3의 App Insights 조회에 씁니다. 시간 값은 이번 한 번의 관찰이며 성능 보장치가 아닙니다.

### 6) 세션 Pod 확인

👁️ **설명**

첫 호출 때 Foundry가 프로젝트 namespace에 세션용 sandbox Pod를 만들었습니다. `sbx-`로 시작하는 Pod가 방금 만든 세션의 sandbox입니다.

🟢 **실행**

```powershell
# 프로젝트 namespace의 Pod와 배치 노드를 조회해 sbx-* 세션 Pod 확인
kubectl get pods -n <project-namespace> -o wide
```

📋 **예상 출력**

```text
NAME                                                              READY   STATUS    AGE     NODE
foundry-project-2e27db61126e2c81aba6f11d-6bf5fac70dc1-758f4k9wf   1/1     Running   9m31s   aks-sandbox-21153894-vmss000000
sbx-13d4400dc34c45fc96cc48754e-43a2512049e5292594fd7994ba8hzwbg   3/3     Running   78s     aks-sandbox-21153894-vmss000000
```

이 Pod가 어떤 runtime에서 실행되는지는 [05장 V1](05-verify-byo-aks.md#1-v1-kata-vm-격리-배치)에서 확인합니다.

### 7) 로그 (`azd ai agent monitor`)

👁️ **설명**

세션 컨테이너의 로그를 봅니다. `--type system`은 플랫폼 로그, `--type console`은 에이전트 컨테이너 표준 출력입니다.

🟢 **실행**

```powershell
# 세션의 플랫폼 로그(system)를 최근 100줄 조회
azd ai agent monitor --session-id <session-id> --type system  --tail 100
# 에이전트 컨테이너 표준 출력(console)을 최근 100줄 조회
azd ai agent monitor --session-id <session-id> --type console --tail 100
```

📋 **예상 출력**

2026-12-05 실제 출력(발췌, 가림 처리):

```text
17:07:08  combined  INFO azure.ai.agentserver: Inbound POST /responses started (x-request-id: <guid>, trace-id: 626e6ed390b99b777ac3f55518e2092d)
17:07:08  combined  INFO azure.ai.agentserver: Creating response caresp_...: streaming=True background=False store=True conversation_id=conv_0756505a7d84037a00poStny13MlFLa4ER09gCT3uFoD9qkMsz
17:07:08  combined  INFO azure.ai.agentserver: Foundry storage GET ***/storage/history/item_ids?api-version=v1 -> 200 (90.2ms)
17:07:08  combined  INFO azure.identity.aio._credentials.chained: DefaultAzureCredential acquired a token from ManagedIdentityCredential
17:07:09  combined  INFO httpx2: HTTP Request: POST https://aks-cog-sif6d27f3zpag.services.ai.azure.com/openai/v1/chat/completions "HTTP/1.1 200 OK"
17:07:10  combined  INFO azure.ai.agentserver.core: Foundry storage PUT ***/storage/state_stores/*/items/*?api-version=v1 -> 200 (130.7ms)
17:07:10  combined  INFO azure.ai.agentserver: Inbound POST /responses completed with status 200 in 1993.4ms (trace-id: 626e6ed390b99b777ac3f55518e2092d)
17:07:10  combined  INFO microsoft.opentelemetry.a365.core.exporters.agent365_exporter: No eligible genAI spans to export; nothing exported.
```

- sandbox 안의 에이전트 서버는 `ManagedIdentityCredential`(에이전트 instance identity)로 토큰을 받고, Foundry 계정의 `chat/completions`를 호출해 **200**을 받았습니다.
- 대화 기록은 Foundry storage(`storage/history`)에서 가져오고, 상태는 `state_stores`에 저장합니다. 멀티턴 대화가 이어지는 이유가 이 저장소입니다.
- trace ID가 `invoke` 출력의 `Trace ID`와 같아서, 같은 호출을 App Insights에서 추적할 수 있습니다(05장 V3).

⚠️ **주의**

`No eligible genAI spans to export` 메시지가 보여도 App Insights에는 모델 호출 span이 남습니다(05장 V3). 로그 시간은 로컬 시간대(KST)로 표시됩니다.

## 완료 체크포인트

| 항목 | 결과 | 걸린 시간 |
| --- | --- | --- |
| `azd deploy` (원격 빌드 + 에이전트 활성화) | 성공 | 2분 53초 |
| 모델 권한(`Cognitive Services OpenAI User`) | 성공 | 할당 약 50초 뒤 첫 호출 성공 |
| `azd ai agent doctor` | 성공 (12 통과, 0 실패) | |
| 멀티턴 호출 (ORCHID) | 성공 | cold 33.6초 / warm 2.4초 |
| `azd ai agent monitor` | 성공 | |

- `azd ai agent show`의 `status`가 `active`다.
- 두 번째 호출 응답에 **ORCHID**가 들어 있다.
- 프로젝트 namespace에 `sbx-*` Pod가 `Running`이다.
- `<session-id>`와 두 호출의 `Trace ID`를 적어 두었다.

## 트러블슈팅

| 증상 | 확인 명령 | 조치 |
| --- | --- | --- |
| `azd deploy`가 BYO AKS 관련 오류로 멈춘다 | `$env:AZD_ALPHA_ENABLE_AGENTS_BYO_AKS` | 같은 셸에서 preview flag를 `true`로 다시 설정합니다 |
| 에이전트가 모델을 호출하지 못한다(권한 오류) | `az role assignment list --assignee $principal --all -o table` | 3)의 `Cognitive Services OpenAI User` 할당을 확인하고 1\~2분 뒤 다시 호출합니다 |
| `doctor`에 `(✗)` 항목이 있다 | `azd ai agent doctor` | 실패한 항목의 메시지대로 환경 변수, 역할, 에이전트 상태를 고칩니다 |
| 출력 일부가 보이지 않는다 | `azd ai agent invoke ... *> invoke.log` | `\| Select-Object -First N`으로 자르면 azd 출력이 끊깁니다. 파일로 저장한 뒤 확인합니다 |
| `azd deploy`가 `409 ... The project workspace identity changed during version creation` | `azd env list`, 계정 이름이 이전 실습과 같은지 확인 | 삭제·purge한 이전 실습과 **같은 azd 환경 이름**으로 다시 만들면 계정·프로젝트 이름이 같아져 이전 에이전트가 남아 있을 수 있습니다. **새 azd 환경 이름**(`azd env new <새 이름>`)으로 다시 프로비저닝하는 것이 가장 확실합니다 |
| 배포는 성공했는데 호출이 `404 ... Subdomain does not map to a resource` | `azd ai agent show` | 위와 같은 같은 이름 재생성에서 15분 넘게 계속되었습니다. 기다리지 말고 리소스를 정리한 뒤 새 azd 환경 이름으로 다시 만듭니다 |
| 첫 호출이 30초 이상 걸린다 | 출력의 `Platform latency (cold)` | 정상입니다. 새 sandbox를 띄우는 `infra` 시간이 대부분입니다 |

이전 모듈: [03. Foundry 프로비저닝](./03-provision-foundry.md) · 다음 모듈: [05. BYO AKS 추가 검증](./05-verify-byo-aks.md)
