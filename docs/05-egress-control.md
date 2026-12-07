# 05. 에이전트 egress 통제 — Audit에서 Enforced까지

> 내 AKS의 sandbox 노드에서 실행되는 에이전트가 어디로 나가는지 기록하고 차단해 봅니다. GitHub API만 허용하는 egress 정책을 Audit으로 먼저 걸어 에이전트에 필요한 호스트를 찾고, Enforced로 바꿔 허용 밖 요청이 차단되는 것을 확인합니다.
>
> 참고: [Control where your hosted agent connects with network egress (Foundry Blog)](https://devblogs.microsoft.com/foundry/egress-controls-hosted-agent/), [Govern hosted agent egress with Azure Policy](https://learn.microsoft.com/en-us/azure/foundry/agents/how-to/govern-hosted-agent-egress-azure-policy)


## 목표

이 모듈을 완료하면 다음을 할 수 있습니다.

- egress 정책이 RAI 정책의 일부로 **에이전트 버전**에 연결되고, **새 세션**부터 적용된다는 점을 설명할 수 있습니다.
- Audit 모드의 App Insights egress 결정 기록으로 에이전트가 실제로 호출하는 호스트 목록을 얻을 수 있습니다.
- Enforced 모드에서 허용 밖 요청이 egress 프록시에서 HTTP 403으로 차단되는 것을 확인하고, 에이전트에 필요한 호스트를 허용할 수 있습니다.

## 예상 소요 시간

40분 (`azd deploy` 2회 각 약 2분, App Insights 수집 대기 2, 3분씩 포함)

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
| 4) Enforced | 같은 규칙, `Enforced` | `api.github.com` 200, `example.com` HTTP 403, 에이전트 응답 실패 |
| 5) 필수 호스트 허용 | 모델·텔레메트리 호스트 추가 | 에이전트 응답과 텔레메트리 정상 |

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

</details>

### 1) 기준선 — 정책 없이 외부 호출

👁️ **설명**

세션 Pod의 `agent` 컨테이너 안에서 Python으로 두 주소를 호출합니다. `api.github.com`은 나중에 허용할 호스트, `example.com`은 허용 목록에 없는 호스트입니다. 프록시 관련 환경 변수도 함께 봅니다.

🟢 **실행**

```powershell
# 프로젝트 namespace에서 가장 최근에 만들어진 sbx-* 세션 Pod 이름 선택
$ns  = $projNs
$pod = (kubectl get pods -n $ns --sort-by=.metadata.creationTimestamp -o name |
    Where-Object { $_ -like 'pod/sbx-*' } | Select-Object -Last 1) -replace '^pod/', ''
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

정책 없는 버전 1의 세션 Pod는 `traffic-inspection: Partial`, egress 정책이 붙은 버전 2의 새 세션 Pod는 `Full`입니다.

🟢 **실행**

새 세션 Pod에서 1)의 probe를 다시 실행하고, 프록시 로그를 봅니다.

```powershell
# 가장 최근 sbx-* 세션 Pod(egress 정책이 적용된 새 세션) 선택
$pod = (kubectl get pods -n $ns --sort-by=.metadata.creationTimestamp -o name |
    Where-Object { $_ -like 'pod/sbx-*' } | Select-Object -Last 1) -replace '^pod/', ''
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

Audit에서는 두 호스트 모두 통과합니다. 프록시 로그에는 요약(`deniedRequestCount`)만 남으므로, 어떤 요청이었는지는 App Insights에서 확인합니다.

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

### 4) Enforced로 전환

👁️ **설명**

같은 규칙으로 `Enforced` 정책을 따로 만들고 새 버전에 연결합니다. Audit 정책을 그대로 두면 되돌리기 쉽습니다. 이 단계에서는 **에이전트 자신의 모델 호출도 막혀 응답이 실패하는 것**이 예상 결과입니다.

🟢 **실행**

```powershell
# 2)의 Audit 정책 파일에서 egressPolicy.mode만 Enforced로 바꿔 새 파일로 저장
(Get-Content "$repo\.azure\egress-audit.json" -Raw) -replace '"mode": "Audit"', '"mode": "Enforced"' |
    Set-Content "$repo\.azure\egress-enforced.json"
# 별도 RAI 정책 egress-enforced로 생성
az rest --method put --url "$raiBase/egress-enforced?api-version=2026-09-01" `
    --headers 'Content-Type=application/json' --body "@$repo\.azure\egress-enforced.json" -o none
```

`azure.yaml`의 `raiPolicyName` 끝을 `raiPolicies/egress-enforced`로 바꾼 뒤 배포하고 새 세션을 만듭니다.

🟢 **실행**

```powershell
# 3)에서 넣은 정책 ID의 끝만 egress-enforced로 교체하고 결과 줄 확인
$yaml = "$repo\work\sample\azure.yaml"
(Get-Content $yaml -Raw) -replace 'raiPolicies/egress-audit', 'raiPolicies/egress-enforced' | Set-Content $yaml -NoNewline
Select-String -Path $yaml -Pattern 'raiPolicyName' -Raw
# egress-enforced를 참조하도록 바꾼 azure.yaml로 새 버전 배포 후 버전 번호 확인
azd deploy agent-framework-agent-basic-responses-byoaks --no-prompt
azd env get-value AGENT_AGENT_FRAMEWORK_AGENT_BASIC_RESPONSES_BYOAKS_VERSION
# 새 세션으로 호출(모델 호출이 기본 Deny에 막혀 실패하는 것이 예상 결과)
azd ai agent invoke --new-session "Reply with exactly: EGRESS-ENFORCED-OK"
```

📋 **예상 출력**

`raiPolicyName`이 `egress-enforced`로 바뀌고, 버전은 3이 되며, 호출은 **실패합니다**(`azd deploy` 진행 메시지는 생략, 오류는 줄을 나누고 일부 생략했습니다).

```text
        raiPolicyName: /subscriptions/<subscription-id>/resourceGroups/rg-foundry-byoaks-krc-<suffix>/providers/Microsoft.CognitiveServices/accounts/cog-byoaks-<suffix>/raiPolicies/egress-enforced
3
ERROR: agent failed (server_error): ("<class 'agent_framework_openai._chat_completion_client.OpenAIChatCompletionClient'> service failed to complete the prompt:
Error code: 403 - {'title': 'BYO AKS Egress Proxy policy denied the request', 'status': 403,
'code': 'egress_policy_denied', 'source': 'BYO AKS Egress Proxy', 'method': 'POST',
'host': '<foundry-account>.services.ai.azure.com', 'path': '/openai/v1/chat/completions',
'decisionSource': 'default', 'matchedRule': None, 'defaultAction': 'DENY', 'enforcementMode': 'ENFORCED', ...}
```

같은 계정의 모델 엔드포인트라도 자동으로 허용되지 않습니다. 403 본문의 `host`·`path`와 `decisionSource: default`로 원인을 바로 알 수 있습니다.

🟢 **실행**

호출은 실패했지만 세션 Pod는 만들어졌습니다. 새 Pod가 버전 3 템플릿인지 확인하고 probe를 실행합니다.

```powershell
# 호출 실패와 무관하게 생성된 최신 sbx-* 세션 Pod 선택
$pod = (kubectl get pods -n $ns --sort-by=.metadata.creationTimestamp -o name |
    Where-Object { $_ -like 'pod/sbx-*' } | Select-Object -Last 1) -replace '^pod/', ''
# Pod 템플릿 레이블로 버전 3 템플릿인지 확인(뒤의 ''는 줄바꿈 출력용)
kubectl get pod -n $ns $pod -o jsonpath='{.metadata.labels.agents\.ai\.azure\.com/template}'; ''
# probe 재실행 후 egress 프록시 로그에서 실제 차단(rejected request) 기록 검색
$probe | kubectl exec -i -n $ns $pod -c agent -- /app/user_agent/.venv/bin/python -
kubectl logs -n foundry-system ds/foundry-egress-proxy --since=10m | Select-String 'rejected request'
```

📋 **예상 출력**

```text
tpl-agent-framework-ag-3-4da847a941256ec7bd86fe09d2918e6b
allowed  https://api.github.com/zen   HTTP 200
denied   https://example.com/         HTTP 403 b'{"title":"BYO AKS Egress Proxy policy denied the request","status":403,...
{"timestamp":"2026-12-06T05:32:47.8772927Z","level":"Warning","serviceName":"foundry-egress-proxy",...,"message":"Egress Proxy rejected request: egress_policy_denied. Check the effective Pod policy rules and default action. statusCode: 403.",...}
```

템플릿 이름의 `-3-`이 버전 번호입니다. 허용 호스트는 200, 그 외 호스트는 **프록시가 직접 403을 돌려줍니다.** 3)의 App Insights 명령을 다시 실행하면 같은 요청들이 `Deny | DefaultDeny`로 기록됩니다.

<details>
<summary>App Insights egress 결정 기록 보기</summary>

```text
05:32:47 | Deny | DefaultDeny |  | POST https://<foundry-account>.services.ai.azure.com/openai/v1/chat/completions
05:32:48 | Deny | DefaultDeny |  | POST https://agent365.svc.cloud.microsoft/observabilityService/tenants/<tenant-id>/otlp/agents/<agent-id>/traces
05:32:51 | Deny | DefaultDeny |  | GET https://settings.sdk.monitor.azure.com/AzMonSDKDynamicConfigurationChanges
05:33:01 | Deny | DefaultDeny |  | POST https://westus-0.in.applicationinsights.azure.com//v2.1/track
05:33:29 | Allow | MatchedAllowRule | allow-github-api | GET https://api.github.com/zen
05:33:29 | Deny | DefaultDeny |  | GET https://example.com/
```

</details>

### 5) 에이전트에 필요한 호스트 허용

👁️ **설명**

3)의 Audit 결과에서 에이전트 동작에 필요한 호스트를 허용 규칙으로 추가합니다. 에이전트 버전을 새로 만들지 않고 같은 정책(`egress-enforced`)만 고칩니다. 버전 3은 정책을 ID로 참조하므로, 고친 정책은 다음 새 세션부터 적용됩니다.

| 규칙 | 호스트(경로) | 용도 |
|---|---|---|
| `allow-foundry-model` | `<foundry-account>.services.ai.azure.com` (`/openai/*`) | 모델 호출 |
| `allow-appinsights-ingest` | `*.in.applicationinsights.azure.com` | App Insights 수집(지역 endpoint가 바뀔 수 있어 와일드카드) |
| `allow-azmon-sdk-settings` | `settings.sdk.monitor.azure.com` | Azure Monitor SDK 동적 설정 |
| `allow-agent365-otlp` | `agent365.svc.cloud.microsoft` | Agent 365 관측 trace |

🟢 **실행**

```powershell
# 모델·텔레메트리 호스트 허용 규칙 4개를 추가한 Enforced 정책 본문 저장($acct는 03장의 Foundry 계정 이름으로 치환됨)
@"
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
      "mode": "Enforced",
      "defaultAction": "Deny",
      "rules": [
        { "name": "allow-github-api",         "ruleType": "Fqdn", "match": { "host": "api.github.com" }, "action": { "actionType": "Allow" } },
        { "name": "allow-foundry-model",      "ruleType": "Fqdn", "match": { "host": "$acct.services.ai.azure.com", "path": "/openai/*" }, "action": { "actionType": "Allow" } },
        { "name": "allow-appinsights-ingest", "ruleType": "Fqdn", "match": { "host": "*.in.applicationinsights.azure.com" }, "action": { "actionType": "Allow" } },
        { "name": "allow-azmon-sdk-settings", "ruleType": "Fqdn", "match": { "host": "settings.sdk.monitor.azure.com" }, "action": { "actionType": "Allow" } },
        { "name": "allow-agent365-otlp",      "ruleType": "Fqdn", "match": { "host": "agent365.svc.cloud.microsoft" }, "action": { "actionType": "Allow" } }
      ]
    }
  }
}
"@ | Set-Content "$repo\.azure\egress-enforced.json"

# 같은 정책 egress-enforced를 덮어쓰고 규칙 이름만 출력
az rest --method put --url "$raiBase/egress-enforced?api-version=2026-09-01" `
    --headers 'Content-Type=application/json' --body "@$repo\.azure\egress-enforced.json" `
    --query 'properties.egressPolicy.rules[].name' -o tsv
# 새 세션으로 호출해 Enforced 상태에서 정상 응답하는지 확인
azd ai agent invoke --new-session "Reply with exactly: EGRESS-ENFORCED-FULL-OK"
```

📋 **예상 출력**

```text
allow-github-api
allow-foundry-model
allow-appinsights-ingest
allow-azmon-sdk-settings
allow-agent365-otlp
[agent-framework-agent-basic-responses-byoaks] EGRESS-ENFORCED-FULL-OK
```

2, 3분 뒤 3)의 App Insights 명령을 다시 실행하면, 이번 세션의 요청이 모두 새 규칙으로 허용된 것이 보입니다.

```text
05:39:50 | Allow | MatchedAllowRule | allow-foundry-model | POST https://<foundry-account>.services.ai.azure.com/openai/v1/chat/completions
05:39:52 | Allow | MatchedAllowRule | allow-agent365-otlp | POST https://agent365.svc.cloud.microsoft/observabilityService/tenants/<tenant-id>/otlp/agents/<agent-id>/traces
05:39:54 | Allow | MatchedAllowRule | allow-azmon-sdk-settings | GET https://settings.sdk.monitor.azure.com/AzMonSDKDynamicConfigurationChanges
05:39:55 | Allow | MatchedAllowRule | allow-azmon-sdk-settings | GET https://settings.sdk.monitor.azure.com/AzMonSDKDynamicConfiguration
05:40:04 | Allow | MatchedAllowRule | allow-appinsights-ingest | POST https://westus-0.in.applicationinsights.azure.com//v2.1/track
```

**판정: ✅ 통과.** Audit에서는 허용 목록 밖 요청이 통과하면서 `AuditWouldDeny`로 기록되고, Enforced에서는 같은 요청이 프록시에서 HTTP 403으로 차단됩니다. 허용 규칙(`api.github.com`)은 두 모드 모두 200입니다.

⚠️ **주의**

- **Enforced 전에 반드시 Audit으로 필요한 호스트를 수집하세요.** 텔레메트리 호스트만 막히면 응답은 정상이지만 trace가 조용히 사라집니다.
- 판정 전에 버전 번호와 세션 Pod의 템플릿 이름(`tpl-...-<버전>-...`)을 확인하세요. 배포가 실패하면 이전 버전의 세션으로 잘못 판정할 수 있습니다.

## 완료 체크포인트

- Audit 정책을 붙인 버전의 새 세션에서 `example.com`이 HTTP 200이고, App Insights에 `AuditWouldDeny`로 기록되었다.
- Enforced 정책을 붙인 버전의 새 세션에서 `example.com`이 HTTP 403이고, `api.github.com`은 HTTP 200이다.
- 모델·텔레메트리 호스트를 허용한 뒤 새 세션에서 에이전트가 정상 응답하고, App Insights에 `Allow | MatchedAllowRule`로 기록되었다.
- RAI 정책 `egress-audit`, `egress-enforced`는 Foundry 계정의 하위 리소스라 06장에서 계정과 함께 삭제됩니다. egress 통제를 계속 쓰지 않으려면 `work\sample\azure.yaml`의 `policies`를 지우고 다시 배포합니다.

## 트러블슈팅

| 증상 | 확인 명령 | 조치 |
| --- | --- | --- |
| `azd deploy`가 `The RAI policy '...' was not found`(HTTP 400) | `az rest --method get --url "$raiBase/<policy-name>?api-version=2026-09-01"` | 정책을 먼저 만들고, `raiPolicyName`이 계정 이름을 포함한 전체 ARM ID인지 확인합니다. 실패하면 새 버전이 만들어지지 않습니다 |
| 정책 PUT이 `InvalidEgressRuleHost` | 규칙의 `match.host` | `https://`나 경로를 빼고 호스트만 넣습니다. 경로는 `match.path`로 지정합니다 |
| Enforced 뒤 호출이 `egress_policy_denied`(HTTP 403) | 오류 본문의 `host`·`path`, 3)의 App Insights KQL | 필요한 호스트를 허용 규칙에 추가하고 `--new-session`으로 다시 호출합니다 |
| 정책을 바꿨는데 결과가 그대로다 | `kubectl get pod <sbx-pod> -n <project-namespace> -o jsonpath='{.metadata.labels}'` | 실행 중인 세션은 정책을 다시 읽지 않습니다. `--new-session`으로 새 세션을 만들고 템플릿 레이블의 버전 번호를 확인합니다 |
| App Insights egress 결정 조회가 비어 있다 | KQL의 `ago(30m)` 범위 | 수집 지연이 있으니 2, 3분 뒤 다시 조회하고, 범위가 호출 시각을 포함하는지 확인합니다 |

이전 모듈: [04. 에이전트 배포와 호출](./04-deploy-invoke-agent.md) · 다음 모듈: [06. 회고, 트러블슈팅, 정리](./06-troubleshooting-cleanup.md)
