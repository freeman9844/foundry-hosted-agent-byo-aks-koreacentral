# 05. BYO AKS 추가 검증 — Kata 배치, 세션 스냅샷, App Insights, 스케일링, egress 통제

> 기본 배포와 호출이 동작하는 것을 확인했으니, 이번에는 "내 AKS에서 돌린다"는 점이 실제로 어떤 의미인지 5가지 관점(V1\~V5)에서 확인합니다. 모든 확인은 `kubectl`, `az`, `azd` 명령을 하나씩 실행해 근거를 남깁니다.
>
> 공식 문서: [Hosted agents on your own AKS cluster (preview)](https://learn.microsoft.com/en-us/azure/foundry/agents/concepts/hosted-agent-own-aks)


## 목표

이 모듈을 완료하면 다음을 할 수 있습니다.

- 에이전트 세션 Pod가 Kata VM 격리로 sandbox 노드에서 실행되는지 레이블과 커널 비교로 확인할 수 있습니다.
- 유휴 세션이 Blob 스냅샷으로 저장되고 복원되는 과정을 컨트롤러·node-agent 로그로 추적할 수 있습니다.
- 호출 trace를 App Insights에서 플랫폼 span과 컨테이너 span으로 나누어 읽을 수 있습니다.
- sandbox 노드 풀 확장·축소가 세션에 주는 영향을 설명할 수 있습니다.
- egress 정책을 Audit에서 Enforced로 바꾸며 허용·차단을 확인하고, 에이전트에 필요한 호스트를 찾아 허용할 수 있습니다.

| ID | 질문 | 판정 |
|---|---|---|
| V1 | 에이전트 세션 Pod가 정말 Kata VM 격리로, sandbox 노드에서 실행되는가? | ✅ 통과 |
| V2 | 유휴 세션이 Storage에 스냅샷으로 저장되고 복원되는가? | ✅ 통과 (03장 2)의 Blob private endpoint 필요) |
| V3 | 호출 trace가 App Insights에 남는가? | ✅ 통과 |
| V4 | sandbox 노드 풀을 늘리고 줄이면 어떻게 되는가? | ✅ 통과 (주의사항 있음) |
| V5 | egress 정책으로 에이전트의 외부 호출을 기록(Audit)하고 차단(Enforced)할 수 있는가? | ✅ 통과 (모델·텔레메트리 호스트 허용 필요) |

## 예상 소요 시간

75분 (V2의 유휴 대기 약 16분, V4의 확장 134초·축소 314초, V5의 배포 2회와 App Insights 수집 대기 포함)

## 시작 전 상태

- [04. 에이전트 배포와 호출](04-deploy-invoke-agent.md)의 완료 체크포인트를 모두 통과했다.
- [03장 2)](03-provision-foundry.md#2-hosting-identity-workload-identity-storage와-blob-private-endpoint-생성)에서 Blob private endpoint를 만들었다(V2 스냅샷에 필요).
- 04장 7) 로그 스트림에 나온 `trace-id`(또는 04장 8) `azd ai agent invoke` 출력의 `Trace ID`)를 적어 두었다.
- 03·04장 변수(`$rg`, `$aks`, `$acct`, `$st`, `$appi`, `$projEp`, `$projNs`)가 현재 셸에 있다. 새 창이면 아래 0.으로 복구합니다.
- 이 장의 명령은 04장 8)에 이어 `$repo\work\sample`에서 실행합니다(`azd`가 `azure.yaml`을 찾아야 하므로).


## 태그 범례

| 태그 | 의미 |
|------|------|
| 🟢 **실행** | 직접 입력하거나 수행하는 단계 |
| 👁️ **설명** | 왜 이 단계를 하는지 이해하기 위한 읽기 전용 안내 |
| 📋 **예상 출력** | 2026-12-05(V5는 2026-12-06) 검증 때 실제로 나온 출력(가림 처리)이며, 결과를 비교하는 기준. 당시 다른 명령·도구로 얻은 값을 이 장의 명령 형식으로 옮긴 경우 그 사실을 적어 두었습니다. 계정·Storage 이름은 `<foundry-account>`·`<storage-account>`로 가렸습니다 |
| ⚠️ **주의** | 비용, 순서, 권한, 해석 제한 안내 |


## 진행 순서

1. V1: 세션 Pod의 RuntimeClass, 노드 레이블, 커널을 확인합니다.
2. V2: 스냅샷 Storage 초기화를 확인하고, 세션의 일시 중지·재개를 관찰합니다.
3. V3: App Insights에서 호출 trace를 조회합니다.
4. V4: sandbox 노드 풀을 1→2→1로 조정하며 세션 배치와 축소 영향을 확인합니다.
5. V5: egress 정책을 Audit → Enforced로 바꾸며 허용·차단을 확인하고, 에이전트에 필요한 호스트를 허용합니다.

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
$aks    = 'aks-foundry-byoaks-krc'
$acct   = "cog-byoaks-$suffix"
$proj   = 'byoaks-krc'
$st     = "stbyoaks$suffix"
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

- 프로젝트 namespace에 `foundry-project-*` Pod와 04장에서 만든 `sbx-*` Pod가 보입니다. `sbx-*` Pod가 없으면 `azd ai agent invoke --new-session "hello"`로 새 세션을 만듭니다.

</details>

### 1) V1. Kata VM 격리 배치

#### 세션 Pod의 노드와 RuntimeClass

👁️ **설명**

에이전트 세션 Pod(`sbx-*`)가 어느 노드에서 어떤 RuntimeClass로 실행되는지 확인합니다. RuntimeClass가 `kata-vm-isolation`이면 Kata VM 격리(Pod Sandboxing)로 실행된다는 뜻입니다.

🟢 **실행**

```powershell
# 프로젝트 Pod별 상태, 배치된 노드, RuntimeClass를 열로 골라 출력
kubectl get pods -n $projNs -o 'custom-columns=NAME:.metadata.name,STATUS:.status.phase,NODE:.spec.nodeName,RUNTIMECLASS:.spec.runtimeClassName'
```

📋 **예상 출력**

당시 `kubectl get pods -o json`으로 확인한 값을 이 명령의 출력 형식으로 옮긴 것입니다.

```text
NAME                                                              STATUS    NODE                              RUNTIMECLASS
foundry-project-2e27db61126e2c81aba6f11d-6bf5fac70dc1-758f4k9wf   Running   aks-sandbox-21153894-vmss000000   <none>
sbx-13d4400dc34c45fc96cc48754e-43a2512049e5292594fd7994ba8hzwbg   Running   aks-sandbox-21153894-vmss000000   kata-vm-isolation
```

- `sbx-*` Pod가 **에이전트 세션 Pod**이고, RuntimeClass가 `kata-vm-isolation`입니다.
- `foundry-project-*` Pod는 프로젝트 단위 텔레메트리 collector입니다. 에이전트 코드를 실행하지 않으므로 RuntimeClass가 없는(`<none>`, 기본 runc) 것이 정상입니다.

#### 노드 레이블 확인

🟢 **실행**

```powershell
# -L로 sandbox·Kata·노드 풀 레이블 값을 열로 추가해 노드 목록 출력
kubectl get nodes -L agents.ai.azure.com/sandbox-node,kubernetes.azure.com/kata-vm-isolation,kubernetes.azure.com/agentpool
```

📋 **예상 출력**

당시 `kubectl get nodes -o json` 값을 옮긴 것입니다(`AGE`, `VERSION` 열 생략).

```text
NAME                                STATUS   ROLES    SANDBOX-NODE   KATA-VM-ISOLATION   AGENTPOOL
aks-nodepool1-11184876-vmss000000   Ready    <none>                                      nodepool1
aks-sandbox-21153894-vmss000000     Ready    <none>   true           true                sandbox
```

`sbx-*` Pod의 `NODE`가 `SANDBOX-NODE=true`, `KATA-VM-ISOLATION=true`인 노드입니다. 클러스터에 따라 Kata 레이블이 `kubernetes.azure.com/kata-mshv-vm-isolation`일 수 있습니다.

#### 커널 비교로 VM 격리 확인

👁️ **설명**

레이블만으로는 부족하니, 세션 Pod 안에서 보이는 커널과 그 Pod가 올라간 노드의 커널을 비교합니다.

🟢 **실행**

```powershell
# 가장 최근에 만들어진 sbx-* 세션 Pod와 그 Pod가 배치된 노드 이름 선택
$pod  = (kubectl get pods -n $projNs --sort-by=.metadata.creationTimestamp -o name |
    Where-Object { $_ -like 'pod/sbx-*' } | Select-Object -Last 1) -replace '^pod/', ''
$node = kubectl get pod $pod -n $projNs -o jsonpath='{.spec.nodeName}'
# 세션 Pod의 agent 컨테이너 안에서 보이는 커널(guest VM) 버전
kubectl exec -n $projNs $pod -c agent -- uname -r
# 같은 Pod가 올라간 sandbox 노드의 커널(host) 버전
kubectl get node $node -o jsonpath='{.status.nodeInfo.kernelVersion}'
```

📋 **예상 출력**

```text
6.18.58.mshv1-1.azl3   # 세션 Pod (guest VM 커널)
6.18.58.mshv2-1.azl3   # sandbox 노드 (host 커널)
```

커널 빌드가 서로 다릅니다. 세션 Pod는 노드 커널을 공유하지 않고 별도의 경량 VM 안에서 실행됩니다.

**판정: ✅ 통과.** 에이전트 세션 Pod는 `kata-vm-isolation` RuntimeClass로 sandbox 노드에서 실행되고, 노드와 다른 guest 커널을 사용합니다.

⚠️ **주의**

sandbox 노드에 taint가 없어서 `foundry-system` 컴포넌트와 project collector(runc)도 같은 노드에서 실행됩니다.

### 2) V2. 세션 스냅샷과 복원

#### 스냅샷 Storage 초기화 확인

👁️ **설명**

세션 스냅샷은 03장에서 만든 Storage(`$st`)의 Blob에 저장됩니다. `foundry-controller`가 시작할 때 이 Storage를 초기화하는데, 실패하면 자동 일시 중지가 건너뛰어집니다. 먼저 초기화 결과를 확인합니다.

🟢 **실행**

```powershell
# foundry-controller Pod(2개)의 로그에서 스냅샷 Storage 초기화 결과만 추출
kubectl get pods -n foundry-system -o name | Where-Object { $_ -match 'foundry-controller' } | ForEach-Object {
  kubectl logs -n foundry-system $_ --all-containers | Select-String InitializeSnapshotStorage
}
```

📋 **예상 출력**

발췌입니다.

```text
08:35:30 Operation=InitializeSnapshotStorage Outcome=Succeeded Snapshot lifecycle operations are enabled.
```

⚠️ **주의**

`Outcome=Degraded ... RetryIntervalSeconds=300`이 5분마다 반복되면 클러스터에서 Blob에 접근하지 못하는 상태입니다. [03장 2)](03-provision-foundry.md#2-hosting-identity-workload-identity-storage와-blob-private-endpoint-생성)의 Blob private endpoint와 `netcheck` 결과(사설 IP, HTTP 409)를 확인합니다. 해결되면 다음 재시도에서 `Succeeded`로 바뀝니다.

#### 테스트 시나리오

👁️ **설명**

대화 기억(MAGNOLIA)은 Foundry conversation에 저장되므로, 그것만으로는 세션 Pod의 상태가 복원되었는지 알 수 없습니다. 그래서 **세션 홈 디렉터리(`/home/session`)에 마커 파일을 써 두고, 일시 중지 → 재개 뒤 새 Pod에 파일이 남아 있는지** 확인합니다. `/home/session`은 6.4 GiB raw block 볼륨이며, 이 볼륨이 스냅샷 대상입니다.

유휴 900초가 지나면 1분 주기 sweep에서 세션이 자동 일시 중지되므로, 마지막 호출 뒤 약 16분을 기다립니다.

🟢 **실행**

```powershell
# 새 세션으로 기억할 단어를 전달
azd ai agent invoke --new-session "Remember the test word MAGNOLIA. Reply with a brief acknowledgment."
# 새로 생긴 sbx-* 세션 Pod 선택
$pod = (kubectl get pods -n $projNs --sort-by=.metadata.creationTimestamp -o name |
    Where-Object { $_ -like 'pod/sbx-*' } | Select-Object -Last 1) -replace '^pod/', ''
# 스냅샷 대상인 /home/session에 작성 시각과 현재 Pod 이름을 담은 마커 파일 작성
kubectl exec -n $projNs $pod -c agent -- sh -c 'echo "V2-MARKER MAGNOLIA $(date -u +%Y-%m-%dT%H:%M:%SZ) host=$(hostname)" > /home/session/v2-marker.txt'
```

⚠️ **주의**

이제 약 16분 동안 이 세션을 호출하지 않습니다. 그 사이에 [3) V3](#3-v3-app-insights-트레이스)를 진행해도 됩니다. V3는 조회만 하므로 V2 세션에 영향을 주지 않습니다. V4·V5는 새 세션을 만들어 `azd`의 마지막 세션이 바뀌므로 V2를 마친 뒤 진행합니다.

🟢 **실행**

대기한 뒤 같은 세션으로 다시 호출하고, 새 Pod에서 마커 파일을 읽습니다. `azd ai agent invoke`는 `--new-session` 없이 실행하면 마지막 세션을 이어 씁니다.

```powershell
# 이전 세션 Pod가 사라졌는지 확인(일시 중지되면 sbx-* Pod가 삭제됨)
kubectl get pods -n $projNs
# --new-session 없이 호출해 마지막 세션을 재개(스냅샷 복원 유도)
azd ai agent invoke "What test word did I ask you to remember?"
# 재개로 새로 만들어진 sbx-* Pod에서 Pod 이름과 마커 파일 확인
$pod = (kubectl get pods -n $projNs --sort-by=.metadata.creationTimestamp -o name |
    Where-Object { $_ -like 'pod/sbx-*' } | Select-Object -Last 1) -replace '^pod/', ''
kubectl exec -n $projNs $pod -c agent -- sh -c 'hostname; cat /home/session/v2-marker.txt'
```

📋 **예상 출력**

```text
[agent-framework-agent-basic-responses-byoaks] MAGNOLIA.

sbx-0f52e0f74d2a4eb7aae8eb5687-6683b0f7ba404a8ed746fd496c5755g5        # 현재 Pod (새로 생성)
V2-MARKER MAGNOLIA 2026-12-05T08:38:50Z host=sbx-...-6683b0f7ba404a8ed746fd496c56nhc7   # 이전 Pod에서 쓴 내용
```

Pod 이름은 바뀌었지만 이전 Pod에서 쓴 마커 파일이 그대로 남아 있습니다. 재개 호출은 클라이언트 기준 12.5초가 걸렸습니다.

#### 로그로 스냅샷 추적

👁️ **설명**

일시 중지 때 스냅샷을 만들고(`SnapshotCapture`), 재개 때 복원하는(`SnapshotRestore`) 과정은 `foundry-controller`와 `foundry-node-agent` 로그에 남습니다.

🟢 **실행**

```powershell
# controller·node-agent Pod의 최근 40분 로그에서 일시 중지·스냅샷·재개 이벤트만 추출
kubectl get pods -n foundry-system -o name | Where-Object { $_ -match 'foundry-(controller|node-agent)' } | ForEach-Object {
  kubectl logs -n foundry-system $_ --all-containers --since=40m |
    Select-String 'AutoSuspend|SnapshotCapture|SnapshotRestore|ResumeSandbox|RawBlock'
}
```

📋 **예상 출력**

당시 로그에서 해당 줄을 시각·출처별로 정리한 것입니다(실제 로그는 한 줄에 필드가 더 많습니다).

일시 중지(스냅샷 생성):

```text
Time     Source     Operation               Stage          Outcome   SizeBytes
08:54:25 controller AutoSuspendCandidate                   Suspend
08:54:33 node       SnapshotCapture         Pack           Started   6871947673
08:54:33 node       SnapshotCapture         Pack           Succeeded 27317
08:54:33 node       SnapshotCapture         Upload         Succeeded 27317
08:54:33 node       SnapshotCapture         ManifestCommit Succeeded 27317
08:54:33 node       RawBlockUnpublish                      Succeeded
08:54:33 controller AutoSuspendContinuation                Completed
```

재개(스냅샷 복원):

```text
08:55:25 controller ResumeSandbox Outcome=ScaleUpRequested CommittedGeneration=2
08:55:26 node       SnapshotRestore Stage=ManifestLookup Outcome=Found
08:55:26 node       SnapshotRestore Stage=Download  Outcome=Succeeded SizeBytes=27317      DurationMs=21.95
08:55:26 node       SnapshotRestore Stage=Integrity Outcome=Succeeded
08:55:26 node       SnapshotRestore Stage=Unpack    Outcome=Succeeded SizeBytes=6871947673 DurationMs=11.79
08:55:26 node       RawBlockPublish Stage=Bind      Outcome=Succeeded Device=/dev/loop0
08:55:34 controller ResumeSandbox Notification=RunningPatch Outcome=Succeeded
```

- 마지막 호출(08:38) 약 16분 뒤 자동 일시 중지되었고, 6.4 GiB 볼륨이 **27,317바이트**로 압축되어 Blob에 업로드되었습니다.
- 재개 요청 후 약 9초 안에 새 Pod가 Running이 되었습니다.

**판정: ✅ 통과.** 유휴 세션은 자동으로 일시 중지되며 `/home/session`이 Blob 스냅샷으로 저장되고, 같은 세션으로 다시 호출하면 새 Pod에 복원됩니다. Storage 공용 접근이 막힌 구독에서는 03장 2)의 Blob private endpoint가 있어야 이 동작이 가능합니다.

### 3) V3. App Insights 트레이스

👁️ **설명**

04장 7) 로그의 `trace-id`(또는 `azd ai agent invoke` 출력의 `Trace ID`)는 App Insights의 `operation_Id`와 같습니다. 이 값으로 하나의 호출을 span 단위로 펼쳐 봅니다.

🟢 **실행**

```powershell
# 03장 7)에서 만든 App Insights의 앱 ID 조회
$app = az monitor app-insights component show -g $rg -a $appi --query appId -o tsv
# 조회할 호출의 trace ID(= operation_Id)
$tid = '<trace-id>'
# 해당 호출의 request·dependency span을 시간순으로 조회하는 KQL
$q = "union requests, dependencies | where timestamp > ago(7d) and operation_Id == '$tid' | order by timestamp asc | project itemType, name, type, target, duration, cloud_RoleName"
# 쿼리 결과 행을 " | "로 이어 한 줄씩 출력
(az monitor app-insights query --app $app --analytics-query $q -o json | ConvertFrom-Json).tables[0].rows |
    ForEach-Object { $_ -join ' | ' }
```

📋 **예상 출력**

V2의 MAGNOLIA 첫 턴을 Azure Portal App Insights **Logs**에서 같은 KQL로 조회한 결과를 정리한 것입니다(발췌).

```text
request    | invoke_agent                 |        |                                  | 11030 ms | agentsv2
dependency | GET                          | HTTP   | 100.64.100.2                     |    97 ms | agent-framework-agent-basic-responses-byoaks
dependency | GET / POST (반복)            | HTTP   | <account>.services.ai.azure.com  | 65~124 ms| agent-framework-agent-basic-responses-byoaks
dependency | invoke_agent <agent-run-id>  | InProc |                                  |  1092 ms | agent-framework-agent-basic-responses-byoaks
dependency | chat gpt-oss-120b            | InProc |                                  |  1085 ms | agent-framework-agent-basic-responses-byoaks
```

- 루트 `request`(`invoke_agent`, role `agentsv2`)는 Foundry Agent Service 쪽 span이고, 하위 `dependency`는 AKS 세션 Pod 안의 에이전트 컨테이너(role = 에이전트 이름)가 보낸 span입니다. **같은 operation_Id로 플랫폼 span과 내 클러스터의 컨테이너 span이 하나의 트레이스로 연결됩니다.**
- 모델 호출은 `chat gpt-oss-120b` span으로 기록되었습니다. `<account>.services.ai.azure.com` 호출은 대화(conversation) 저장·조회 API입니다.

⚠️ **주의**

- 수집 지연이 있으니 호출 직후 결과가 비어 있으면 2, 3분 뒤 다시 조회합니다.
- V4에서 HTTP 503으로 실패한 호출도 `requests`에는 `resultCode=0`으로 기록되었습니다. 실패 여부는 duration과 클라이언트 오류를 함께 확인하세요.

**판정: ✅ 통과.** 호출마다 `invoke_agent` 루트 request가 생기고, 같은 trace에 모델 호출 dependency(`chat gpt-oss-120b`)가 함께 기록됩니다.

### 4) V4. sandbox 노드 풀 스케일링

#### 1→2 확장

⚠️ **주의**

sandbox 노드가 하나 늘어나는 동안 Standard_D8as_v5 1대 요금이 추가됩니다. 이 단계 끝에서 다시 1대로 줄입니다.

🟢 **실행**

```powershell
# sandbox 노드 풀을 2대로 확장(완료까지 명령이 대기)
az aks nodepool scale -g $rg --cluster-name $aks -n sandbox --node-count 2
# 새 노드가 sandbox·Kata 레이블을 받았는지 확인
kubectl get nodes -L agents.ai.azure.com/sandbox-node,kubernetes.azure.com/kata-vm-isolation,kubernetes.azure.com/agentpool
# Foundry DaemonSet이 새 노드까지 배치되었는지(DESIRED/READY 수) 확인
kubectl get ds -n foundry-system
```

📋 **예상 출력**

확장 완료까지 **134초**가 걸렸습니다.

```text
NAME                                STATUS   AGE   SANDBOX-NODE   KATA-VM-ISOLATION   AGENTPOOL
aks-nodepool1-11184876-vmss000000   Ready    35m                                      nodepool1
aks-sandbox-21153894-vmss000000     Ready    33m   true           true                sandbox
aks-sandbox-21153894-vmss000001     Ready    86s   true           true                sandbox

NAME                           DESIRED   CURRENT   READY   NODE SELECTOR
foundry-egress-proxy           2         2         2       agents.ai.azure.com/sandbox-node=true,kubernetes.azure.com/kata-vm-isolation=true
foundry-node-agent             2         2         2       (같음)
foundry-system-log-collector   2         2         2       (같음)
foundry-user-telemetry         2         2         2       (같음)
```

새 노드는 노드 풀 설정에서 두 레이블을 그대로 받았고, Foundry DaemonSet 4개가 별도 작업 없이 새 노드에 배치되었습니다.

#### 새 세션 배치 관찰

🟢 **실행**

```powershell
# 새 세션 2개를 만들어 세션 Pod 2개 생성
azd ai agent invoke --new-session "V4 placement test 1. Reply with OK."
azd ai agent invoke --new-session "V4 placement test 2. Reply with OK."
# 각 세션 Pod가 배치된 노드와 RuntimeClass 확인
kubectl get pods -n $projNs -o 'custom-columns=NAME:.metadata.name,STATUS:.status.phase,NODE:.spec.nodeName,RUNTIMECLASS:.spec.runtimeClassName'
```

📋 **예상 출력**

당시 `kubectl get pods -o wide`와 Pod JSON으로 확인한 값을 이 명령의 출력 형식으로 옮긴 것입니다.

```text
NAME                                                              STATUS    NODE                              RUNTIMECLASS
foundry-project-2e27db61126e2c81aba6f11d-6bf5fac70dc1-758f4k9wf   Running   aks-sandbox-21153894-vmss000000   <none>
sbx-13d4400dc34c45fc96cc48754e-43a2512049e5292594fd7994ba8hzwbg   Running   aks-sandbox-21153894-vmss000000   kata-vm-isolation
sbx-36b54755e70d4710b90b4ae7e9-0b5fd9e9da8eef5a3e831edcd6chvfcx   Running   aks-sandbox-21153894-vmss000001   kata-vm-isolation
sbx-5e77db01b127435aa002a159dd-1de2a1ac858de466352d1f9061a82s7j   Running   aks-sandbox-21153894-vmss000001   kata-vm-isolation
```

새 세션 2개(`sbx-36b5…`, `sbx-5e77…`)가 모두 새 노드 `vmss000001`에 배치되었습니다. 덜 사용된 노드를 고르는 기본 스케줄러 동작으로 보이며, 배치를 보장하는 것은 아닙니다.

#### 2→1 축소와 주의사항

🟢 **실행**

```powershell
# sandbox 노드 풀을 다시 1대로 축소(제거된 노드의 세션 Pod는 사라짐)
az aks nodepool scale -g $rg --cluster-name $aks -n sandbox --node-count 1
# 축소 뒤 제거된 노드의 세션으로 호출(azd의 마지막 세션 = V4 placement test 2)
azd ai agent invoke "Are you still there?"
```

📋 **예상 출력**

축소는 **314초**가 걸렸고, 제거된 노드는 `vmss000001`이었습니다. 그 노드에 있던 세션 Pod 2개는 다른 노드로 다시 생성되지 않았고, 해당 세션으로 호출하면 2분 뒤에도 계속 실패했습니다.

```text
ERROR: POST https://<account>.services.ai.azure.com/api/projects/<project>/agents/<agent>/endpoint/protocols/openai/responses?api-version=v1
failed with HTTP 503: 503 Service Unavailable
upstream connect error or disconnect/reset before headers. reset reason: remote connection failure
```

`foundry-controller` 로그(발췌):

```text
Operation=GetSandbox Stage=Request Outcome=Failed FailureReason=BackendUnavailable ... StatusCode=503
Operation=Snapshot Outcome=OwnerLostRecorded FailureReason=OwnerLost ... NodeName=aks-sandbox-21153894-vmss000001
```

새 세션(`--new-session`)은 남은 노드에서 정상 동작했습니다.

**판정: ✅ 통과 (주의사항 있음).** 확장된 노드는 레이블과 DaemonSet이 자동으로 갖춰지고 새 세션이 그 노드에서 Kata로 실행됩니다. 그러나 **축소로 노드가 제거되면 그 노드의 활성 세션은 사라지고 해당 세션 ID로는 HTTP 503이 반환됩니다.**

⚠️ **주의**

- 축소 전에 노드를 cordon/drain하거나 세션이 유휴 상태가 된 뒤 축소하고, 클라이언트는 503을 받으면 새 세션으로 재시도하도록 만듭니다.
- 이 축소 관찰은 스냅샷 Storage 초기화가 성공하기 전에 진행했습니다. 스냅샷은 일시 중지 때만 만들어지므로, 스냅샷이 동작해도 일시 중지된 적 없는 활성 세션은 노드와 함께 상태를 잃을 것으로 보입니다(따로 검증하지 않음).

### 5) V5. 에이전트 egress 통제 (Audit → Enforced)

👁️ **설명**

sandbox 노드마다 `foundry-egress-proxy` DaemonSet이 떠 있습니다(V4의 DaemonSet 목록 참고). 세션 Pod에서 나가는 HTTP(S) 요청은 이 프록시를 거치고, 프록시는 **에이전트 버전에 연결된 RAI 정책의 `egressPolicy`**로 요청마다 허용·거부를 결정합니다. GitHub API(`api.github.com`)만 허용하는 정책으로 다음을 비교합니다.

| 단계 | 정책 | 기대 결과 |
|---|---|---|
| 5-1 기준선 | 없음 | 두 호스트 모두 HTTP 200 |
| 5-2, 5-3 Audit | GitHub만 허용, 기본 Deny, `Audit` | 두 호스트 모두 200, `example.com`은 "거부했을 요청"으로 기록 |
| 5-4 Enforced | 같은 규칙, `Enforced` | `api.github.com` 200, `example.com` HTTP 403 |
| 5-5 필수 호스트 허용 | 모델·텔레메트리 호스트 추가 | 에이전트 응답과 텔레메트리 정상 |

⚠️ **주의**

- 정책은 **세션이 시작될 때** 적용됩니다. 정책이나 에이전트 버전을 바꾼 뒤에는 항상 `--new-session`으로 새 세션을 만들어 확인합니다.
- 5-4에서 Enforced로 바꾸면 **에이전트 자신의 모델 호출도 막혀** 응답이 실패합니다. 5-5까지 이어서 진행하세요.
- 이 절의 📋 출력은 2026-12-06 같은 구성으로 Korea Central에 다시 배포한 환경에서 얻었습니다.
- 참고: [Control where your hosted agent connects with network egress (Foundry Blog)](https://devblogs.microsoft.com/foundry/egress-controls-hosted-agent/), [Govern hosted agent egress with Azure Policy](https://learn.microsoft.com/en-us/azure/foundry/agents/how-to/govern-hosted-agent-egress-azure-policy)

#### 5-1. 기준선 — 정책 없이 외부 호출

👁️ **설명**

세션 Pod의 `agent` 컨테이너 안에서 Python으로 두 주소를 호출합니다. `api.github.com`은 나중에 허용할 호스트, `example.com`은 허용 목록에 없는 호스트입니다.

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

#### 5-2. egress 정책 만들기 (Audit)

👁️ **설명**

egress 정책은 Foundry 계정의 RAI 정책(`Microsoft.CognitiveServices/accounts/raiPolicies`) 안에 `egressPolicy`로 들어갑니다. RAI 정책이므로 `contentFilters`가 반드시 있어야 해서, 아래 함수는 기본 콘텐츠 필터(Microsoft.DefaultV2와 같은 Medium 수준)에 egress 규칙을 붙여 `az rest`로 PUT합니다.

- 규칙: `ruleType: Fqdn`, `match.host`(필수, `*.contoso.com` 같은 와일드카드 가능, `https://`나 경로는 넣지 않음), `match.path`(선택), `action.actionType`(`Allow` 등)
- `mode`: `Audit`(기록만) 또는 `Enforced`(차단), `defaultAction`: 규칙에 맞지 않는 요청의 기본 처리

🟢 **실행**

```powershell
# 구독 ID와 03장의 리소스 그룹·Foundry 계정 이름으로 RAI 정책 ARM 경로의 기준 URL 구성
$sub     = az account show --query id -o tsv
$raiBase = "https://management.azure.com/subscriptions/$sub/resourceGroups/$rg/providers/Microsoft.CognitiveServices/accounts/$acct/raiPolicies"

# 호스트(필요 시 경로)가 일치하면 Allow하는 Fqdn egress 규칙 객체 생성
function New-EgressRule($Name, $HostName, $Path) {
    $match = [ordered]@{ host = $HostName }
    if ($Path) { $match.path = $Path }
    [ordered]@{ name = $Name; ruleType = 'Fqdn'; match = $match; action = @{ actionType = 'Allow' } }
}

# 기본 콘텐츠 필터 + egressPolicy(기본 Deny)를 담은 RAI 정책을 az rest PUT으로 생성·갱신
function Set-EgressPolicy($PolicyName, $Mode, $Rules) {
    # Prompt·Completion 양쪽에 DefaultV2와 같은 Medium 수준 필터 구성(Jailbreak는 Prompt만)
    $filters = foreach ($src in 'Prompt', 'Completion') {
        foreach ($n in 'Hate', 'Sexual', 'Violence', 'Selfharm') {
            [ordered]@{ name = $n; blocking = $true; enabled = $true; severityThreshold = 'Medium'; source = $src }
        }
        if ($src -eq 'Prompt') { [ordered]@{ name = 'Jailbreak'; blocking = $true; enabled = $true; source = 'Prompt' } }
    }
    $body = @{ properties = [ordered]@{
        basePolicyName = 'Microsoft.DefaultV2'; mode = 'Blocking'; contentFilters = @($filters)
        egressPolicy   = [ordered]@{ mode = $Mode; defaultAction = 'Deny'; rules = @($Rules) }
    } }
    # 본문을 임시 JSON 파일로 저장한 뒤 @파일 형식으로 PUT하고 egressPolicy 부분만 출력
    $file = Join-Path $env:TEMP "$PolicyName.json"
    [IO.File]::WriteAllText($file, ($body | ConvertTo-Json -Depth 10))
    az rest --method put --url "$raiBase/$($PolicyName)?api-version=2026-09-01" `
        --headers 'Content-Type=application/json' --body "@$file" --query 'properties.egressPolicy' -o json
}

# api.github.com만 허용하는 Audit 모드 정책 egress-audit 생성
Set-EgressPolicy egress-audit Audit @(New-EgressRule allow-github-api api.github.com)
```

📋 **예상 출력**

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

#### 5-3. 에이전트 버전에 정책 연결하고 Audit 관찰

👁️ **설명**

RAI 정책은 **에이전트 버전**에 연결됩니다. `azure.yaml`의 에이전트 서비스에 `policies`를 넣고 `azd deploy`하면, azd가 새 버전을 만들면서 정책 ID를 `rai_config.rai_policy_name`으로 넣어 줍니다. 정책 ID는 계정 이름까지 포함한 전체 ARM ID여야 합니다.

🟢 **실행**

`work\sample\azure.yaml`의 `agent-framework-agent-basic-responses-byoaks` 서비스에서 `name:` 줄 바로 아래에 다음을 추가합니다(들여쓰기는 `name:`과 같게). `"$raiBase/egress-audit" -replace '^https://management\.azure\.com'`를 실행하면 전체 ID를 그대로 복사할 수 있습니다.

```yaml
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

새 세션 Pod에서 5-1의 probe를 다시 실행하고, 프록시 로그를 봅니다.

```powershell
# 가장 최근 sbx-* 세션 Pod(egress 정책이 적용된 새 세션) 선택
$pod = (kubectl get pods -n $ns --sort-by=.metadata.creationTimestamp -o name |
    Where-Object { $_ -like 'pod/sbx-*' } | Select-Object -Last 1) -replace '^pod/', ''
# 5-1의 probe를 다시 실행해 Audit 모드에서의 HTTP 결과 확인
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
# V3에서 조회한 App Insights 앱 ID(새 창이면 다시 조회)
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

#### 5-4. Enforced로 전환

👁️ **설명**

같은 규칙으로 `Enforced` 정책을 따로 만들고 새 버전에 연결합니다. Audit 정책을 그대로 두면 되돌리기 쉽습니다.

🟢 **실행**

```powershell
# 같은 규칙으로 Enforced 모드 정책 egress-enforced를 별도 생성
Set-EgressPolicy egress-enforced Enforced @(New-EgressRule allow-github-api api.github.com)
```

`azure.yaml`의 `raiPolicyName` 끝을 `raiPolicies/egress-enforced`로 바꾼 뒤 배포하고 새 세션을 만듭니다.

🟢 **실행**

```powershell
# egress-enforced를 참조하도록 바꾼 azure.yaml로 새 버전 배포 후 버전 번호 확인
azd deploy agent-framework-agent-basic-responses-byoaks --no-prompt
azd env get-value AGENT_AGENT_FRAMEWORK_AGENT_BASIC_RESPONSES_BYOAKS_VERSION
# 새 세션으로 호출(모델 호출이 기본 Deny에 막혀 실패하는 것이 예상 결과)
azd ai agent invoke --new-session "Reply with exactly: EGRESS-ENFORCED-OK"
```

📋 **예상 출력**

버전은 3이 되고, 호출은 **실패합니다**(오류는 줄을 나누고 일부 생략했습니다).

```text
3
ERROR: agent failed (server_error): ("<class 'agent_framework_openai._chat_completion_client.OpenAIChatCompletionClient'> service failed to complete the prompt:
Error code: 403 - {'title': 'BYO AKS Egress Proxy policy denied the request', 'status': 403,
'detail': 'The effective Pod egress policy denied this request before forwarding it to the destination.', 'code': 'egress_policy_denied',
'source': 'BYO AKS Egress Proxy', 'method': 'POST', 'host': '<foundry-account>.services.ai.azure.com', 'path': '/openai/v1/chat/completions',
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
denied   https://example.com/         HTTP 403 b'{"title":"BYO AKS Egress Proxy policy denied the request","status":403,"detail":"The effective Pod egress policy denied this request before forwarding it to the destination.","code":"egress_policy_den'
{"timestamp":"2026-12-06T05:32:47.8772927Z","level":"Warning","serviceName":"foundry-egress-proxy",...,"message":"Egress Proxy rejected request: egress_policy_denied. Check the effective Pod policy rules and default action. statusCode: 403.",...}
```

템플릿 이름의 `-3-`이 버전 번호입니다. 허용 호스트는 200, 그 외 호스트는 **프록시가 직접 403을 돌려줍니다.** 5-3의 App Insights 명령을 다시 실행하면 같은 요청들이 `Deny | DefaultDeny`로 기록됩니다.

```text
05:32:47 | Deny | DefaultDeny |  | POST https://<foundry-account>.services.ai.azure.com/openai/v1/chat/completions
05:32:48 | Deny | DefaultDeny |  | POST https://agent365.svc.cloud.microsoft/observabilityService/tenants/<tenant-id>/otlp/agents/<agent-id>/traces
05:32:51 | Deny | DefaultDeny |  | GET https://settings.sdk.monitor.azure.com/AzMonSDKDynamicConfigurationChanges
05:33:01 | Deny | DefaultDeny |  | POST https://westus-0.in.applicationinsights.azure.com//v2.1/track
05:33:29 | Allow | MatchedAllowRule | allow-github-api | GET https://api.github.com/zen
05:33:29 | Deny | DefaultDeny |  | GET https://example.com/
```

#### 5-5. 에이전트에 필요한 호스트 허용

👁️ **설명**

5-3의 Audit 결과에서 에이전트 동작에 필요한 호스트를 허용 규칙으로 추가합니다. 에이전트 버전을 새로 만들지 않고 같은 정책(`egress-enforced`)만 고칩니다. 버전 3은 정책을 ID로 참조하므로, 고친 정책은 다음 새 세션부터 적용됩니다.

| 규칙 | 호스트(경로) | 용도 |
|---|---|---|
| `allow-foundry-model` | `<foundry-account>.services.ai.azure.com` (`/openai/*`) | 모델 호출 |
| `allow-appinsights-ingest` | `*.in.applicationinsights.azure.com` | App Insights 수집(지역 endpoint가 바뀔 수 있어 와일드카드) |
| `allow-azmon-sdk-settings` | `settings.sdk.monitor.azure.com` | Azure Monitor SDK 동적 설정 |
| `allow-agent365-otlp` | `agent365.svc.cloud.microsoft` | Agent 365 관측 trace |

🟢 **실행**

```powershell
# 같은 egress-enforced 정책에 모델·텔레메트리 호스트 허용 규칙을 추가해 덮어쓰고 규칙 이름만 출력
Set-EgressPolicy egress-enforced Enforced @(
    New-EgressRule allow-github-api api.github.com
    New-EgressRule allow-foundry-model "$acct.services.ai.azure.com" '/openai/*'
    New-EgressRule allow-appinsights-ingest '*.in.applicationinsights.azure.com'
    New-EgressRule allow-azmon-sdk-settings settings.sdk.monitor.azure.com
    New-EgressRule allow-agent365-otlp agent365.svc.cloud.microsoft
) | ConvertFrom-Json | ForEach-Object { $_.rules.name }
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

2, 3분 뒤 5-3의 App Insights 명령을 다시 실행하면, 이번 세션의 요청이 모두 새 규칙으로 허용된 것이 보입니다.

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
- `raiPolicyName`에 존재하지 않는 정책을 지정하면 `azd deploy`가 `The RAI policy '...' was not found`(HTTP 400)로 실패하고 새 버전이 만들어지지 않습니다. 판정 전에 버전 번호와 세션 Pod의 템플릿 이름(`tpl-...-<버전>-...`)을 확인하세요.

## 완료 체크포인트

| ID | 확인 기준 | 검증 결과 |
|---|---|---|
| V1 | `sbx-*` Pod가 `kata-vm-isolation`, sandbox 노드, 노드와 다른 guest 커널 | ✅ 통과 |
| V2 | 컨트롤러 로그 `InitializeSnapshotStorage Outcome=Succeeded`, 일시 중지 뒤 재개한 새 Pod에 마커 파일이 남음 | ✅ 통과 |
| V3 | trace ID로 `invoke_agent` request와 `chat gpt-oss-120b` dependency 조회 | ✅ 통과 |
| V4 | 확장 노드에 레이블·DaemonSet 자동 배치, 축소 뒤 sandbox 노드 1대로 복귀 | ✅ 통과 (주의사항 있음) |
| V5 | Audit에서 `example.com` 200과 `AuditWouldDeny`, Enforced에서 `example.com` HTTP 403과 `Deny`, 필요한 호스트 허용 뒤 새 세션 응답 정상 | ✅ 통과 (2026-12-06) |

- sandbox 노드 풀이 다시 1대다(`kubectl get nodes`).
- RAI 정책 `egress-audit`, `egress-enforced`는 Foundry 계정의 하위 리소스라 06장에서 계정과 함께 삭제됩니다. egress 통제를 계속 쓰지 않으려면 `work\sample\azure.yaml`의 `policies`를 지우고 다시 배포합니다.

## 트러블슈팅

| 증상 | 확인 명령 | 조치 |
| --- | --- | --- |
| `sbx-*` Pod의 `NODE`가 `<none>`이거나 `RUNTIMECLASS`가 `kata-vm-isolation`이 아니다 | `kubectl get pod <sbx-pod> -n <project-namespace> -o wide` | Pending이면 노드 배정을 기다립니다. sandbox 노드 레이블은 [02장 7)](02-provision-aks.md#7-sandbox-노드-레이블과-runtimeclass-확인)에서 확인합니다 |
| 컨트롤러 로그에 `InitializeSnapshotStorage Outcome=Degraded`가 5분마다 반복 | [03장 2)](03-provision-foundry.md#2-hosting-identity-workload-identity-storage와-blob-private-endpoint-생성)의 `netcheck` | 공용 IP·HTTP 403이면 Blob private endpoint, 사설 DNS 영역의 VNet 연결, DNS zone group을 확인합니다 |
| 16분이 지나도 자동 일시 중지가 안 된다 | 2)의 스냅샷 로그 명령 | 스냅샷 초기화가 성공했는지, 그 사이에 같은 세션을 호출하지 않았는지 확인합니다 |
| App Insights 조회 결과가 비어 있다 | 3)의 KQL에서 `ago(7d)` 범위와 `$tid` 값 | 수집 지연이 있으니 몇 분 뒤 다시 조회하고, trace ID가 정확한지 확인합니다 |
| `azd deploy`가 `The RAI policy '...' was not found`(HTTP 400) | `az rest --method get --url "$raiBase/<policy-name>?api-version=2026-09-01"` | 정책을 먼저 만들고, `raiPolicyName`이 계정 이름을 포함한 전체 ARM ID인지 확인합니다 |
| 정책 PUT이 `InvalidEgressRuleHost` | 규칙의 `match.host` | `https://`나 경로를 빼고 호스트만 넣습니다. 경로는 `match.path`로 지정합니다 |
| Enforced 뒤 호출이 `egress_policy_denied`(HTTP 403) | 오류 본문의 `host`·`path`, 5-3의 App Insights KQL | 필요한 호스트를 허용 규칙에 추가하고 `--new-session`으로 다시 호출합니다 |
| 정책을 바꿨는데 결과가 그대로다 | `kubectl get pod <sbx-pod> -n <project-namespace> -o jsonpath='{.metadata.labels}'` | 실행 중인 세션은 정책을 다시 읽지 않습니다. `--new-session`으로 새 세션을 만들고 템플릿 레이블의 버전 번호를 확인합니다 |
| 축소 뒤 기존 세션 호출이 `HTTP 503` | `kubectl get pods -n <project-namespace> -o wide` | 제거된 노드의 세션은 복구되지 않습니다. `--new-session`으로 새 세션을 만듭니다 |

이전 모듈: [04. 에이전트 배포와 호출](./04-deploy-invoke-agent.md) · 다음 모듈: [06. 회고, 트러블슈팅, 정리](./06-troubleshooting-cleanup.md)
