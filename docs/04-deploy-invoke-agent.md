# 04. 에이전트 배포와 호출 — 빌드, 버전 생성, 권한, 멀티턴 대화, 로그

> 샘플의 `azd deploy`가 한 번에 처리하는 일을 단계별로 나눠 진행합니다. `az acr build`로 이미지를 원격 빌드하고, Foundry 데이터 평면 API를 `az rest`로 호출해 에이전트 버전을 만들고, 모델 권한을 준 뒤 멀티턴 호출, 세션 Pod, 세션 로그를 확인합니다. 마지막으로 06장에서 쓸 `azd` 환경을 만듭니다.
>
> 공식 문서: [Quickstart: Deploy a hosted agent to AKS](https://learn.microsoft.com/en-us/azure/foundry/agents/quickstarts/quickstart-hosted-agent-own-aks)


## 목표

이 모듈을 완료하면 다음을 할 수 있습니다.

- `az acr build`로 로컬 Docker 없이 에이전트 이미지를 ACR에서 빌드할 수 있습니다.
- 에이전트 버전 정의(`kind: hosted`, 이미지, CPU·메모리, 프로토콜)를 직접 작성해 Foundry에 등록하고 `active` 상태를 확인할 수 있습니다.
- 에이전트 instance identity에 `Cognitive Services OpenAI User`를 할당해야 하는 이유를 설명할 수 있습니다.
- Responses API로 멀티턴 대화를 확인하고, cold start와 warm 호출의 지연 차이를 읽을 수 있습니다.
- 클러스터에 생긴 `sbx-*` 세션 Pod와 세션 로그 스트림을 연결해서 볼 수 있습니다.

## 예상 소요 시간

20분 (이미지 빌드 약 1분, 첫 호출 cold start 약 40초 포함)

## 시작 전 상태

- [03. Foundry 프로비저닝](03-provision-foundry.md)의 완료 체크포인트를 모두 통과했다.
- 03장 1)의 변수와 `$projEp`, `$projNs`가 이 셸에 있다. 새 창이면 0.을 실행한다.
- 본인에게 Foundry 계정 범위 `Foundry User`가 할당되어 있다(03장 8)).
- 로컬에 Docker Desktop이 없어도 된다(ACR 원격 빌드).


## 태그 범례

| 태그 | 의미 |
|------|------|
| 🟢 **실행** | 직접 입력하거나 수행하는 단계 |
| 👁️ **설명** | 왜 이 단계를 하는지 이해하기 위한 읽기 전용 안내 |
| 📋 **예상 출력** | 2026-12-07 검증 때 실제로 나온 출력(가림 처리)이며, 결과를 비교하는 기준 |
| ⚠️ **주의** | 비용, 순서, 권한, 해석 제한 안내 |


## 진행 순서

1. `az acr build`로 에이전트 이미지를 빌드합니다.
2. 에이전트 버전을 만듭니다.
3. 활성화와 instance identity를 확인합니다.
4. instance identity에 모델 호출 권한을 줍니다.
5. 멀티턴 호출로 대화 기억을 확인합니다.
6. 클러스터에서 세션 Pod를 확인합니다.
7. 세션 로그 스트림을 확인합니다.
8. 06장에서 쓸 `azd` 환경을 만듭니다.

## 0. 새 셸에서 상태 복구 (선택)

<details>
<summary>새 PowerShell 창에서 다시 시작할 때 실행할 명령 보기</summary>

👁️ **설명**

같은 창을 계속 쓰면 건너뜁니다. 새 창에서는 `$repo`, kubeconfig 경로, 03장 변수, 이 모듈의 에이전트 변수를 다시 설정합니다.

🟢 **실행**

```powershell
# 저장소 루트로 이동하고 경로를 $repo에 저장
Set-Location <이 저장소를 클론한 경로>
$repo = (Get-Location).Path
# kubectl이 02에서 받은 kubeconfig 파일을 쓰도록 지정
$env:KUBECONFIG = "$repo\.azure\kubeconfig"
# 02장 2)에서 저장한 접미사로 03장 변수 복구
$suffix = Get-Content "$repo\.azure\suffix.txt"
$sub    = az account show --query id -o tsv
$loc    = 'koreacentral'
$rg     = "rg-foundry-byoaks-krc-$suffix"
$aks    = 'aks-foundry-byoaks-krc'
$acct   = "cog-byoaks-$suffix"
$proj   = 'byoaks-krc'
$acr    = "crbyoaks$suffix"
$appi   = "appi-byoaks-$suffix"
$model  = 'gpt-oss-120b'
$projEp = "https://$acct.services.ai.azure.com/api/projects/$proj"
$projNs = kubectl get ns -l foundry.ai/hosted-agent-project=true -o jsonpath='{.items[0].metadata.name}'
# 이 모듈의 에이전트 이름과 버전 API 주소
$agent  = 'agent-framework-agent-basic-responses-byoaks'
$verUrl = "$projEp/agents/$agent/versions"
# 2)까지 진행했다면 가장 최근 버전 정보를 다시 조회해 $v에 저장
$v = (az rest --method get --url "$($verUrl)?api-version=v1" --resource https://ai.azure.com -o json | ConvertFrom-Json).data |
  Sort-Object { [int]$_.version } | Select-Object -Last 1
# 5)까지 진행했다면 마지막 응답의 세션 ID를 다시 넣음
# $sid = '<session-id>'
$projNs
```

📋 **예상 출력**

- 프로젝트 namespace 이름(`foundry-byoaks-krc-<id>`)이 출력됩니다.

</details>

### 1) 이미지 빌드 (`az acr build`)

👁️ **설명**

샘플 에이전트 폴더(`src\agent-framework-agent-basic-responses-byoaks`)에는 `Dockerfile`이 있습니다. `az acr build`는 이 폴더를 압축해 ACR로 올리고, ACR이 직접 이미지를 빌드해 저장합니다. 그래서 로컬에 Docker가 없어도 됩니다. 샘플의 `azure.yaml`에 있는 `docker.remoteBuild: true`가 `azd deploy` 안에서 하는 일과 같습니다.

🟢 **실행**

```powershell
# 에이전트 이름과 버전 API 주소를 변수에 저장
$agent  = 'agent-framework-agent-basic-responses-byoaks'
$verUrl = "$projEp/agents/$agent/versions"
# 샘플 에이전트 폴더를 ACR로 올려 원격 빌드하고 <agent>:v1 태그로 저장(약 1분)
# --no-logs로 빌드 로그 스트리밍을 생략하고, 결과는 아래 명령으로 확인
az acr build -r $acr -t "$($agent):v1" "$repo\work\sample\src\$agent" --no-logs -o none
# 저장된 태그와 빌드 실행 결과 확인
az acr repository show-tags -n $acr --repository $agent -o tsv
az acr task list-runs -r $acr --top 1 -o table
```

📋 **예상 출력**

2026-12-07 실제 출력입니다. `az acr build`는 업로드 과정을 `WARNING`으로 보여 주고, 빌드가 끝날 때까지 기다립니다.

```text
WARNING: Packing source code into tar to upload...
WARNING: Uploading archived source code from '<temp>\build_archive_<id>.tar.gz'...
WARNING: Sending context (139.012 KiB) to registry: crbyoaks<suffix>...
WARNING: Queued a build with ID: de1
WARNING: Waiting for an agent...
v1
RUN ID    TASK    PLATFORM    STATUS     TRIGGER    STARTED               DURATION
--------  ------  ----------  ---------  ---------  --------------------  ----------
de1               linux       Succeeded  Manual     2026-12-07T05:26:25Z  00:00:50
```

명령 전체에 **1분 11초**, 그중 ACR의 빌드 실행에 50초가 걸렸습니다.

### 2) 에이전트 버전 생성

👁️ **설명**

Foundry 데이터 평면의 `POST {project}/agents/{agent}/versions`로 에이전트 버전을 만듭니다. 에이전트가 아직 없으면 이 호출이 에이전트와 버전 1을 함께 만듭니다. 요청 본문은 샘플 `agent.yaml`·`azure.yaml`의 설정과 같습니다.

| 필드 | 값 | 의미 |
| --- | --- | --- |
| `definition.kind` | `hosted` | 내 컨테이너를 Foundry가 호스팅. BYO AKS 계정에서는 03장의 클러스터에서 실행됩니다 |
| `container_configuration.image` | `crbyoaks<suffix>.azurecr.io/<agent>:v1` | 1)에서 빌드한 이미지 |
| `cpu`, `memory` | `0.5`, `1Gi` | 세션 sandbox 하나의 리소스 |
| `protocol_versions` | `responses` `2.0.0` | OpenAI Responses 호환 프로토콜로 호출받음 |
| `environment_variables` | `AZURE_AI_MODEL_DEPLOYMENT_NAME=gpt-oss-120b` 등 | 에이전트 코드가 쓸 모델 배포 이름 |

`FOUNDRY_PROJECT_ENDPOINT`는 플랫폼이 컨테이너에 자동으로 넣어 주므로 지정하지 않습니다. `az rest --resource https://ai.azure.com`은 Foundry 데이터 평면용 토큰을 받아 호출합니다.

🟢 **실행**

```powershell
# 에이전트 버전 정의 작성
$def = @{
  description = 'A basic Agent Framework Responses agent hosted on a customer-managed AKS cluster.'
  definition  = @{
    kind   = 'hosted'
    cpu    = '0.5'
    memory = '1Gi'
    container_configuration = @{ image = "$acr.azurecr.io/$($agent):v1" }
    protocol_versions       = @(@{ protocol = 'responses'; version = '2.0.0' })
    environment_variables   = @{ PYTHONNOUSERSITE = '1'; AZURE_AI_MODEL_DEPLOYMENT_NAME = $model }
  }
} | ConvertTo-Json -Depth 6
$tmp = New-TemporaryFile
Set-Content $tmp $def
# Foundry 데이터 평면 API로 에이전트 버전 생성(응답까지 약 40초)
$v = az rest --method post --url "$($verUrl)?api-version=v1" --resource https://ai.azure.com `
  --body "@$tmp" -o json | ConvertFrom-Json
Remove-Item $tmp
# 버전 번호, 상태, 에이전트 전용 instance identity 확인
$v | Select-Object id, version, status | Format-List
$v.instance_identity
```

📋 **예상 출력**

```text
id      : agent-framework-agent-basic-responses-byoaks:1
version : 1
status  : creating

client_id                            principal_id
---------                            ------------
<principal-id>                       <principal-id>
```

응답이 오기까지 **42초**가 걸렸습니다. 응답에는 `instance_identity`(에이전트 전용 Entra ID), `blueprint_reference`(`ManagedAgentIdentityBlueprint`), `agent_guid`도 들어 있습니다.

⚠️ **주의**

같은 정의로 다시 POST하면 버전 2, 3이 계속 만들어집니다. 이미지만 바꿔 새 버전을 만들 때도 같은 API를 씁니다.

👁️ **설명**

[Foundry 포털](https://ai.azure.com)에서도 에이전트가 만들어진 것을 확인할 수 있습니다. 프로젝트(`byoaks-krc`)의 **Agents** 메뉴에 에이전트가 `Hosted` 유형, 버전 1로 보입니다. 상태는 3)에서 `active`가 된 뒤 `Running`으로 표시됩니다.

![Foundry 포털 Agents 목록. agent-framework-agent-basic-responses-byoaks가 Version 1, Status Running, Type Hosted로 표시된 화면](images/04-foundry-portal-agents.png)

에이전트 이름을 누르면 **Playground**에서 2)의 정의(Kind `hosted`, Code asset의 ACR 이미지, Protocol `responses v2.0.0`)를 확인하고 바로 대화를 시험해 볼 수 있습니다.

![Foundry 포털 에이전트 Playground. Agent info의 Kind hosted, Code asset의 crbyoaks<suffix>.azurecr.io 이미지, Protocol responses v2.0.0이 보이는 화면](images/04-foundry-portal-agent-playground.png)

### 3) 활성화와 instance identity 확인

👁️ **설명**

`creating` 상태의 버전이 `active`가 될 때까지 기다립니다. 활성화되면 Foundry가 프로젝트 namespace에 이 버전의 sandbox 템플릿을 만듭니다. 아직 세션 Pod는 없고, 첫 호출 때 생깁니다.

🟢 **실행**

```powershell
# 5초 간격으로 버전 상태를 조회해 active가 될 때까지 대기(최대 5분)
$n = $v.version
foreach ($i in 1..60) {
  Start-Sleep 5
  $v = az rest --method get --url "$verUrl/$($n)?api-version=v1" --resource https://ai.azure.com -o json | ConvertFrom-Json
  "{0}  {1}" -f (Get-Date -Format HH:mm:ss), $v.status
  if ($v.status -in 'active', 'failed') { break }
}
# 클러스터에 생긴 이 버전의 sandbox 템플릿과 이미지 확인
kubectl get sandboxtemplates -n $projNs
```

📋 **예상 출력**

```text
14:29:21  active
NAME                                                        IMAGE                                                                     AGE
tpl-agent-framework-ag-1-34f960e732e5971537055de919becbbf   crbyoaks<suffix>.azurecr.io/agent-framework-agent-basic-responses-byoaks:v1   5s
```

검증에서는 첫 조회에서 이미 `active`였습니다. 시각과 `AGE`는 실행 시점에 따라 다릅니다. `SandboxTemplate`의 이미지가 2)에서 지정한 이미지와 같습니다.

### 4) 모델 권한 부여

👁️ **설명**

에이전트 identity에 모델 호출 권한은 자동으로 부여되지 않습니다. sandbox 안의 에이전트 코드는 instance identity로 토큰을 받아 Foundry 계정의 모델을 호출하므로, 계정 범위에 **Cognitive Services OpenAI User**를 할당합니다.

🟢 **실행**

```powershell
# 역할 할당 범위로 쓸 Foundry 계정 리소스 ID
$acctId = az cognitiveservices account show -g $rg -n $acct --query id -o tsv
# 에이전트 instance identity에 계정 범위로 모델 호출 역할을 할당
# principal-type을 지정해 새 identity의 Graph 조회 지연 문제를 피함
az role assignment create --assignee-object-id $v.instance_identity.principal_id `
  --assignee-principal-type ServicePrincipal `
  --role "Cognitive Services OpenAI User" --scope $acctId -o none
az role assignment list --assignee $v.instance_identity.principal_id --scope $acctId --query "[].roleDefinitionName" -o tsv
# 역할이 반영될 시간을 1분 확보
Start-Sleep 60
```

📋 **예상 출력**

```text
Cognitive Services OpenAI User
```

⚠️ **주의**

이 할당 없이 호출하면 모델 호출이 거부됩니다. 검증에서는 할당 후 60초를 기다린 뒤의 첫 호출이 바로 성공했습니다. 권한 반영이 늦으면 1\~2분 뒤 다시 호출합니다.

### 5) 멀티턴 호출

👁️ **설명**

에이전트의 Responses 엔드포인트(`{project}/agents/{agent}/endpoint/protocols/openai/responses`)를 호출합니다. 첫 호출에서 테스트 단어를 기억하라고 하고, 두 번째 호출에서 그 단어를 물어봅니다. 두 번째 호출에는 첫 응답의 `id`를 `previous_response_id`로, 세션 ID를 `agent_session_id`로 넣어 같은 대화·같은 sandbox를 이어 씁니다.

🟢 **실행**

```powershell
# 에이전트 Responses 엔드포인트
$respUrl = "$projEp/agents/$agent/endpoint/protocols/openai/responses?api-version=v1"
# 첫 번째 호출: 새 세션이 열리며 sandbox cold start 발생
$tmp = New-TemporaryFile
Set-Content $tmp (@{ input = 'Remember the test word ORCHID. Reply with a brief acknowledgment.' } | ConvertTo-Json)
$sw = [Diagnostics.Stopwatch]::StartNew()
$r1 = az rest --method post --url $respUrl --resource https://ai.azure.com --body "@$tmp" -o json | ConvertFrom-Json
"elapsed {0:n1}s" -f $sw.Elapsed.TotalSeconds
# 다음 호출과 7)에서 쓸 세션 ID, 응답 텍스트 확인
$sid = $r1.agent_session_id
$r1 | Select-Object id, status, agent_session_id | Format-List
$r1.output.content.text
```

📋 **예상 출력**

```text
elapsed 37.9s

id               : caresp_0a1474079cf68ad300GHwSWQiexqrLWRba1sFpNbZDuGtYlKUH
status           : completed
agent_session_id : 9e4ec64d1863447170dee505fde93d948d1ae974c3c16ff0359d6598443bcad

Acknowledged: ORCHID.
```

🟢 **실행**

```powershell
# 두 번째 호출: 직전 응답 ID와 세션 ID를 넣어 같은 대화·같은 sandbox를 이어 씀
Set-Content $tmp (@{
  input                = 'What test word did I ask you to remember?'
  previous_response_id = $r1.id
  agent_session_id     = $sid
} | ConvertTo-Json)
$sw.Restart()
$r2 = az rest --method post --url $respUrl --resource https://ai.azure.com --body "@$tmp" -o json | ConvertFrom-Json
"elapsed {0:n1}s" -f $sw.Elapsed.TotalSeconds
Remove-Item $tmp
$r2.agent_session_id -eq $sid
$r2.output.content.text
```

📋 **예상 출력**

```text
elapsed 4.3s
True
You asked me to remember the test word **ORCHID**.
```

- 두 번째 응답이 **ORCHID**를 정확히 기억했고, 세션 ID도 같습니다. 멀티턴 대화가 정상입니다.
- 첫 호출은 **cold start**로 약 38초가 걸렸습니다. 대부분은 AKS 클러스터에 새 Kata sandbox를 띄우는 시간입니다.
- 같은 세션의 두 번째 호출은 **warm** 상태라 약 4.3초가 걸렸습니다. `az rest`의 토큰 발급과 프로세스 시작 시간이 포함된 값입니다.

⚠️ **주의**

`$sid`(`<session-id>`)를 적어 두세요. 7)의 로그 조회에 씁니다. 시간 값은 이번 한 번의 관찰이며 성능 보장치가 아닙니다.

모델 답에 cp949에 없는 문자(예: em dash `—`)가 들어가면 `az rest`가 `WARNING: Unable to encode the output with cp949 encoding. Unsupported characters are discarded.`를 출력하고 그 문자를 빼고 보여 줍니다(2026-12-08 재검증에서 `Acknowledgedtest word noted: ORCHID.`). 표시 문제일 뿐 호출은 성공한 것입니다. 한글이나 특수 문자를 온전히 보려면 [05장 5)](05-build-agent-framework-agent.md#5-호출과-도구-호출-확인)처럼 `Invoke-RestMethod`로 호출합니다.

### 6) 세션 Pod 확인

👁️ **설명**

첫 호출 때 Foundry가 프로젝트 namespace에 세션용 sandbox Pod를 만들었습니다. `sbx-`로 시작하는 Pod가 방금 만든 세션의 sandbox입니다.

🟢 **실행**

```powershell
# 프로젝트 namespace의 Pod와 배치 노드를 조회해 sbx-* 세션 Pod 확인
kubectl get pods -n $projNs -o wide
```

📋 **예상 출력**

2026-12-07 실제 출력(발췌: 이전 세션의 `sbx-*` Pod와 `NOMINATED NODE`·`READINESS GATES` 열 생략)입니다. `AGE`는 실행 시점에 따라 다릅니다.

```text
NAME                                                              READY   STATUS    RESTARTS   AGE   IP             NODE
foundry-project-2b034aa4eae0651d06303585-6b14d7f51672-64ffkpsfj   1/1     Running   0          35m   10.244.1.220   aks-sandbox-<id>-vmss000000
sbx-9bbfb1927b474949ab6b1f88e2-b8cabcce5b2ee86810defa3f37fhfsdq   3/3     Running   0          25s   10.244.1.132   aks-sandbox-<id>-vmss000000
```

`sbx-*` Pod가 sandbox 노드에서 컨테이너 3개로 실행 중입니다. 이 Pod가 Kata VM 격리(RuntimeClass `kata-vm-isolation`)로 실행된다는 검증 결과는 [07장 1)](07-troubleshooting-cleanup.md#추가-검증-결과-2026-12-05)에 정리했습니다.

### 7) 세션 로그 스트림

👁️ **설명**

`GET {project}/agents/{agent}/sessions/{session-id}:logstream`은 세션의 플랫폼 로그와 에이전트 컨테이너 출력을 Server-Sent Events(`event: log` / `data: {json}`)로 흘려 줍니다. 스트림이 열린 채 유지되므로 `curl.exe --max-time 20`으로 20초만 받고, `data:` 줄의 JSON에서 메시지를 골라 봅니다.

🟢 **실행**

```powershell
# Foundry 데이터 평면 토큰 발급
$tok = az account get-access-token --resource https://ai.azure.com --query accessToken -o tsv
# 세션 로그 스트림을 20초 동안 수신(시간 초과로 끝나며 curl 종료 코드 28은 정상)
$log = curl.exe -sS -N --max-time 20 -H "Authorization: Bearer $tok" `
  "$projEp/agents/$agent/sessions/$($sid):logstream?api-version=v1"
# data: 줄의 JSON에서 sandbox 시작, 요청 처리, 모델 호출 메시지만 골라 출력
$log | Where-Object { $_ -like 'data:*' } | ForEach-Object { $_.Substring(6) | ConvertFrom-Json } |
  Where-Object { $_.message -match 'Operation=|starting on|Inbound POST|chat/completions' } |
  ForEach-Object { '{0}  {1}' -f $_.timestamp.ToString('HH:mm:ss'), $_.message }
```

📋 **예상 출력**

2026-12-07 실제 출력(발췌, 긴 줄은 줄임):

```text
curl: (28) Operation timed out after 20009 milliseconds with 28317 bytes received
14:30:48  Operation=WorkloadGate Outcome=Waiting
14:30:52  Operation=WorkloadExec Outcome=Starting
14:30:57  2026-12-07 05:30:56,596 INFO azure.ai.agentserver: AgentServerHost starting on 0.0.0.0:8088
14:30:57  2026-12-07 05:30:56,930 INFO azure.ai.agentserver: Inbound POST /responses started (x-request-id: <guid>, ...)
14:31:01  2026-12-07 05:31:01,219 INFO httpx2: HTTP Request: POST https://cog-byoaks-<suffix>.services.ai.azure.com/openai/v1/chat/completions "HTTP/1.1 200 OK"
14:31:02  2026-12-07 05:31:01,955 INFO azure.ai.agentserver: Inbound POST /responses completed with status 200 in 5025.1ms (...)
14:31:16  2026-12-07 05:31:16,926 INFO azure.ai.agentserver: Inbound POST /responses started (x-request-id: <guid>, ...)
14:31:18  2026-12-07 05:31:18,106 INFO httpx2: HTTP Request: POST https://cog-byoaks-<suffix>.services.ai.azure.com/openai/v1/chat/completions "HTTP/1.1 200 OK"
14:31:18  2026-12-07 05:31:18,560 INFO azure.ai.agentserver: Inbound POST /responses completed with status 200 in 1633.7ms (...)
```

- `WorkloadGate` → `WorkloadExec` → `AgentServerHost starting`이 cold start 동안 sandbox가 준비되는 과정입니다.
- 에이전트 서버는 instance identity(`ManagedIdentityCredential`)로 토큰을 받아 Foundry 계정의 `chat/completions`를 호출해 **200**을 받았습니다. 4)의 역할 할당이 동작한다는 뜻입니다.
- 두 호출이 같은 sandbox에서 처리되었습니다. 두 번째 호출은 sandbox 준비 없이 바로 처리되어 1.6초 만에 끝났습니다.

⚠️ **주의**

로그 시간 앞부분은 로컬 시간대(KST), 메시지 안의 시간은 UTC입니다. 전체 로그에는 `This is an experimental class` 경고와 `ModuleNotFoundError: No module named 'agents'` traceback도 보이는데, 샘플이 쓰지 않는 선택적 계측 모듈이라 호출 결과에는 영향이 없습니다.

### 8) 06장용 azd 환경 구성

👁️ **설명**

06장은 `azd deploy`(egress 정책을 붙인 새 버전 배포)와 `azd ai agent invoke --new-session`(새 세션 생성)을 씁니다. `azd`는 `azd provision`이 만든 환경 값을 읽어 동작하므로, 03\~04장에서 직접 만든 리소스 정보를 `azd` 환경에 넣어 줍니다. 이렇게 하면 `azd provision` 없이도 샘플의 `azd` 명령을 그대로 쓸 수 있습니다.

| 환경 변수 | 값 |
| --- | --- |
| `AZURE_RESOURCE_GROUP`, `AZURE_TENANT_ID`, `AKS_RESOURCE_ID` | 리소스 그룹, 테넌트, 클러스터 ID |
| `AZURE_AI_ACCOUNT_NAME`, `AZURE_AI_PROJECT_NAME`, `AZURE_AI_PROJECT_ID` | Foundry 계정·프로젝트 |
| `FOUNDRY_PROJECT_ENDPOINT`, `AZURE_AI_PROJECT_ENDPOINT` | 프로젝트 엔드포인트(`$projEp`) |
| `AZURE_OPENAI_ENDPOINT`, `AZURE_AI_MODEL_DEPLOYMENT_NAME` | 모델 엔드포인트와 배포 이름 |
| `AZURE_CONTAINER_REGISTRY_ENDPOINT` | `azd deploy`가 이미지를 올릴 ACR |
| `AGENT_<서비스 이름>_NAME`, `_VERSION`, `_RESPONSES_ENDPOINT`, `_PROTOCOL_ENDPOINTS_VERSION` | `azd ai agent`가 호출할 에이전트 |

🟢 **실행**

```powershell
# azd의 BYO AKS 에이전트 preview 기능 활성화(06장의 azd deploy·invoke에도 필요, 새 창에서는 다시 설정)
$env:AZD_ALPHA_ENABLE_AGENTS_BYO_AKS = 'true'
# azure.yaml이 있는 샘플 폴더에서 azd 환경 생성(대화형 입력 없이)
Set-Location "$repo\work\sample"
azd env new "byoaks-$suffix" --subscription $sub --location $loc --no-prompt
# 03장에서 만든 리소스 정보를 azd 환경에 저장
azd env set AZURE_RESOURCE_GROUP              $rg
azd env set AZURE_TENANT_ID                   (az account show --query tenantId -o tsv)
azd env set AKS_RESOURCE_ID                   (az aks show -g $rg -n $aks --query id -o tsv)
azd env set AZURE_AI_ACCOUNT_NAME             $acct
azd env set AZURE_AI_PROJECT_NAME             $proj
azd env set AZURE_AI_PROJECT_ID               (az cognitiveservices account project show -g $rg -n $acct --project-name $proj --query id -o tsv)
azd env set FOUNDRY_PROJECT_ENDPOINT          $projEp
azd env set AZURE_AI_PROJECT_ENDPOINT         $projEp
azd env set AZURE_OPENAI_ENDPOINT             "https://$acct.openai.azure.com/"
azd env set AZURE_AI_MODEL_DEPLOYMENT_NAME    $model
azd env set AZURE_CONTAINER_REGISTRY_ENDPOINT "$acr.azurecr.io"
# 이 모듈에서 만든 에이전트 정보(서비스 이름을 대문자·밑줄로 바꾼 접두사)
$pfx = 'AGENT_AGENT_FRAMEWORK_AGENT_BASIC_RESPONSES_BYOAKS'
azd env set "$($pfx)_NAME"                       $agent
azd env set "$($pfx)_VERSION"                    $v.version
azd env set "$($pfx)_RESPONSES_ENDPOINT"         "$projEp/agents/$agent/endpoint/protocols/openai/responses?api-version=v1"
azd env set "$($pfx)_PROTOCOL_ENDPOINTS_VERSION" 1
# azd가 2)의 에이전트 버전을 찾는지 확인
(azd ai agent show --output json | ConvertFrom-Json) | Select-Object id, status
```

📋 **예상 출력**

```text
New environment 'byoaks-<suffix>' was set as default
```

- 마지막 줄에는 2)에서 만든 버전의 `id`(`agent-framework-agent-basic-responses-byoaks:1`)와 `status`(`active`)가 보입니다. `azd`가 환경 값만으로 이 에이전트를 찾았다는 뜻입니다.

🟢 **실행**

`azd`로 새 세션을 열어 호출되는지 확인합니다.

```powershell
# 새 세션으로 호출(06장에서 정책을 바꿀 때마다 같은 방식으로 새 세션을 만듦)
azd ai agent invoke --new-session "Reply with exactly: AZD-INVOKE-OK"
```

📋 **예상 출력**

```text
Agent:        agent-framework-agent-basic-responses-byoaks (remote)
Message:      "Reply with exactly: AZD-INVOKE-OK"
Session:      (new -- server will assign)
Conversation: conv_09511e97eef17a9200d7PczopVKYvGJe7afA94ybw0yJJcYPBM

Session:      512548803e53e536d96dc6791998e91347718df4426f05b92df6ec1bbf01364 (assigned by server)
Trace ID:     8f35948d9ea655b4299c22a54c99ad33
Response:     caresp_09511e97eef17a9200vzCWvwaXJijB9N7OXUy1vUiUyaaG9KHL
[agent-framework-agent-basic-responses-byoaks] AZD-INVOKE-OK

Client elapsed: 12.238s
Platform latency (cold): response headers 9822 ms
  preprocess 142 ms | infra 9263 ms | readiness 15 ms | container 402 ms
```

`azd ai agent invoke`는 cold/warm 여부와 지연 구성(`infra`는 sandbox 준비 시간, `container`는 에이전트 처리 시간)을 함께 보여 줍니다.

⚠️ **주의**

- 환경 값이 빠지면 `azd`가 다음과 같이 실패합니다. `_NAME`이 없으면 `agent name could not be resolved`, `_RESPONSES_ENDPOINT`가 없으면 `could not determine an invocable protocol`, `_PROTOCOL_ENDPOINTS_VERSION`이 없으면 `created by an older extension version`입니다.
- 검증에서는 이 환경으로 `azd deploy agent-framework-agent-basic-responses-byoaks --no-prompt`도 성공했습니다(2분 15초, 버전 2 생성). `azd deploy`는 새 버전을 만들고 `_VERSION`을 갱신합니다.
- `azd provision`은 실행하지 마세요. 이 환경에는 `azd`가 만들 리소스 정보가 없어서 새 리소스를 추가로 만들 수 있습니다.

## 완료 체크포인트

| 항목 | 결과 | 걸린 시간 |
| --- | --- | --- |
| `az acr build` (원격 빌드) | 성공 | 1분 11초 |
| 에이전트 버전 생성 → `active` | 성공 | 42초 + 3초 |
| 모델 권한(`Cognitive Services OpenAI User`) | 성공 | 할당 60초 뒤 첫 호출 성공 |
| 멀티턴 호출 (ORCHID) | 성공 | cold 37.9초 / warm 4.3초 |
| 세션 로그 스트림 | 성공 | |
| `azd` 환경 구성과 `azd ai agent invoke` | 성공 | cold 12.2초 |

- 에이전트 버전 1의 `status`가 `active`다.
- 두 번째 호출 응답에 **ORCHID**가 들어 있다.
- 프로젝트 namespace에 `sbx-*` Pod가 `Running`이다.
- `$sid`(`<session-id>`)를 적어 두었다.
- `azd ai agent show`가 버전 1을 `active`로 보여 준다.

## 트러블슈팅

| 증상 | 확인 명령 | 조치 |
| --- | --- | --- |
| `az rest`가 `403` | `az role assignment list --assignee $me --scope $acctId -o table` | 03장 8)의 `Foundry User`를 확인하고 1\~2분 뒤 다시 시도합니다 |
| `az rest`가 `Can't derive appropriate Azure AD resource` | 명령의 `--resource` | 데이터 평면 호출에는 `--resource https://ai.azure.com`을 붙입니다 |
| 버전이 `failed`가 된다 | `az rest --method get --url "$verUrl/$($v.version)?api-version=v1" --resource https://ai.azure.com` | 응답의 오류 메시지를 확인합니다. 이미지 경로 오타, ACR `AcrPull` 누락(03장 7))이 흔한 원인입니다 |
| 호출이 모델 권한 오류로 실패한다 | `az role assignment list --assignee $v.instance_identity.principal_id --all -o table` | 4)의 `Cognitive Services OpenAI User` 할당을 확인하고 1\~2분 뒤 다시 호출합니다 |
| 첫 호출이 30초 이상 걸린다 | 7)의 `WorkloadGate`·`WorkloadExec` 시간 | 정상입니다. 새 Kata sandbox를 띄우는 시간이 대부분입니다 |
| `curl`이 `(28) Operation timed out`으로 끝난다 | 없음 | 정상입니다. 로그 스트림은 열린 채 유지되므로 `--max-time`으로 끊습니다 |
| `azd ai agent ...`가 `agent name could not be resolved` 등으로 실패한다 | `azd env get-values` | 8)의 환경 변수, 특히 `AGENT_..._NAME`, `_RESPONSES_ENDPOINT`, `_PROTOCOL_ENDPOINTS_VERSION`을 확인합니다 |
| 출력 일부가 보이지 않는다 | `azd ai agent invoke ... *> invoke.log` | `\| Select-Object -First N`으로 자르면 azd 출력이 끊깁니다. 파일로 저장한 뒤 확인합니다 |

이전 모듈: [03. Foundry 프로비저닝](./03-provision-foundry.md) · 다음 모듈: [05. Microsoft Agent Framework로 나만의 에이전트 만들기](./05-build-agent-framework-agent.md)
