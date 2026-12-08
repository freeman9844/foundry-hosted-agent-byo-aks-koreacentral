# 06. 에이전트 egress 통제 — Audit으로 외부 호출 기록하기

> 내 AKS의 sandbox 노드에서 실행되는 에이전트가 어디로 나가는지 기록하고 차단해 봅니다. GitHub API만 허용하는 egress 정책을 Audit 모드로 걸어, 허용 밖 요청과 에이전트가 실제로 호출하는 호스트를 기록으로 확인합니다.
>
> 참고: [Control where your hosted agent connects with network egress (Foundry Blog)](https://devblogs.microsoft.com/foundry/egress-controls-hosted-agent/), [Govern hosted agent egress with Azure Policy](https://learn.microsoft.com/en-us/azure/foundry/agents/how-to/govern-hosted-agent-egress-azure-policy)


## 목표

이 모듈을 완료하면 다음을 할 수 있습니다.

- egress 정책이 RAI 정책의 일부로 **에이전트 버전**에 연결되고, **새 세션**부터 적용된다는 점을 설명할 수 있습니다.
- Audit 모드의 App Insights egress 결정 기록으로 에이전트가 실제로 호출하는 호스트 목록을 얻을 수 있습니다.
- Audit과 Enforced의 차이를 이해하고, Enforced로 바꾸기 전에 허용해야 할 호스트를 정할 수 있습니다.

## 예상 소요 시간

25분 (`azd deploy` 약 2분, App Insights 수집 대기 2, 3분 포함)

## 시작 전 상태

- [04. 에이전트 배포와 호출](04-deploy-invoke-agent.md)의 완료 체크포인트를 모두 통과했고, 04장 8)에서 `azd` 환경을 만들었다.
- 03·04장 변수(`$rg`, `$acct`, `$appi`, `$projEp`, `$projNs`)가 현재 셸에 있다. 새 창이면 아래 0.으로 복구합니다.
- 이 장의 명령은 `$repo\work\sample`에서 실행합니다(`azd`가 `azure.yaml`을 찾아야 하므로).


## 태그 범례

| 태그 | 의미 |
|------|------|
| 🟢 **실행** | 직접 입력하거나 수행하는 단계 |
| 👁️ **설명** | 왜 이 단계를 하는지 이해하기 위한 읽기 전용 안내 |
| 📋 **예상 출력** | 2026-12-06 같은 구성으로 Korea Central에 배포한 환경에서 실제로 나온 출력(가림 처리)이며, 결과를 비교하는 기준. 계정 이름은 `<foundry-account>`로 가렸습니다 |
| ⚠️ **주의** | 비용, 순서, 권한, 해석 제한 안내 |


## 진행 순서

sandbox 노드마다 `foundry-egress-proxy` DaemonSet이 떠 있습니다. 세션 Pod에서 나가는 HTTP(S) 요청은 이 프록시를 거치고, 프록시는 **에이전트 버전에 연결된 RAI 정책의 `egressPolicy`**로 요청마다 허용·거부를 결정합니다.

| 단계 | 정책 | 기대 결과 |
|---|---|---|
| 1) 기준선 | 없음 | 두 호스트 모두 HTTP 200 |
| 2), 3) Audit | GitHub만 허용, 기본 Deny, `Audit` | 두 호스트 모두 200, `example.com`은 "거부했을 요청"으로 기록 |
| 4) 허용 목록 | (참고) Enforced 전환용 | 에이전트 서비스에 반드시 열어야 할 URL과 규칙 JSON |

⚠️ **주의**

정책은 **세션이 시작될 때** 적용됩니다. 정책이나 에이전트 버전을 바꾼 뒤에는 항상 `--new-session`으로 새 세션을 만들어 확인합니다.

## 0. 새 셸에서 상태 복구 (선택)

<details>
<summary>새 PowerShell 창에서 다시 시작할 때 실행할 명령 보기</summary>

👁️ **설명**

같은 창을 계속 쓰면 건너뜁니다. 새 창에서는 `$repo`, kubeconfig 경로, 03·04장 변수, preview flag, azd 환경 선택을 다시 맞춥니다.

🟢 **실행**

```powershell
# 저장소 루트로 이동해 $repo 경로를 다시 지정
Set-Location <이 저장소를 클론한 경로>
$repo = (Get-Location).Path
# 이 셸의 kubectl이 BYO AKS kubeconfig를 쓰도록 지정
$env:KUBECONFIG = "$repo\.azure\kubeconfig"
# 02장 2)에서 저장한 접미사로 03·04장 변수 복구
$suffix = Get-Content "$repo\.azure\suffix.txt"
$rg     = "rg-foundry-byoaks-krc-$suffix"
$acct   = "cog-byoaks-$suffix"
$proj   = 'byoaks-krc'
$appi   = "appi-byoaks-$suffix"
$projEp = "https://$acct.services.ai.azure.com/api/projects/$proj"
$projNs = kubectl get ns -l foundry.ai/hosted-agent-project=true -o jsonpath='{.items[0].metadata.name}'
# 이 장에서 쓰는 namespace·에이전트 이름·RAI 정책 ARM 경로
$ns      = $projNs
$agent   = 'agent-framework-agent-basic-responses-byoaks'
$sub     = az account show --query id -o tsv
$raiBase = "https://management.azure.com/subscriptions/$sub/resourceGroups/$rg/providers/Microsoft.CognitiveServices/accounts/$acct/raiPolicies"
# azd의 BYO AKS 에이전트 preview 기능 활성화
$env:AZD_ALPHA_ENABLE_AGENTS_BYO_AKS = 'true'
# azure.yaml이 있는 샘플 폴더로 이동해 04장 8)에서 만든 azd 환경 선택
Set-Location "$repo\work\sample"
azd env select "byoaks-$suffix"
# 프로젝트 Pod 상태 확인
kubectl get pods -n $projNs
```

📋 **예상 출력**

- 프로젝트 namespace에 `foundry-project-*` Pod와 `sbx-*` 세션 Pod가 보입니다. `sbx-*` Pod가 없으면 `azd ai agent invoke --new-session "hello"`로 새 세션을 만듭니다.
- 3)부터 시작한다면 1)의 실행 블록을 먼저 다시 실행해 `Get-AgentPod` 함수와 `$probe`를 만듭니다.

</details>

### 1) 기준선 — 정책 없이 외부 호출

👁️ **설명**

세션 Pod의 `agent` 컨테이너 안에서 Python으로 두 주소를 호출합니다. `api.github.com`은 나중에 허용할 호스트, `example.com`은 허용 목록에 없는 호스트입니다. 프록시 관련 환경 변수도 함께 봅니다.

Pod는 04장 에이전트의 세션 Pod만 고릅니다. 05장 `seoul-time-agent`의 Pod는 Python 경로가 달라 probe가 실패합니다. `$pod`가 비어 있으면 `work\sample`에서 `azd ai agent invoke --new-session "hello"`로 세션을 먼저 만듭니다.

🟢 **실행**

```powershell
# 프로젝트 namespace에서 04장 에이전트의 sbx-* 세션 Pod 중 가장 최근 것 선택
# (05장 seoul-time-agent의 Pod도 같은 namespace에 있으므로 annotation의 agent_name으로 거름)
$ns    = $projNs
$agent = 'agent-framework-agent-basic-responses-byoaks'
function Get-AgentPod {
    (kubectl get pods -n $ns -o json | ConvertFrom-Json).items |
        Where-Object { $_.metadata.name -like 'sbx-*' -and
            ($_.metadata.annotations.'agents.ai.azure.com/labels' | ConvertFrom-Json).agent_name -eq $agent } |
        Sort-Object { $_.metadata.creationTimestamp } | Select-Object -Last 1 |
        ForEach-Object { $_.metadata.name }
}
$pod = Get-AgentPod
$pod
# agent 컨테이너의 환경 변수 중 프록시·CA 번들 관련 항목만 필터링
kubectl exec -n $ns $pod -c agent -- env |
    Select-String '^(HTTPS?_PROXY|https?_proxy|NO_PROXY|SSL_CERT_FILE|REQUESTS_CA_BUNDLE|NODE_EXTRA_CA_CERTS|GRPC_DEFAULT_SSL_ROOTS_FILE_PATH)='

# 허용 예정(api.github.com)·차단 예정(example.com) 주소를 호출해 HTTP 상태를 찍는 Python probe
$probe = @'
import urllib.request, urllib.error
for label, url in [("allowed", "https://api.github.com/zen"), ("denied", "https://example.com/")]:
    req = urllib.request.Request(url, headers={"User-Agent": "byoaks-egress-probe"})
    try:
        with urllib.request.urlopen(req, timeout=10) as r:
            print(f"{label:8} {url:28} HTTP {r.status}")
    except urllib.error.HTTPError as e:
        print(f"{label:8} {url:28} HTTP {e.code} {e.read(200)!r}")
    except Exception as e:
        print(f"{label:8} {url:28} {type(e).__name__}: {e}")
'@
# probe 스크립트를 stdin(-i)으로 넘겨 에이전트 venv의 Python으로 Pod 안에서 실행
$probe | kubectl exec -i -n $ns $pod -c agent -- /app/user_agent/.venv/bin/python -
```

📋 **예상 출력**

```text
sbx-8c50cc4bd7564db1863a60809a-b276d422ee9938cf8eed31facdb2cnfp
SSL_CERT_FILE=/var/run/foundry/trust/ca-bundle.pem
REQUESTS_CA_BUNDLE=/var/run/foundry/trust/ca-bundle.pem
NODE_EXTRA_CA_CERTS=/var/run/foundry/trust/ca-bundle.pem
GRPC_DEFAULT_SSL_ROOTS_FILE_PATH=/var/run/foundry/trust/ca-bundle.pem
allowed  https://api.github.com/zen   HTTP 200
denied   https://example.com/         HTTP 200
```

`HTTP_PROXY` 같은 프록시 변수는 없고, 플랫폼이 주입한 CA 번들 경로만 있습니다. 트래픽은 투명하게 프록시로 가로채지고, 프록시가 TLS를 검사할 수 있도록 프록시 CA를 신뢰하게 만든 구조입니다. 에이전트 코드에서 이 환경 변수를 덮어쓰거나 자체 인증서 저장소를 쓰면 인증서 오류가 날 수 있습니다.

### 2) egress 정책 만들기 (Audit)

👁️ **설명**

egress 정책은 Foundry 계정의 RAI 정책(`Microsoft.CognitiveServices/accounts/raiPolicies`) 안에 `egressPolicy`로 들어갑니다. 정책 본문은 아래 JSON 그대로이며, 파일로 저장해 `az rest`로 PUT합니다.

- `contentFilters`: RAI 정책이라 콘텐츠 필터가 반드시 있어야 합니다. 여기서는 기본 정책 `Microsoft.DefaultV2`와 같은 Medium 수준을 그대로 적었습니다. egress와는 관계없는 부분입니다.
- `egressPolicy.mode`: `Audit`(기록만) 또는 `Enforced`(차단). `defaultAction`은 규칙에 맞지 않는 요청의 기본 처리입니다.
- `rules`: `ruleType: Fqdn`, `match.host`(필수, `*.contoso.com` 같은 와일드카드 가능, `https://`나 경로는 넣지 않음), `match.path`(선택), `action.actionType`(`Allow` 등)

🟢 **실행**

```powershell
# 구독 ID와 03장의 리소스 그룹·Foundry 계정 이름으로 RAI 정책 ARM 경로의 기준 URL 구성
$sub     = az account show --query id -o tsv
$raiBase = "https://management.azure.com/subscriptions/$sub/resourceGroups/$rg/providers/Microsoft.CognitiveServices/accounts/$acct/raiPolicies"

# api.github.com만 허용하고 나머지는 기본 Deny로 기록하는 Audit 정책 본문을 git 제외 폴더 .azure\에 저장
@'
{
  "properties": {
    "basePolicyName": "Microsoft.DefaultV2",
    "mode": "Blocking",
    "contentFilters": [
      { "name": "Hate",      "blocking": true, "enabled": true, "severityThreshold": "Medium", "source": "Prompt" },
      { "name": "Sexual",    "blocking": true, "enabled": true, "severityThreshold": "Medium", "source": "Prompt" },
      { "name": "Violence",  "blocking": true, "enabled": true, "severityThreshold": "Medium", "source": "Prompt" },
      { "name": "Selfharm",  "blocking": true, "enabled": true, "severityThreshold": "Medium", "source": "Prompt" },
      { "name": "Jailbreak", "blocking": true, "enabled": true, "source": "Prompt" },
      { "name": "Hate",      "blocking": true, "enabled": true, "severityThreshold": "Medium", "source": "Completion" },
      { "name": "Sexual",    "blocking": true, "enabled": true, "severityThreshold": "Medium", "source": "Completion" },
      { "name": "Violence",  "blocking": true, "enabled": true, "severityThreshold": "Medium", "source": "Completion" },
      { "name": "Selfharm",  "blocking": true, "enabled": true, "severityThreshold": "Medium", "source": "Completion" }
    ],
    "egressPolicy": {
      "mode": "Audit",
      "defaultAction": "Deny",
      "rules": [
        { "name": "allow-github-api", "ruleType": "Fqdn", "match": { "host": "api.github.com" }, "action": { "actionType": "Allow" } }
      ]
    }
  }
}
'@ | Set-Content "$repo\.azure\egress-audit.json"

# 파일 내용으로 RAI 정책 egress-audit를 생성(같은 이름이면 덮어씀)하고 egressPolicy 부분만 출력
az rest --method put --url "$raiBase/egress-audit?api-version=2026-09-01" `
    --headers 'Content-Type=application/json' --body "@$repo\.azure\egress-audit.json" `
    --query 'properties.egressPolicy' -o json
```
📋 **예상 출력**

`"mode": "Audit"`, `"defaultAction": "Deny"`와 규칙 `allow-github-api`가 보이면 됩니다.

<details>
<summary>전체 출력 보기</summary>

```json
{
  "defaultAction": "Deny",
  "mode": "Audit",
  "rules": [
    {
      "action": {
        "actionType": "Allow"
      },
      "match": {
        "host": "api.github.com"
      },
      "name": "allow-github-api",
      "ruleType": "Fqdn"
    }
  ]
}
```

</details>

### 3) 에이전트 버전에 정책 연결하고 Audit 관찰

👁️ **설명**

RAI 정책은 **에이전트 버전**에 연결됩니다. `azure.yaml`의 에이전트 서비스에 `policies`를 넣고 `azd deploy`하면, azd가 새 버전을 만들면서 정책 ID를 `rai_config.rai_policy_name`으로 넣어 줍니다. 정책 ID는 계정 이름까지 포함한 전체 ARM ID여야 합니다.

🟢 **실행**

`work\sample\azure.yaml`의 에이전트 서비스(`agent-framework-agent-basic-responses-byoaks`)에서 `name:` 줄 바로 아래에 `policies`를 추가합니다. 파일 맨 위의 프로젝트 `name:`(들여쓰기 없음)과 구분하려고 4칸 들여쓴 줄만 찾습니다.

```powershell
# 2)에서 만든 정책의 전체 ARM ID(management.azure.com 접두사 제거)
$policyId = "$raiBase/egress-audit" -replace '^https://management\.azure\.com'
$yaml = "$repo\work\sample\azure.yaml"
$text = Get-Content $yaml -Raw
# 파일의 줄바꿈 형식(CRLF/LF)을 그대로 따름
$nl   = if ($text.Contains("`r`n")) { "`r`n" } else { "`n" }
# 이미 policies를 넣었다면 다시 추가하지 않음
if ($text -notmatch 'raiPolicyName:') {
    # 에이전트 서비스의 name: 줄(4칸 들여쓰기) 바로 아래에 policies 블록 삽입
    $block = '    policies:', '      - type: rai_policy', "        raiPolicyName: $policyId" -join $nl
    $text  = $text -replace "(?m)^(    name: agent-framework-agent-basic-responses-byoaks)\r?$", "`$1$nl$block"
    Set-Content $yaml $text -NoNewline
}
# 에이전트 서비스의 name: 줄부터 4줄을 출력해 삽입 결과 확인
$lines = Get-Content $yaml
$i = [array]::IndexOf($lines, '    name: agent-framework-agent-basic-responses-byoaks')
$lines[$i..($i + 3)]
```

📋 **예상 출력**

```text
    name: agent-framework-agent-basic-responses-byoaks
    policies:
      - type: rai_policy
        raiPolicyName: /subscriptions/<subscription-id>/resourceGroups/rg-foundry-byoaks-krc-<suffix>/providers/Microsoft.CognitiveServices/accounts/cog-byoaks-<suffix>/raiPolicies/egress-audit
```

🟢 **실행**

```powershell
# policies를 넣은 azure.yaml로 에이전트 새 버전 배포
azd deploy agent-framework-agent-basic-responses-byoaks --no-prompt

# 배포된 버전 번호와 데이터 평면 API용 토큰 준비
$agent = 'agent-framework-agent-basic-responses-byoaks'
$ver   = azd env get-value AGENT_AGENT_FRAMEWORK_AGENT_BASIC_RESPONSES_BYOAKS_VERSION
$tok   = az account get-access-token --resource https://ai.azure.com --query accessToken -o tsv
"version $ver"
# 새 버전 정의의 rai_config에 egress-audit 정책 ID가 들어갔는지 확인
(Invoke-RestMethod -Headers @{ Authorization = "Bearer $tok" } -Uri "$projEp/agents/$agent/versions/$($ver)?api-version=v1").definition.rai_config

# 새 버전으로 새 세션을 만들고, Pod별 traffic-inspection 레이블 비교
azd ai agent invoke --new-session "Reply with exactly: EGRESS-AUDIT-OK"
kubectl get pods -n $ns --sort-by=.metadata.creationTimestamp `
    -o 'custom-columns=NAME:.metadata.name,TRAFFIC-INSPECTION:.metadata.labels.agents\.ai\.azure\.com/traffic-inspection'
```

📋 **예상 출력**

```text
SUCCESS: Your application was deployed to Azure in 2 minutes 8 seconds.
version 2

rai_policy_name
---------------
/subscriptions/<subscription-id>/resourceGroups/rg-foundry-byoaks-krc-<suffix>/providers/Microsoft.CognitiveServices/accounts/<foundry-account>/raiPolicies/egress-audit

[agent-framework-agent-basic-responses-byoaks] EGRESS-AUDIT-OK

NAME                                                              TRAFFIC-INSPECTION
foundry-project-bc13ff5d3cc115bac643a1bd-28b0c0edc295-9ff9l89mr   <none>
sbx-8c50cc4bd7564db1863a60809a-b276d422ee9938cf8eed31facdb2cnfp   Partial
sbx-06e962665fa842d29d34036350-df22d3d764ac5038b5c885ca172q95jq   Full
```

정책 없는 버전 1의 세션 Pod는 `traffic-inspection: Partial`, egress 정책이 붙은 버전 2의 새 세션 Pod는 `Full`입니다. 05장의 `seoul-time-agent` 세션 Pod가 남아 있으면 `Partial`로 함께 보입니다.

👁️ **설명**

[Foundry 포털](https://ai.azure.com)의 **Guardrails** 메뉴에서도 배포 결과를 확인할 수 있습니다. `egress-audit`가 `Agent` 유형으로 보이고, **Applied to**에 이 에이전트가 표시됩니다.

![Foundry 포털 Guardrails 목록. egress-audit가 Type Agent, Applied to agent-framework-agent-basic-responses-byoaks로 표시된 화면](images/06-foundry-portal-guardrails.png)
🟢 **실행**

새 세션 Pod에서 1)의 probe를 다시 실행하고, 프록시 로그를 봅니다.

```powershell
# 1)의 Get-AgentPod로 04장 에이전트의 가장 최근 세션 Pod(egress 정책이 적용된 새 세션) 선택
$pod = Get-AgentPod
# 1)의 probe를 다시 실행해 Audit 모드에서의 HTTP 결과 확인
$probe | kubectl exec -i -n $ns $pod -c agent -- /app/user_agent/.venv/bin/python -
# egress 프록시 로그에서 Audit 거부 요약(egress_policy_denied) 검색
kubectl logs -n foundry-system ds/foundry-egress-proxy --since=10m | Select-String 'egress_policy_denied'
```

📋 **예상 출력**

```text
allowed  https://api.github.com/zen   HTTP 200
denied   https://example.com/         HTTP 200
{"timestamp":"2026-12-06T05:23:08.215173Z","level":"Information","serviceName":"foundry-egress-proxy",...,"message":"Egress Proxy audited request: egress_policy_denied. enforcementMode: AUDIT, outcome: Passthrough, deniedRequestCount: 1.",...}
```

Audit에서는 두 호스트 모두 통과합니다. 프록시 로그에는 요약(`deniedRequestCount`)만 남으므로, 어떤 요청이었는지는 App Insights에서 확인합니다. 요약 줄은 요청마다 바로 찍히지 않고 다음 거부 때 그동안의 건수를 모아 남기기도 합니다. 2026-12-08 재검증에서는 `deniedRequestCount: 1` 한 줄만 보였고, 몇 분 뒤 probe를 다시 실행하자 `deniedRequestCount: 6`이 찍혔습니다. 이 명령에서 줄이 안 보이면 probe를 한 번 더 실행한 뒤 다시 확인합니다.

🟢 **실행**

```powershell
# 03장 7)에서 만든 App Insights의 앱 ID 조회
$app = az monitor app-insights component show -g $rg -a $appi --query appId -o tsv
# 최근 30분 egress 결정 dependency를 조회하는 KQL(대화 저장용 /storage/ 요청은 제외)
$q = @(
    "dependencies"
    "| where timestamp > ago(30m) and name startswith 'Network egress decision'"
    "| extend cd = parse_json(tostring(customDimensions))"
    "| where tostring(cd.data) !contains '/storage/'"
    "| project timestamp, decision = tostring(cd.effectiveDecision), reason = tostring(cd.decisionReasonCode), rule = tostring(cd.matchedRule), request = tostring(cd.data)"
    "| order by timestamp asc"
) -join ' '
# 쿼리 결과 행을 "시각(UTC) | 결정 | 사유 | 규칙 | 요청(쿼리스트링 제거)" 형식으로 출력
(az monitor app-insights query --app $app --analytics-query $q -o json | ConvertFrom-Json).tables[0].rows |
    ForEach-Object { '{0:HH:mm:ss} | {1} | {2} | {3} | {4}' -f ([datetime]$_[0]).ToUniversalTime(), $_[1], $_[2], $_[3], ($_[4] -replace '\?.*', '') }
```

📋 **예상 출력**

수집 지연으로 호출 2, 3분 뒤에 나타납니다. probe는 두 번 실행했습니다.

```text
05:23:08 | AuditWouldDeny | AuditWouldDefaultDeny |  | POST https://<foundry-account>.services.ai.azure.com/openai/v1/chat/completions
05:23:09 | AuditWouldDeny | AuditWouldDefaultDeny |  | POST https://agent365.svc.cloud.microsoft/observabilityService/tenants/<tenant-id>/otlp/agents/<agent-id>/traces
05:23:17 | AuditWouldDeny | AuditWouldDefaultDeny |  | GET https://settings.sdk.monitor.azure.com/AzMonSDKDynamicConfiguration
05:23:17 | AuditWouldDeny | AuditWouldDefaultDeny |  | GET https://settings.sdk.monitor.azure.com/AzMonSDKDynamicConfigurationChanges
05:23:20 | AuditWouldDeny | AuditWouldDefaultDeny |  | POST https://westus-0.in.applicationinsights.azure.com//v2.1/track
05:23:25 | Allow | MatchedAllowRule | allow-github-api | GET https://api.github.com/zen
05:23:25 | AuditWouldDeny | AuditWouldDefaultDeny |  | GET https://example.com/
05:23:55 | Allow | MatchedAllowRule | allow-github-api | GET https://api.github.com/zen
05:23:55 | AuditWouldDeny | AuditWouldDefaultDeny |  | GET https://example.com/
```

- probe의 `api.github.com`은 `MatchedAllowRule`, `example.com`은 `AuditWouldDeny`입니다.
- **에이전트 자신의 요청도 `AuditWouldDeny`입니다.** 모델 호출(`/openai/v1/chat/completions`), Agent 365 OTLP trace, Azure Monitor SDK 설정 조회, App Insights 수집이 모두 Enforced에서 막힐 요청입니다. Audit의 목적이 바로 이 목록을 미리 얻는 것입니다.
- KQL에서 뺀 대화 저장·조회 요청(`/api/projects/<project>/storage/...`)은 플랫폼 규칙으로 허용되므로 따로 허용할 필요가 없습니다.
- 결정 기록이 일부 빠질 수 있습니다. 2026-12-08 재검증에서는 새 세션의 첫 요청 2건(모델 호출, Agent 365 trace)만 들어오고, 바로 실행한 probe와 Azure Monitor SDK 요청 기록은 끝내 들어오지 않았습니다. 프록시는 이 요청들을 거부 건수로 집계했으므로 정책은 적용된 상태입니다. probe 결과가 안 보이면 probe를 다시 실행하고 2, 3분 뒤 KQL을 다시 조회합니다. 재검증에서는 다시 실행한 probe의 `Allow`/`AuditWouldDeny`가 정상으로 기록됐습니다.

**판정: ✅ 통과.** egress 정책을 붙인 새 세션에서 허용 규칙(`api.github.com`)은 `Allow`, 그 밖의 요청은 `AuditWouldDeny`로 기록되었습니다.

👁️ **설명**

- **Audit은 차단하지 않고 기록만 합니다.** 그래서 `example.com`도, 에이전트 자신의 모델 호출도 그대로 통과하고 응답도 정상입니다. 허용 목록 밖 요청이 무엇인지는 위처럼 프록시 로그와 App Insights의 egress 결정 기록으로 확인합니다.
- **`mode`를 `Enforced`로 바꾸면 기록에 그치지 않고 호출 자체가 막힙니다.** 허용 목록 밖 요청은 egress 프록시가 HTTP 403(`egress_policy_denied`)으로 바로 돌려보냅니다. 검증에서는 위 목록의 모델 호출(`/openai/v1/chat/completions`)까지 막혀 에이전트 응답이 실패했습니다. 같은 계정의 모델 엔드포인트라도 자동으로 허용되지 않습니다.
- 따라서 Enforced로 바꾸기 전에, Audit 기록에서 찾은 호스트를 허용 규칙(`rules`)에 먼저 추가합니다. 에이전트 서비스에 꼭 필요한 호스트는 4)에 정리했습니다.

### 4) 특정 URL만 허용할 때 반드시 열어야 할 URL

👁️ **설명**

[공식 문서](https://learn.microsoft.com/en-us/azure/foundry/agents/how-to/add-hosted-agent-guardrails#how-egress-rules-are-evaluated)에는 "플랫폼에 꼭 필요한 기본 도메인은 런타임이 자동으로 허용하므로 규칙이 필요 없다"고만 적혀 있고, 구체적인 목록은 공개되어 있지 않습니다. 그래서 이 실습의 Audit·Enforced 기록(2026-12-06, Korea Central BYO AKS, `agent-framework` 샘플)에서 실제로 나간 요청을 기준으로 정리했습니다.

| 구분 | `match.host` | `match.path` | 용도 | 허용하지 않으면 (Enforced) |
| --- | --- | --- | --- | --- |
| 자동 허용 | `<foundry-account>.services.ai.azure.com` | `/api/projects/<project>/storage/*` | 대화·세션 상태 저장 | 규칙 불필요. 플랫폼 규칙 `foundry-token-injection`이 허용합니다 |
| **필수** | `<foundry-account>.services.ai.azure.com` | `/openai/*` | 모델 호출(`/openai/v1/chat/completions`) | 403 `egress_policy_denied`로 **에이전트 응답 실패** |
| 권장 | `*.in.applicationinsights.azure.com` | (없음) | App Insights 수집(`/v2.1/track`). 리전마다 앞부분이 달라 와일드카드를 씁니다(관측값 `westus-0`) | 응답은 정상, App Insights trace 유실 |
| 권장 | `settings.sdk.monitor.azure.com` | (없음) | Azure Monitor OpenTelemetry SDK 동적 설정 조회 | 응답은 정상, 설정 조회 실패 |
| 권장 | `agent365.svc.cloud.microsoft` | (없음) | Agent 365 OTLP trace 전송 | 응답은 정상, Agent 365 trace 유실 |
| 업무용 | 예: `api.github.com` | 필요하면 지정 | 에이전트 코드·도구가 부르는 외부 API | 해당 도구 호출 실패 |

- 같은 Foundry 계정 호스트라도 **경로별로** 판정합니다. 자동 허용은 `/api/projects/.../storage/*`뿐이라 모델 경로 `/openai/*`는 직접 열어야 합니다.
- Entra 토큰 발급용 `login.microsoftonline.com`은 기록에 나타나지 않았고, 이 호스트 없이도 Enforced에서 정상 응답했습니다.
- 모델 엔드포인트를 `*.openai.azure.com`이나 `*.cognitiveservices.azure.com` 형식으로 설정한 코드라면 그 호스트를 대신 허용합니다. MCP 서버, 검색, 패키지 저장소 같은 도구를 붙였다면 Audit으로 해당 호스트를 다시 찾습니다.

`.azure\egress-audit.json`의 `rules`에 넣을 허용 규칙입니다. `<foundry-account>`를 실제 계정 이름(`$acct`)으로 바꾸고, `mode`를 `Enforced`로 바꿔 2)처럼 PUT합니다. 규칙은 위에서부터 처음 맞는 것이 적용되므로 거부 규칙이 있다면 그 앞에 둡니다.

```json
{ "name": "allow-foundry-model",       "ruleType": "Fqdn", "match": { "host": "<foundry-account>.services.ai.azure.com", "path": "/openai/*" }, "action": { "actionType": "Allow" } },
{ "name": "allow-appinsights-ingest",  "ruleType": "Fqdn", "match": { "host": "*.in.applicationinsights.azure.com" },  "action": { "actionType": "Allow" } },
{ "name": "allow-azmon-sdk-settings",  "ruleType": "Fqdn", "match": { "host": "settings.sdk.monitor.azure.com" },      "action": { "actionType": "Allow" } },
{ "name": "allow-agent365-otlp",       "ruleType": "Fqdn", "match": { "host": "agent365.svc.cloud.microsoft" },        "action": { "actionType": "Allow" } }
```

검증 기록(Enforced, 기본 Deny, `api.github.com` 허용 규칙은 공통, 매번 새 세션으로 호출):

| 추가한 허용 규칙 | 에이전트 응답 | 텔레메트리 판정 |
| --- | --- | --- |
| 없음 | ❌ 403 `egress_policy_denied` (`path: /openai/v1/chat/completions`) | `DefaultDeny` |
| 모델(`/openai/*`)만 | ✅ `EGRESS-ENFORCED-MODEL-OK` | App Insights, SDK 설정, Agent 365 모두 `DefaultDeny` |
| 위 표의 필수·권장 4개 | ✅ `EGRESS-ENFORCED-FULL-OK` | 모두 `MatchedAllowRule` |

⚠️ **주의**

- 이 목록은 이 샘플 에이전트에서 관측한 결과입니다. 플랫폼이 자동 허용하는 도메인은 바뀔 수 있으니, 에이전트 코드나 SDK 버전을 바꾸면 Audit 모드에서 3)의 KQL로 `AuditWouldDeny`를 다시 확인한 뒤 Enforced로 바꿉니다.
- egress 정책이 붙은 세션은 TCP 80·443으로만 나갈 수 있습니다. OTLP collector(4318)나 DB 직접 연결(5432)처럼 다른 포트를 쓰는 호출은 허용 규칙과 관계없이 실패합니다.
- 프록시가 HTTPS를 검사하므로 TLS 검증을 끄지 말고, 런타임이 넣어 주는 `SSL_CERT_FILE`·`REQUESTS_CA_BUNDLE` CA 번들을 사용합니다.

## 완료 체크포인트

- Audit 정책을 붙인 버전의 새 세션에서 `example.com`이 HTTP 200이고, App Insights에 `AuditWouldDeny`로 기록되었다.
- Foundry 포털 **Guardrails**에서 `egress-audit`가 에이전트에 적용된 것이 보인다.
- RAI 정책 `egress-audit`는 Foundry 계정의 하위 리소스라 07장에서 계정과 함께 삭제됩니다. egress 통제를 계속 쓰지 않으려면 `work\sample\azure.yaml`의 `policies`를 지우고 다시 배포합니다.

## 트러블슈팅

| 증상 | 확인 명령 | 조치 |
| --- | --- | --- |
| `azd deploy`가 `The RAI policy '...' was not found`(HTTP 400) | `az rest --method get --url "$raiBase/<policy-name>?api-version=2026-09-01"` | 정책을 먼저 만들고, `raiPolicyName`이 계정 이름을 포함한 전체 ARM ID인지 확인합니다. 실패하면 새 버전이 만들어지지 않습니다 |
| 정책 PUT이 `InvalidEgressRuleHost` | 규칙의 `match.host` | `https://`나 경로를 빼고 호스트만 넣습니다. 경로는 `match.path`로 지정합니다 |
| `mode`를 `Enforced`로 바꾼 뒤 호출이 `egress_policy_denied`(HTTP 403) | 오류 본문의 `host`·`path`, 3)의 App Insights KQL | 4)의 필수 URL(모델 `/openai/*`)과 필요한 호스트를 허용 규칙에 추가하고 `--new-session`으로 다시 호출합니다 |
| 정책을 바꿨는데 결과가 그대로다 | `kubectl get pod <sbx-pod> -n <project-namespace> -o jsonpath='{.metadata.labels}'` | 실행 중인 세션은 정책을 다시 읽지 않습니다. `--new-session`으로 새 세션을 만들고 템플릿 레이블의 버전 번호를 확인합니다 |
| App Insights egress 결정 조회가 비어 있다 | KQL의 `ago(30m)` 범위 | 수집 지연이 있으니 2, 3분 뒤 다시 조회하고, 범위가 호출 시각을 포함하는지 확인합니다 |

이전 모듈: [05. Microsoft Agent Framework로 나만의 에이전트 만들기](./05-build-agent-framework-agent.md) · 다음 모듈: [07. 회고, 트러블슈팅, 정리](./07-troubleshooting-cleanup.md)
