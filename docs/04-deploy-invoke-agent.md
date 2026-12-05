# 04. 에이전트 배포와 호출 — 빌드, 권한, 멀티턴 대화, 로그

이제 연결한 클러스터에 샘플 에이전트를 배포하고, 실제로 멀티턴 대화가 되는지 확인합니다. Quickstart 순서 그대로 배포 → 모델 권한 부여 → 진단 → 호출 → 로그 확인 순으로 진행합니다.

> 공식 문서: [Quickstart: Deploy a hosted agent to AKS](https://learn.microsoft.com/en-us/azure/foundry/agents/quickstarts/quickstart-hosted-agent-own-aks)

## 1. 배포 (`azd deploy`)

샘플 에이전트는 `docker.remoteBuild: true`라서 이미지를 로컬 PC가 아니라 ACR에서 빌드합니다. 로컬에 Docker Desktop이 없어도 됩니다.

```powershell
Set-Location "$repo\work\sample"
$env:AZD_ALPHA_ENABLE_AGENTS_BYO_AKS = "true"
azd deploy --no-prompt
```

실제 출력(발췌):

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

확인한 내용: 원격 빌드와 이미지 push에 약 1분 40초, 에이전트 버전 생성과 활성화에 약 1분이 걸려 **총 2분 53초**가 걸렸습니다.

```powershell
azd ai agent show --output json
```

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

확인한 내용: 에이전트 버전이 `active`이고, 에이전트 전용 **instance identity**(`instance_identity.principal_id`)가 만들어졌습니다. 에이전트가 모델을 호출할 때 이 identity를 씁니다.

## 2. 모델 권한 부여

에이전트 identity에 모델 호출 권한은 자동으로 부여되지 않습니다. Foundry 계정 범위에 **Cognitive Services OpenAI User**를 할당합니다.

```powershell
$acctId    = az cognitiveservices account show -g rg-foundry-byoaks-krc -n aks-cog-sif6d27f3zpag --query id -o tsv
$principal = (azd ai agent show --output json | ConvertFrom-Json).instance_identity.principal_id

az role assignment create --assignee-object-id $principal --assignee-principal-type ServicePrincipal `
  --role "Cognitive Services OpenAI User" --scope $acctId
```

> 이 할당 없이 호출하면 모델 호출이 거부됩니다. 이번 검증에서는 할당 후 약 50초 뒤에 한 첫 호출이 바로 성공해서 재시도가 필요 없었습니다.

## 3. 진단 (`azd ai agent doctor`)

```powershell
azd ai agent doctor
```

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

확인한 내용: 12개 통과, 0개 실패입니다. 건너뛴 3개는 샘플이 쓰지 않는 기능(toolbox, connection, capability host용 Storage 연결)입니다.

## 4. 멀티턴 호출

먼저 새 세션에서 테스트 단어를 기억하라고 하고, 다음으로 같은 세션에서 그 단어를 물어봅니다.

```powershell
azd ai agent invoke --new-session "Remember the test word ORCHID. Reply with a brief acknowledgment."
azd ai agent invoke "What test word did I ask you to remember?"
```

실제 출력:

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

확인한 내용:

- 두 번째 응답이 **ORCHID**를 정확히 기억했습니다. 멀티턴 대화가 정상입니다.
- 첫 호출은 **cold start**로 33.6초가 걸렸습니다. 대부분은 `infra 28484 ms`로, AKS 클러스터에 새 sandbox를 띄우는 시간입니다.
- 같은 세션의 두 번째 호출은 **warm** 상태라 2.4초(응답 헤더 471 ms)가 걸렸습니다.

클러스터에도 새 sandbox Pod가 보입니다.

```powershell
kubectl get pods -n foundry-byoaks-krc-aea73f64d3 -o wide
```

```text
NAME                                                              READY   STATUS    AGE     NODE
foundry-project-2e27db61126e2c81aba6f11d-6bf5fac70dc1-758f4k9wf   1/1     Running   9m31s   aks-sandbox-21153894-vmss000000
sbx-13d4400dc34c45fc96cc48754e-43a2512049e5292594fd7994ba8hzwbg   3/3     Running   78s     aks-sandbox-21153894-vmss000000
```

`sbx-`로 시작하는 Pod가 방금 만든 세션의 sandbox입니다. 이 Pod가 어떤 runtime에서 실행되는지는 [05](05-verify-byo-aks.md)의 V1에서 확인합니다.

## 5. 로그 (`azd ai agent monitor`)

```powershell
azd ai agent monitor --session-id <session-id> --type system  --tail 100
azd ai agent monitor --session-id <session-id> --type console --tail 100
```

실제 출력(발췌, 가림 처리):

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

확인한 내용:

- sandbox 안의 에이전트 서버는 `ManagedIdentityCredential`(에이전트 instance identity)로 토큰을 받고, Foundry 계정의 `chat/completions`를 호출해 **200**을 받았습니다.
- 대화 기록은 Foundry storage(`storage/history`)에서 가져오고, 상태는 `state_stores`에 저장합니다. 멀티턴 대화가 이어지는 이유가 이 저장소입니다.
- trace ID가 `invoke` 출력의 `Trace ID`와 같아서, 같은 호출을 App Insights에서 추적할 수 있습니다(V3).
- `No eligible genAI spans to export` 메시지는 V3에서 확인합니다.

## 정리

| 항목 | 결과 | 걸린 시간 |
| --- | --- | --- |
| `azd deploy` (원격 빌드 + 에이전트 활성화) | 성공 | 2분 53초 |
| 모델 권한(`Cognitive Services OpenAI User`) | 성공 | 할당 약 50초 뒤 첫 호출 성공 |
| `azd ai agent doctor` | 성공 (12 통과, 0 실패) | |
| 멀티턴 호출 (ORCHID) | 성공 | cold 33.6초 / warm 2.4초 |
| `azd ai agent monitor` | 성공 | |

## 다음 단계

[05. BYO AKS 추가 검증](05-verify-byo-aks.md)에서 Kata 격리(V1), 세션 스냅샷(V2), App Insights(V3), 노드 스케일링(V4)을 확인합니다.
