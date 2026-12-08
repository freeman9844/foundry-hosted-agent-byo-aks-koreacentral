# 05. Microsoft Agent Framework로 나만의 에이전트 만들기 — 도구 1개, 빌드, 배포, 호출

> 04장은 공식 샘플을 그대로 배포했습니다. 이 모듈에서는 **Microsoft Agent Framework**로 함수 도구 하나(서울 현재 시각)를 가진 아주 작은 에이전트를 직접 작성하고, 04장과 같은 순서(`az acr build` → 버전 생성 → 모델 권한 → 호출)로 같은 BYO AKS 클러스터에 배포합니다. 마지막으로 응답과 세션 로그에서 모델이 도구를 호출한 흔적을 확인합니다.
>
> 공식 문서: [Deploy agents built with agent frameworks](https://learn.microsoft.com/en-us/azure/foundry/agents/how-to/framework-hosted-agents) · 참고 샘플: [foundry-samples `02-tools`](https://github.com/microsoft-foundry/foundry-samples/tree/main/samples/python/hosted-agents/agent-framework/responses/02-tools)


## 목표

이 모듈을 완료하면 다음을 할 수 있습니다.

- `Agent`, `@tool`, `ResponsesHostServer`로 Responses 프로토콜을 제공하는 최소 hosted agent 코드를 작성할 수 있습니다.
- BYO AKS에 필요한 것은 컨테이너 이미지뿐이며, 04장의 버전 생성·권한 절차를 그대로 재사용한다는 점을 설명할 수 있습니다.
- 응답의 `function_call`·`function_call_output` 항목과 세션 로그의 모델 호출 횟수로 도구가 실제로 호출됐는지 확인할 수 있습니다.

## 예상 소요 시간

15분 (이미지 빌드 약 1분 15초 포함)

## 시작 전 상태

- [04. 에이전트 배포와 호출](04-deploy-invoke-agent.md)의 완료 체크포인트를 모두 통과했다.
- 03장 1)의 변수와 `$projEp`, `$projNs`가 이 셸에 있다. 새 창이면 0.을 실행한다.
- 이 저장소의 `samples\seoul-time-agent` 폴더가 있다(저장소에 포함).


## 태그 범례

| 태그 | 의미 |
|------|------|
| 🟢 **실행** | 직접 입력하거나 수행하는 단계 |
| 👁️ **설명** | 왜 이 단계를 하는지 이해하기 위한 읽기 전용 안내 |
| 📋 **예상 출력** | 2026-12-07 검증 때 실제로 나온 출력(가림 처리)이며, 결과를 비교하는 기준 |
| ⚠️ **주의** | 비용, 순서, 권한, 해석 제한 안내 |


## 진행 순서

1. 샘플 에이전트 코드를 살펴봅니다.
2. `az acr build`로 이미지를 빌드합니다.
3. 에이전트 버전을 만들고 `active`를 확인합니다.
4. instance identity에 모델 호출 권한을 줍니다.
5. 호출해서 도구 호출과 멀티턴을 확인합니다.
6. 세션 로그에서 도구 루프를 확인합니다.

## 0. 새 셸에서 상태 복구 (선택)

<details>
<summary>새 PowerShell 창에서 다시 시작할 때 실행할 명령 보기</summary>

👁️ **설명**

같은 창을 계속 쓰면 건너뜁니다. 새 창에서는 `$repo`, kubeconfig 경로, 03장 변수, 이 모듈의 에이전트·호출 변수를 다시 설정합니다.

🟢 **실행**

```powershell
# 저장소 루트로 이동하고 경로를 $repo에 저장
Set-Location <이 저장소를 클론한 경로>
$repo = (Get-Location).Path
# kubectl이 02에서 받은 kubeconfig 파일을 쓰도록 지정
$env:KUBECONFIG = "$repo\.azure\kubeconfig"
# 02장 2)에서 저장한 접미사로 03장 변수 복구
$suffix = Get-Content "$repo\.azure\suffix.txt"
$rg     = "rg-foundry-byoaks-krc-$suffix"
$acct   = "cog-byoaks-$suffix"
$proj   = 'byoaks-krc'
$acr    = "crbyoaks$suffix"
$model  = 'gpt-oss-120b'
$projEp = "https://$acct.services.ai.azure.com/api/projects/$proj"
$projNs = kubectl get ns -l foundry.ai/hosted-agent-project=true -o jsonpath='{.items[0].metadata.name}'
# 이 모듈의 에이전트 이름과 버전 API 주소
$agent  = 'seoul-time-agent'
$verUrl = "$projEp/agents/$agent/versions"
$acctId = az cognitiveservices account show -g $rg -n $acct --query id -o tsv
# 3)까지 진행했다면 가장 최근 버전 정보를 다시 조회해 $v에 저장
$v = (az rest --method get --url "$($verUrl)?api-version=v1" --resource https://ai.azure.com -o json | ConvertFrom-Json).data |
  Sort-Object { [int]$_.version } | Select-Object -Last 1
# 5)·6)에서 쓰는 Responses 주소, 토큰(약 1시간 유효), 호출 공통 인수
$respUrl = "$projEp/agents/$agent/endpoint/protocols/openai/responses?api-version=v1"
$tok = az account get-access-token --resource https://ai.azure.com --query accessToken -o tsv
$irm = @{ Method = 'Post'; Uri = $respUrl; Headers = @{ Authorization = "Bearer $tok" }; ContentType = 'application/json; charset=utf-8' }
# 6)만 다시 볼 때는 5)에서 출력된 세션 ID를 직접 넣음
# $sid = '<session-id>'
$projNs
```

📋 **예상 출력**

- 프로젝트 namespace 이름(`foundry-byoaks-krc-<id>`)이 출력됩니다.

</details>

### 1) 샘플 에이전트 코드 살펴보기

👁️ **설명**

`samples\seoul-time-agent`에는 파일 3개만 있습니다. 에이전트 코드(`main.py`), 고정 버전 패키지 목록(`requirements.txt`), 이미지 정의(`Dockerfile`)입니다.

🟢 **실행**

```powershell
# 샘플 폴더의 파일 목록 확인
Get-ChildItem "$repo\samples\seoul-time-agent" -Name
```

📋 **예상 출력**

```text
Dockerfile
main.py
requirements.txt
```

👁️ **설명**

`main.py`의 핵심은 세 부분입니다.

```python
KST = timezone(timedelta(hours=9), "KST")


@tool(approval_mode="never_require")
def get_seoul_time() -> str:
    """Return the current date and time in Seoul, Korea (KST, UTC+9)."""
    return datetime.now(KST).strftime("%Y-%m-%d %H:%M:%S KST")


def main() -> None:
    # The platform injects FOUNDRY_PROJECT_ENDPOINT; the model endpoint is the account root + /openai/v1/.
    project_endpoint = os.environ["FOUNDRY_PROJECT_ENDPOINT"]
    account_endpoint = project_endpoint.split("/api/projects/")[0]
    credential = DefaultAzureCredential()

    async def token_provider() -> str:
        token = await credential.get_token("https://cognitiveservices.azure.com/.default")
        return token.token

    client = OpenAIChatCompletionClient(
        model=os.environ["AZURE_AI_MODEL_DEPLOYMENT_NAME"],
        base_url=f"{account_endpoint}/openai/v1/",
        api_key=token_provider,
    )

    agent = Agent(
        client=client,
        instructions=(
            "You are a brief assistant. When the user asks about the current date or time "
            "in Seoul or Korea, call get_seoul_time and answer with its result."
        ),
        tools=[get_seoul_time],
    )

    ResponsesHostServer(agent).run()
```

| 부분 | 역할 |
| --- | --- |
| `@tool(approval_mode="never_require")` | 일반 Python 함수를 모델이 부를 수 있는 도구로 등록합니다. 함수 이름·docstring·타입 힌트가 도구 설명이 됩니다. hosted 환경에는 사람이 승인할 화면이 없으므로 승인 없이 실행하게 합니다 |
| `OpenAIChatCompletionClient` | `gpt-oss-120b`는 Chat Completions로 호출합니다. 모델 주소는 플랫폼이 넣어 주는 `FOUNDRY_PROJECT_ENDPOINT`에서 계정 주소만 떼어 `/openai/v1/`을 붙입니다. 토큰은 `DefaultAzureCredential`이 sandbox 안의 instance identity로 받습니다 |
| `Agent(..., tools=[...])` | 지시문과 도구를 묶은 에이전트입니다. 모델이 도구 호출을 요청하면 Agent Framework가 함수를 실행하고 결과를 다시 모델에 넘기는 루프를 대신 돌립니다 |
| `ResponsesHostServer(agent).run()` | 에이전트를 포트 `8088`의 Responses 프로토콜 서버로 띄웁니다. 대화 기록 저장, 세션, 텔레메트리 연결은 이 호스팅 계층이 처리합니다 |

04장 샘플(`work\sample\src\...\main.py`)도 같은 Agent Framework를 씁니다. 차이는 모델 이름에 따라 `FoundryChatClient`와 `OpenAIChatCompletionClient`를 고르는 분기, `.env` 로딩, 요청 옵션 필터 같은 범용 처리가 있다는 점입니다. 이 모듈은 그런 처리를 빼고 도구 하나만 더한 최소 형태입니다.

`requirements.txt`와 `Dockerfile`은 다음과 같습니다. 패키지 버전은 04장 샘플의 `uv.lock`과 같은 버전으로 고정했습니다.

```text
agent-framework-core==1.21.0
agent-framework-openai==1.15.0
agent-framework-foundry-hosting==1.0.0b261002
azure-ai-agentserver-core==2.2.0
azure-ai-agentserver-responses==2.3.0
azure-ai-agentserver-invocations==1.2.0
azure-identity==1.26.0
```

```dockerfile
FROM python:3.13-slim

ENV PYTHONNOUSERSITE=1 \
    PYTHONUNBUFFERED=1

WORKDIR /app
COPY requirements.txt .
RUN pip install --no-cache-dir -r requirements.txt

COPY main.py .

EXPOSE 8088
CMD ["python", "main.py"]
```

⚠️ **주의**

- BYO AKS hosted agent는 컨테이너 이미지로만 배포합니다. 그래서 언어나 프레임워크와 상관없이 포트 `8088`에서 Responses(또는 Invocations) 프로토콜을 제공하는 이미지만 있으면 됩니다.
- `azure-ai-agentserver-*`는 preview 패키지라 버전을 고정하지 않으면 빌드할 때마다 다른 버전이 설치될 수 있습니다.

### 2) 이미지 빌드 (`az acr build`)

👁️ **설명**

04장 1)과 같은 방법으로 샘플 폴더를 ACR에 올려 원격 빌드합니다. 로컬에 Docker가 없어도 됩니다.

🟢 **실행**

```powershell
# 이 모듈의 에이전트 이름과 버전 API 주소를 변수에 저장
$agent  = 'seoul-time-agent'
$verUrl = "$projEp/agents/$agent/versions"
# 샘플 폴더를 ACR로 올려 원격 빌드하고 <agent>:v1 태그로 저장(약 1분)
az acr build -r $acr -t "$($agent):v1" "$repo\samples\$agent" --no-logs -o none
# 저장된 태그와 빌드 실행 결과 확인
az acr repository show-tags -n $acr --repository $agent -o tsv
az acr task list-runs -r $acr --top 1 -o table
```

📋 **예상 출력**

```text
WARNING: Packing source code into tar to upload...
WARNING: Uploading archived source code from '<temp>\build_archive_<id>.tar.gz'...
WARNING: Sending context (1.433 KiB) to registry: crbyoaks<suffix>...
WARNING: Queued a build with ID: de4
WARNING: Waiting for an agent...
v1
RUN ID    TASK    PLATFORM    STATUS     TRIGGER    STARTED               DURATION
--------  ------  ----------  ---------  ---------  --------------------  ----------
de4               linux       Succeeded  Manual     2026-12-07T09:04:16Z  00:00:49
```

명령 전체에 **1분 14초**, 그중 ACR의 빌드 실행에 49초가 걸렸습니다. 업로드한 내용은 파일 3개라 1.4 KiB뿐입니다. 빌드 ID(`de4`)와 시각은 실행할 때마다 다릅니다.

### 3) 에이전트 버전 생성과 활성화

👁️ **설명**

04장 2)·3)과 같은 API로 버전을 만듭니다. 바뀌는 것은 이미지와 설명뿐입니다. 모델 배포 이름(`AZURE_AI_MODEL_DEPLOYMENT_NAME`)은 코드가 읽으므로 환경 변수로 넣고, `FOUNDRY_PROJECT_ENDPOINT`는 플랫폼이 넣어 줍니다.

🟢 **실행**

```powershell
# 에이전트 버전 정의 작성(04장과 같은 형식, 이미지만 다름)
$def = @{
  description = 'Seoul time tool agent (Microsoft Agent Framework)'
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
# 에이전트와 버전 1 생성
$v = az rest --method post --url "$($verUrl)?api-version=v1" --resource https://ai.azure.com `
  --body "@$tmp" -o json | ConvertFrom-Json
Remove-Item $tmp
$v | Select-Object id, version, status | Format-List
# 5초 간격으로 active가 될 때까지 대기(최대 5분)
foreach ($i in 1..60) {
  Start-Sleep 5
  $v = az rest --method get --url "$verUrl/$($v.version)?api-version=v1" --resource https://ai.azure.com -o json | ConvertFrom-Json
  "{0}  {1}" -f (Get-Date -Format HH:mm:ss), $v.status
  if ($v.status -in 'active', 'failed') { break }
}
# 클러스터에 이 버전의 sandbox 템플릿이 생겼는지 확인
kubectl get sandboxtemplates -n $projNs
```

📋 **예상 출력**

2026-12-07 실제 출력(`IMAGE` 열의 긴 이미지 경로 일부 생략)입니다.

```text
id      : seoul-time-agent:1
version : 1
status  : creating

<HH:mm:ss>  active
NAME                                                        IMAGE                                                                      AGE
tpl-agent-framework-ag-1-6386e0c793c9da132ce87cbe3c57c333   crbyoaks<suffix>.azurecr.io/agent-framework-agent-basic-responses-byoaks:v1    128m
tpl-agent-framework-ag-2-8ee99202ff9a77ef421d542630174648   crbyoaks<suffix>.azurecr.io/agent-framework-agent-basic-responses-byoaks/...   59m
tpl-seoul-time-agent-1-d4b9a3925e801257d8942f06f0ac9f27     crbyoaks<suffix>.azurecr.io/seoul-time-agent:v1                                24s
```

- 버전 생성 응답까지 **18초**, 첫 상태 조회(5초 뒤)에서 바로 `active`였습니다. 시각과 `AGE`는 실행 시점에 따라 다릅니다.
- 같은 프로젝트 namespace에 04장 에이전트의 템플릿과 이 모듈의 `tpl-seoul-time-agent-1-*`가 함께 있습니다. 에이전트가 여러 개여도 같은 클러스터·같은 namespace를 나눠 씁니다. 템플릿 개수와 `AGE`는 진행 이력에 따라 다릅니다.

### 4) 모델 권한 부여

👁️ **설명**

새 에이전트는 새 instance identity를 받습니다. 04장의 에이전트에 준 권한은 이 에이전트에 적용되지 않으므로, 계정 범위의 **Cognitive Services OpenAI User**를 다시 할당합니다.

🟢 **실행**

```powershell
# 역할 할당 범위로 쓸 Foundry 계정 리소스 ID
$acctId = az cognitiveservices account show -g $rg -n $acct --query id -o tsv
# 이 에이전트의 instance identity에 모델 호출 역할 할당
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

### 5) 호출과 도구 호출 확인

👁️ **설명**

이번에는 한국어로 묻습니다. `az rest`는 Windows에서 응답을 콘솔 코드 페이지(cp949)로 출력하는데, 모델 응답에 cp949에 없는 문자(예: `gpt-oss`가 날짜에 쓰는 non-breaking hyphen `‑`)가 있으면 `Unable to encode the output with cp949 encoding` 경고와 함께 한글이 사라집니다. 그래서 이 단계는 토큰만 `az`로 받고 호출은 PowerShell의 `Invoke-RestMethod`로 합니다.

첫 호출은 "지금 서울 시간"을 묻고, 두 번째 호출은 같은 세션에서 "3시간 뒤"를 묻습니다. 두 번째 질문은 시간을 다시 조회할 필요 없이 앞 대화의 결과로 답할 수 있습니다.

🟢 **실행**

```powershell
# 에이전트 Responses 엔드포인트와 Foundry 데이터 평면 토큰
$respUrl = "$projEp/agents/$agent/endpoint/protocols/openai/responses?api-version=v1"
$tok = az account get-access-token --resource https://ai.azure.com --query accessToken -o tsv
$irm = @{ Method = 'Post'; Uri = $respUrl; Headers = @{ Authorization = "Bearer $tok" }; ContentType = 'application/json; charset=utf-8' }
# 첫 번째 호출: 새 세션(cold start)
$body = @{ input = '지금 서울 시간이 몇 시야?' } | ConvertTo-Json
$sw = [Diagnostics.Stopwatch]::StartNew()
$r1 = Invoke-RestMethod @irm -Body ([Text.Encoding]::UTF8.GetBytes($body))
"elapsed {0:n1}s" -f $sw.Elapsed.TotalSeconds
$sid = $r1.agent_session_id
# 응답 output 항목의 종류: 도구 호출 → 도구 결과 → 최종 메시지
$r1.output | Select-Object type, name, output | Format-Table
$r1.output.content.text
```

📋 **예상 출력**

```text
elapsed 12.9s

type                 name           output
----                 ----           ------
function_call        get_seoul_time
function_call_output                2026-12-07 18:10:28 KST
message

현재 서울 시간은 **2026‑12‑07 18:10:28 KST** 입니다.
```

- `output`에 항목이 3개 있습니다. 모델이 `get_seoul_time` 도구를 요청했고(`function_call`), 컨테이너가 함수를 실행한 결과(`function_call_output`)를 받아 최종 답(`message`)을 만들었습니다.
- 답의 시각이 도구가 돌려준 값과 같습니다. 모델이 시간을 추측하지 않고 도구 결과를 썼다는 뜻입니다.

🟢 **실행**

```powershell
# 두 번째 호출: 직전 응답 ID와 세션 ID로 같은 대화를 이어 감
$body = @{ input = '그럼 3시간 뒤에는 몇 시야?'; previous_response_id = $r1.id; agent_session_id = $sid } | ConvertTo-Json
$sw.Restart()
$r2 = Invoke-RestMethod @irm -Body ([Text.Encoding]::UTF8.GetBytes($body))
"elapsed {0:n1}s" -f $sw.Elapsed.TotalSeconds
$r2.agent_session_id -eq $sid
$r2.output | Select-Object type, name, output | Format-Table
$r2.output.content.text
```

📋 **예상 출력**

```text
elapsed 3.2s
True

type    name output
----    ---- ------
message

3시간을 더하면 **2026‑12‑07 21:10:28 KST** 가 됩니다.
```

- 이번 `output`에는 `message`만 있습니다. 모델이 앞 대화의 도구 결과를 기억해 계산했고, 도구는 다시 호출하지 않았습니다.
- 첫 호출 12.9초는 새 sandbox를 띄우는 cold start, 두 번째 3.2초는 같은 sandbox를 쓰는 warm 호출입니다. 검증에서 이 에이전트의 새 세션 호출은 12.9\~22초가 걸렸습니다. 한 번의 관찰이며 성능 보장치가 아닙니다.

⚠️ **주의**

시각은 실행 시점에 따라 다릅니다. 모델이 도구를 부르지 않고 바로 답하면 `output`에 `message`만 나옵니다. 그럴 때는 질문에 "서울" 또는 "Korea"를 넣었는지 확인합니다. 지시문이 그 경우에 도구를 쓰라고 안내합니다.

### 6) 세션 로그에서 도구 루프 확인

👁️ **설명**

04장 7)과 같은 세션 로그 스트림으로, 컨테이너가 요청 하나를 처리하는 동안 모델을 몇 번 호출했는지 봅니다. 도구를 쓰는 요청은 모델 호출이 두 번(도구 선택, 도구 결과를 반영한 최종 답) 일어납니다.

🟢 **실행**

```powershell
# 세션 로그 스트림을 20초 동안 수신(curl 종료 코드 28은 정상)
$log = curl.exe -sS -N --max-time 20 -H "Authorization: Bearer $tok" `
  "$projEp/agents/$agent/sessions/$($sid):logstream?api-version=v1"
# sandbox 시작, 요청 처리, 모델 호출 메시지만 골라 출력
$log | Where-Object { $_ -like 'data:*' } | ForEach-Object { $_.Substring(6) | ConvertFrom-Json } |
  Where-Object { $_.message -match 'Operation=|starting on|Inbound POST|chat/completions' } |
  ForEach-Object { '{0}  {1}' -f $_.timestamp.ToString('HH:mm:ss'), $_.message }
```

📋 **예상 출력**

2026-12-07 실제 출력(발췌, 긴 줄은 줄임):

```text
curl: (28) Operation timed out after 20017 milliseconds with 30648 bytes received
18:10:20  Operation=WorkloadGate Outcome=Waiting
18:10:21  Operation=WorkloadExec Outcome=Starting
18:10:26  2026-12-07 09:10:25,701 INFO azure.ai.agentserver: AgentServerHost starting on 0.0.0.0:8088
18:10:27  2026-12-07 09:10:26,435 INFO azure.ai.agentserver: Inbound POST /responses started (x-request-id: <guid>, ...)
18:10:28  2026-12-07 09:10:27,886 INFO httpx2: HTTP Request: POST https://cog-byoaks-<suffix>.services.ai.azure.com/openai/v1/chat/completions "HTTP/1.1 200 OK"
18:10:29  2026-12-07 09:10:28,984 INFO httpx2: HTTP Request: POST https://cog-byoaks-<suffix>.services.ai.azure.com/openai/v1/chat/completions "HTTP/1.1 200 OK"
18:10:30  2026-12-07 09:10:29,499 INFO azure.ai.agentserver: Inbound POST /responses completed with status 200 in 3063.9ms (...)
18:10:31  2026-12-07 09:10:30,524 INFO azure.ai.agentserver: Inbound POST /responses started (x-request-id: <guid>, ...)
18:10:32  2026-12-07 09:10:32,225 INFO httpx2: HTTP Request: POST https://cog-byoaks-<suffix>.services.ai.azure.com/openai/v1/chat/completions "HTTP/1.1 200 OK"
18:10:33  2026-12-07 09:10:32,895 INFO azure.ai.agentserver: Inbound POST /responses completed with status 200 in 2371.1ms (...)
```

- 첫 요청(도구 사용)에서는 `chat/completions`가 **2번**, 두 번째 요청(도구 없음)에서는 **1번** 호출됐습니다. 5)의 `output` 항목과 일치합니다.
- 도구 함수는 컨테이너 안에서 실행되므로 별도 네트워크 호출이 없습니다. 도구가 외부 API를 부른다면 그 호스트가 06장의 egress 정책 대상이 됩니다.

⚠️ **주의**

전체 로그(필터 없이 본 `$log`)에는 다음 두 메시지가 보일 수 있습니다. 둘 다 호출 결과에는 영향이 없습니다.

- **`ModuleNotFoundError: No module named 'agents'` traceback (매번 나옴, 무시해도 됨)**: `azure-ai-agentserver-core`가 함께 설치하는 `microsoft-opentelemetry`가 OpenAI Agents SDK(`agents` 모듈)용 계측도 시도하는데, 이 샘플은 그 SDK를 쓰지 않으므로 건너뛰면서 WARNING과 traceback을 남깁니다. Agent Framework 계측은 그대로 동작합니다. 04장 샘플에서도 시작할 때마다 한 번 나옵니다.
- **`foundry-p-<id>-otlp.foundry-system.svc.cluster.local:4318` 연결 거부(`Connection refused`, 가끔 나옴)**: 컨테이너의 OpenTelemetry exporter가 텔레메트리 수집기(`foundry-system`의 `foundry-user-telemetry` DaemonSet)에 연결하지 못했다는 뜻입니다. 2026-12-08 재검증에서는 클러스터에서 아무 작업을 하지 않아도 AKS 확장 관리자가 **약 10분마다** `foundry-hosted-agents` Helm 릴리스를 같은 버전으로 다시 적용했습니다. 그때마다 수집기 Pod가 두 번 재시작되어 **20\~30초 동안** 수집기 엔드포인트가 비었습니다. 이 구간과 겹친 세션에만 경고가 나오며, 같은 날 04장·05장 호출에서는 0건이었습니다. 겹친 구간의 trace·log 배치는 재시도 후 버려질 수 있습니다(`Failed to export logs batch`). App Insights에 그 시점 기록이 없으면 1\~2분 뒤 다시 호출해 확인합니다.

## 완료 체크포인트

| 항목 | 결과 | 걸린 시간 |
| --- | --- | --- |
| `az acr build` (파일 3개) | 성공 | 1분 14초 |
| 에이전트 버전 생성 → `active` | 성공 | 18초 + 8초 |
| 모델 권한(`Cognitive Services OpenAI User`) | 성공 | 할당 60초 뒤 첫 호출 성공 |
| 도구 호출 (`get_seoul_time`) | 성공 | cold 12.9초 |
| 멀티턴 (3시간 뒤) | 성공 | warm 3.2초 |

- `seoul-time-agent` 버전 1의 `status`가 `active`다.
- 첫 응답 `output`에 `function_call`(`get_seoul_time`)과 `function_call_output`이 있다.
- 두 번째 응답이 첫 응답의 시각에 3시간을 더한 값을 답한다.
- 다음 06장은 다시 04장의 에이전트(`agent-framework-agent-basic-responses-byoaks`)를 사용한다.

## 트러블슈팅

| 증상 | 확인 명령 | 조치 |
| --- | --- | --- |
| 빌드는 됐는데 버전이 `failed`가 된다 | `az rest --method get --url "$verUrl/$($v.version)?api-version=v1" --resource https://ai.azure.com` | 이미지 경로·태그 오타를 확인합니다. ACR 권한은 04장과 같은 레지스트리라 따로 줄 필요가 없습니다 |
| 호출이 `KeyError: 'AZURE_AI_MODEL_DEPLOYMENT_NAME'`로 실패한다 | 6)의 세션 로그 | 3)의 `environment_variables`에 모델 배포 이름을 넣었는지 확인하고 새 버전을 만듭니다 |
| 호출이 모델 권한 오류(`401`/`403`)로 실패한다 | `az role assignment list --assignee $v.instance_identity.principal_id --all -o table` | 4)의 역할 할당을 확인합니다. 04장 에이전트의 권한은 이 에이전트에 적용되지 않습니다 |
| `az rest` 출력에서 한글이 사라지고 `Unable to encode the output with cp949 encoding` 경고가 뜬다 | 없음 | 5)처럼 `Invoke-RestMethod`로 호출합니다. 응답 자체는 정상입니다 |
| 응답 `output`에 `function_call`이 없다 | `$r1.output \| Select-Object type, name` | 질문에 서울·한국 시각을 묻는 표현이 있는지 확인합니다. 도구 사용 여부는 모델이 결정합니다 |
| 코드를 고쳐 다시 배포하려면 | `az acr repository show-tags -n $acr --repository $agent -o tsv` | 새 태그(`v2`)로 2)를 다시 빌드하고, 3)의 이미지를 바꿔 POST하면 버전 2가 생깁니다. 새 버전 응답의 `instance_identity`로 4)의 역할 할당이 있는지 확인합니다 |

이전 모듈: [04. 에이전트 배포와 호출](./04-deploy-invoke-agent.md) · 다음 모듈: [06. 에이전트 egress 통제](./06-egress-control.md)
