# 05. BYO AKS 추가 검증 — Kata 배치, 세션 스냅샷, App Insights, 스케일링

기본 배포와 호출이 동작하는 것을 확인했으니, 이번에는 "내 AKS에서 돌린다"는 점이 실제로 어떤 의미인지 4가지 관점에서 확인합니다.

| ID | 질문 | 판정 |
|---|---|---|
| V1 | 에이전트 세션 Pod가 정말 Kata VM 격리로, sandbox 노드에서 실행되는가? | ✅ 통과 |
| V2 | 유휴 세션이 Storage에 스냅샷으로 저장되고 복원되는가? | ✅ 통과 (Blob private endpoint 추가 후) |
| V3 | 호출 trace가 App Insights에 남는가? | ✅ 통과 |
| V4 | sandbox 노드 풀을 늘리고 줄이면 어떻게 되는가? | ✅ 통과 (주의사항 있음) |

이 장의 명령은 04장에 이어 `$repo\work\sample`에서 실행합니다(`azd`가 `azure.yaml`을 찾아야 하므로). 이 저장소의 스크립트와 kubeconfig는 `$repo`([02장 1절](02-provision-aks.md#1-샘플-클론)) 기준 경로로 지정합니다.

## V1. Kata VM 격리 배치

### 확인 도구: `Get-SandboxPlacement.ps1`

`kubectl get pods -A -o json`과 `kubectl get nodes -o json`을 합쳐 Pod마다 아래 3가지를 판정하는 스크립트를 만들었습니다(`scripts/lib/SandboxPlacement.psm1`, Pester 테스트 5개). 아직 노드에 배정되지 않은 Pending Pod는 `Pass=False`로 표시합니다.

- `NodeIsSandbox`: 노드에 `agents.ai.azure.com/sandbox-node=true` 레이블이 있는가
- `NodeIsKata`: 노드에 `kubernetes.azure.com/kata-vm-isolation=true`(또는 `kata-mshv-vm-isolation=true`) 레이블이 있는가
- `Pass`: 위 2개가 모두 참이고, Pod의 `runtimeClassName`에 `kata`가 들어 있는가

```powershell
$env:KUBECONFIG = "$repo\.azure\kubeconfig"
& "$repo\scripts\Get-SandboxPlacement.ps1" -Kubeconfig "$repo\.azure\kubeconfig" -Namespace <project-namespace>
```

### 실제 결과

```text
Pod                       RuntimeClass        NodeIsSandbox NodeIsKata Pass
foundry-project-2e27db61… (없음)              True          True       False
sbx-13d4400dc34c45fc96cc… kata-vm-isolation   True          True       True
```

- `sbx-*` Pod가 **에이전트 세션 Pod**입니다(컨테이너 3개: `foundry-sandbox-agent`, `sandbox-ingress`, `agent`). `runtimeClassName: kata-vm-isolation`으로 sandbox 노드에서 실행되므로 **Pass**입니다.
- `foundry-project-*` Pod는 프로젝트 단위 텔레메트리 collector입니다. 에이전트 코드를 실행하지 않으므로 runc로 실행되는 것이 정상이고, 스크립트에서는 `Pass=False`로 나오지만 판정 대상이 아닙니다. `foundry-system`의 Pod 16개도 모두 runc입니다.

세션 Pod의 스케줄링 조건과 RuntimeClass:

```powershell
kubectl get pod <sbx-pod> -n <project-namespace> -o jsonpath='{.spec.nodeSelector}'
kubectl get runtimeclass
```

```text
{"agents.ai.azure.com/sandbox-node":"true","kubernetes.azure.com/kata-vm-isolation":"true"}

NAME                HANDLER   AGE
kata-vm-isolation   kata      33m
runc                runc      33m
```

sandbox 노드 레이블(발췌). 노드 taint는 없었습니다.

```text
agents.ai.azure.com/sandbox-node=true
kubernetes.azure.com/agentpool=sandbox
kubernetes.azure.com/kata-vm-isolation=true
kubernetes.azure.com/os-sku-effective=AzureLinux3
```

### 커널 비교로 VM 격리 확인

레이블만으로는 부족하니, 세션 Pod 안에서 보이는 커널과 노드 커널을 비교했습니다.

```powershell
kubectl exec -n <project-namespace> <sbx-pod> -c agent -- uname -r
kubectl get node <sandbox-node> -o jsonpath='{.status.nodeInfo.kernelVersion}'
```

```text
6.18.58.mshv1-1.azl3   # 세션 Pod (guest VM 커널)
6.18.58.mshv2-1.azl3   # sandbox 노드 (host 커널)
```

커널 빌드가 서로 다릅니다. 세션 Pod는 노드 커널을 공유하지 않고 별도의 경량 VM(Pod Sandboxing) 안에서 실행됩니다.

**판정: ✅ 통과.** 에이전트 세션 Pod는 `kata-vm-isolation` RuntimeClass로 sandbox 노드에서 실행되고, 노드와 다른 guest 커널을 사용합니다.

> 참고: sandbox 노드에 taint가 없어서 `foundry-system` 컴포넌트와 project collector(runc)도 같은 노드에서 실행됩니다. 이 테스트에서는 system 풀 노드에 Foundry Pod가 하나도 없었습니다.

## V2. 세션 스냅샷과 복원

### 첫 시도: 스냅샷 Storage 초기화 실패

V4를 진행하던 중 `foundry-controller` 로그에서 다음 경고가 5분마다 반복되는 것을 발견했습니다.

```text
Operation=InitializeSnapshotStorage Outcome=Degraded FailureType=SandboxInfraException RetryIntervalSeconds=300.
Snapshot storage initialization failed; check Blob permissions and network configuration.
New automatic suspends are skipped and explicit suspend/resume are unavailable until initialization succeeds.
```

원인을 차례로 확인했습니다.

1. Storage 계정 상태: `publicNetworkAccess=Disabled`이고 private endpoint가 0개였습니다.
2. 템플릿(`infra/*.bicep`)에는 `publicNetworkAccess` 설정이 없습니다. 구독에 할당된 Azure Policy를 보니 **관리 그룹 정책 `StorageAccount_PublicNetwork_Modify`(Modify 효과)** 가 Storage 생성 시 공용 네트워크 접근을 강제로 끄고 있었습니다.

   ```powershell
   az policy state list --resource <storage-account-resource-id> -o json
   ```

   ```text
   Compliant | modify | StorageAccount_PublicNetwork_Modify    | <management-group-policy-assignment>
   Compliant | modify | StorageAccount_DisableLocalAuth_Modify  | <management-group-policy-assignment>
   ```

3. 클러스터 안에서 Blob 엔드포인트를 호출해 보니 공용 IP로 해석되고 **HTTP 403**이 반환되었습니다.

   ```powershell
   kubectl run netcheck --rm -i --restart=Never --image=mcr.microsoft.com/azurelinux/base/core:3.0 `
     --overrides='{"spec":{"nodeSelector":{"kubernetes.azure.com/agentpool":"nodepool1"}}}' --command -- `
     sh -c "getent hosts <storage-account>.blob.core.windows.net; curl -s -o /dev/null -w 'HTTP %{http_code}\n' 'https://<storage-account>.blob.core.windows.net/?comp=list'"
   ```

   ```text
   20.209.46.129   blob.sel22prdstrz05a.trafficmanager.net <storage-account>.blob.core.windows.net ...
   HTTP 403
   ```

BYO AKS 개념 문서의 공동 운영 모델에서도 "Virtual networks, DNS, routes, firewalls, and **private endpoints**"는 고객 책임입니다. 조직 정책으로 Storage 공용 접근이 막혀 있는 구독이라면 **Blob private endpoint를 직접 만들어야 스냅샷이 동작합니다.** 이 상태에서는 자동 일시 중지(auto-suspend)가 건너뛰어지므로, 유휴 세션도 계속 노드 자원을 차지합니다.

### 해결: Blob private endpoint 추가

AKS가 만든 VNet(`MC_*` 리소스 그룹)의 `aks-subnet`에 Blob private endpoint를 만들고, `privatelink.blob.core.windows.net` 사설 DNS 영역을 VNet에 연결했습니다. 공용 접근은 그대로 `Disabled`이므로 정책과도 충돌하지 않습니다.

```powershell
$rg = 'rg-foundry-byoaks-krc'
$mc = az aks show -g $rg -n aks-foundry-byoaks-krc --query nodeResourceGroup -o tsv
$vnetId = az network vnet list -g $mc --query [0].id -o tsv
$stId = az storage account show -g $rg -n <storage-account> --query id -o tsv

az network private-dns zone create -g $rg -n privatelink.blob.core.windows.net
az network private-dns link vnet create -g $rg -z privatelink.blob.core.windows.net -n link-aks-vnet -v $vnetId -e false
az network private-endpoint create -g $rg -n pe-<storage-account>-blob -l koreacentral `
  --subnet "$vnetId/subnets/aks-subnet" --private-connection-resource-id $stId --group-id blob --connection-name pec-blob
az network private-endpoint dns-zone-group create -g $rg --endpoint-name pe-<storage-account>-blob -n default `
  --private-dns-zone privatelink.blob.core.windows.net --zone-name blob
```

생성에 약 3분이 걸렸습니다. 같은 `netcheck`를 다시 실행하면 사설 IP로 해석되고, 응답이 403(네트워크 차단)에서 409(인증 필요)로 바뀝니다.

```text
10.224.0.6      <storage-account>.privatelink.blob.core.windows.net <storage-account>.blob.core.windows.net
HTTP 409
```

컨트롤러는 다음 재시도(5분 주기)에서 바로 초기화에 성공했습니다.

```text
08:35:30 Operation=InitializeSnapshotStorage Outcome=Succeeded Snapshot lifecycle operations are enabled.
```

> 직접 만든 private endpoint와 DNS 영역은 azd가 만든 리소스 그룹(`rg-foundry-byoaks-krc`)에 두었으므로, 정리 시 함께 삭제됩니다. 이번 검증에서는 `azd down --purge`가 리소스 그룹 전체를 지웠습니다([06장 3절](06-troubleshooting-cleanup.md#3-정리)).

### 확인 도구: `Get-SessionSnapshot.ps1`

Storage 공용 접근이 막혀 있어 내 PC에서는 `az storage blob list`를 실행할 수 없습니다. 그래서 스크립트는 아래 3가지 근거를 모읍니다.

1. `foundry-node-agent`·`foundry-controller` 로그의 스냅샷 이벤트(`SnapshotCapture`, `SnapshotRestore`, `AutoSuspend*` 등)
2. Azure Monitor의 Blob `Transactions` 메트릭(ApiName별)
3. Blob 목록(`--auth-mode login`) — 데이터 플레인에 접근할 수 있는 환경에서만 출력하고, 접근할 수 없으면 경고만 남깁니다.

```powershell
& "$repo\scripts\Get-SessionSnapshot.ps1" -StorageAccount <storage-account> -ResourceGroup rg-foundry-byoaks-krc `
  -Since ([datetime]'2026-12-05T08:50:00Z') -Kubeconfig "$repo\.azure\kubeconfig"
```

### 테스트 시나리오

대화 기억(MAGNOLIA)은 Foundry conversation에 저장되므로, 그것만으로는 세션 Pod의 상태가 복원되었는지 알 수 없습니다. 그래서 **세션 홈 디렉터리(`/home/session`)에 마커 파일을 써 두고, 일시 중지 → 재개 뒤 새 Pod에 파일이 남아 있는지** 함께 확인했습니다.

세션 Pod 구조를 보면 `/home/session`은 6.4 GiB raw block PVC(`home-device`)를 guest VM 안에서 ext4로 마운트한 볼륨입니다. 이 볼륨이 스냅샷 대상입니다.

```text
/dev/foundry-home  6.3G  1.7M  5.9G   1% /home/session
```

1. 새 세션으로 호출(08:38:25Z): `Remember the test word MAGNOLIA.` → `Acknowledged: MAGNOLIA.`
2. 마커 파일 작성(08:38:50Z):

   ```powershell
   kubectl exec -n <project-namespace> <sbx-pod> -c agent -- sh -c 'echo "V2-MARKER MAGNOLIA $(date -u +%Y-%m-%dT%H:%M:%SZ) host=$(hostname)" > /home/session/v2-marker.txt'
   ```

3. 아무것도 하지 않고 대기 → **08:54:25Z에 자동 일시 중지**(마지막 호출 후 약 16분, 기준 900초 + 1분 주기 sweep)
4. 같은 세션 ID와 conversation ID로 재호출(08:55:25Z): `What test word did I ask you to remember?`
5. 새 Pod에서 마커 파일 확인

### 실제 결과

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

6.4 GiB 볼륨이 **27,317바이트**로 압축되어 Blob에 업로드되었고, 세션 Pod는 삭제되었습니다.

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

호출 응답(클라이언트 기준 12.5초):

```text
[agent-framework-agent-basic-responses-byoaks] MAGNOLIA.
```

새 Pod의 마커 파일:

```text
sbx-0f52e0f74d2a4eb7aae8eb5687-6683b0f7ba404a8ed746fd496c5755g5        # 현재 Pod (새로 생성)
V2-MARKER MAGNOLIA 2026-12-05T08:38:50Z host=sbx-...-6683b0f7ba404a8ed746fd496c56nhc7   # 이전 Pod에서 쓴 내용
```

Blob `Transactions` 메트릭(5분 단위, ApiName별)에도 초기화(`CreateContainer`, `ListContainers`)와 스냅샷·복원(`PutBlob`, `GetBlob`, `DeleteBlob`) 트랜잭션이 기록되었습니다.

```text
08:35  CreateContainer 2, ListContainers 2, ListBlobs 3, PutBlob 2, GetBlob 1
08:55  PutBlob 3, GetBlob 3, DeleteBlob 1, ListContainers 1
```

**판정: ✅ 통과 (private endpoint 추가 후).** 유휴 900초가 지나면 세션이 자동으로 일시 중지되고 `/home/session` 볼륨이 Blob에 스냅샷으로 저장됩니다. 같은 세션으로 다시 호출하면 약 9초 안에 새 Pod가 만들어지고 스냅샷이 복원되어, 이전 Pod에서 쓴 파일이 그대로 남아 있습니다. 단, Storage 공용 접근이 막힌 환경에서는 **Blob private endpoint와 사설 DNS가 없으면 스냅샷 자체가 동작하지 않습니다.**

## V3. App Insights 트레이스

### 확인 도구: `Get-AgentTelemetry.ps1`

`az monitor app-insights query`로 `requests`, `dependencies`, `traces`의 건수와 최근 항목을 조회합니다. `-TraceId`를 주면 `invoke` 출력의 `Trace ID`(= App Insights `operation_Id`)로 범위를 좁힙니다.

```powershell
& "$repo\scripts\Get-AgentTelemetry.ps1" -ResourceGroup rg-foundry-byoaks-krc -AppInsights <app-insights-name> -Minutes 120
& "$repo\scripts\Get-AgentTelemetry.ps1" -ResourceGroup rg-foundry-byoaks-krc -AppInsights <app-insights-name> -Minutes 300 `
    -TraceId <turn1-trace-id>,<turn2-trace-id>
```

### 실제 결과

04장의 ORCHID 멀티턴 호출 2건을 trace ID로 조회한 결과입니다.

```text
== Item counts (last 300 min)
itemType   Count
dependency    32
trace          8
request        2

== Latest 10 requests
timestamp            name         resultCode duration  operation_Id                     cloud_RoleName
2026-12-05 08:07:08  invoke_agent 0           2212.36  626e6ed390b99b777ac3f55518e2092d agentsv2
2026-12-05 08:06:24  invoke_agent 0          33489.47  7b1d998017cb4c53776aad9f902103ac agentsv2
```

`requests`의 `duration`이 04장의 클라이언트 측정값(cold 33.6초, warm 2.4초)과 맞습니다.

하나의 호출(V2의 MAGNOLIA 첫 턴)을 span 단위로 펼쳐 보면 다음과 같습니다.

```kusto
union requests, dependencies
| where timestamp > ago(60m) and operation_Id == '<trace-id>'
| order by timestamp asc
| project itemType, name, type, target, duration, cloud_RoleName
```

```text
request    | invoke_agent                 |        |                                  | 11030 ms | agentsv2
dependency | GET                          | HTTP   | 100.64.100.2                     |    97 ms | agent-framework-agent-basic-responses-byoaks
dependency | GET / POST (반복)            | HTTP   | <account>.services.ai.azure.com  | 65~124 ms| agent-framework-agent-basic-responses-byoaks
dependency | invoke_agent <agent-run-id>  | InProc |                                  |  1092 ms | agent-framework-agent-basic-responses-byoaks
dependency | chat gpt-oss-120b            | InProc |                                  |  1085 ms | agent-framework-agent-basic-responses-byoaks
```

- 루트 `request`(`invoke_agent`, role `agentsv2`)는 Foundry Agent Service 쪽 span이고, 하위 `dependency`는 AKS 세션 Pod 안의 에이전트 컨테이너(role = 에이전트 이름)가 보낸 span입니다. **같은 operation_Id로 플랫폼 span과 내 클러스터에서 실행된 컨테이너 span이 하나의 트레이스로 연결됩니다.**
- 모델 호출은 `chat gpt-oss-120b`(InProc, GenAI semantic convention) span으로 기록되었습니다. 04장 로그의 `No eligible genAI spans to export` 메시지와 무관하게 App Insights에는 모델 호출 span이 남았습니다.
- `100.64.100.2`는 세션 Pod 안에서 보이는 로컬 프록시 주소로 보이며, `<account>.services.ai.azure.com` 호출은 대화(conversation) 저장·조회 API입니다.
- 주의: V4에서 HTTP 503으로 실패한 호출도 `requests`에는 `resultCode=0`으로 기록되었습니다. 실패 여부는 `resultCode`만 보지 말고 duration과 클라이언트 오류를 함께 확인하세요.

**판정: ✅ 통과.** 호출마다 `invoke_agent` 루트 request가 생기고, 같은 trace에 모델 호출 dependency(`chat gpt-oss-120b`)가 함께 기록됩니다.

## V4. sandbox 노드 풀 스케일링

### 1→2 확장

```powershell
az aks nodepool scale -g rg-foundry-byoaks-krc --cluster-name aks-foundry-byoaks-krc -n sandbox --node-count 2
kubectl get nodes -L agents.ai.azure.com/sandbox-node,kubernetes.azure.com/kata-vm-isolation,kubernetes.azure.com/agentpool
kubectl get ds -n foundry-system
```

실제 결과(확장 완료까지 **134초**):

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

### 새 세션 배치 관찰

새 세션 2개를 만들고 배치를 확인했습니다.

```powershell
azd ai agent invoke --new-session "V4 placement test 1. Reply with OK."
azd ai agent invoke --new-session "V4 placement test 2. Reply with OK."
& "$repo\scripts\Get-SandboxPlacement.ps1" -Kubeconfig "$repo\.azure\kubeconfig" -Namespace <project-namespace>
```

```text
Pod                       Node                              RuntimeClass       Pass
sbx-13d4400dc34c45fc96cc  aks-sandbox-21153894-vmss000000   kata-vm-isolation  True   # V1 세션
sbx-36b54755e70d4710b90b  aks-sandbox-21153894-vmss000001   kata-vm-isolation  True   # 새 세션 1
sbx-5e77db01b127435aa002  aks-sandbox-21153894-vmss000001   kata-vm-isolation  True   # 새 세션 2
```

이번 관찰에서는 새 세션 2개가 모두 새 노드에 배치되었습니다(덜 사용된 노드를 고르는 기본 스케줄러 동작으로 보이며, 배치를 보장하는 것은 아닙니다). 두 세션 모두 후속 호출에 `OK`로 응답했습니다(warm, 약 3초).

### 2→1 축소와 주의사항

```powershell
az aks nodepool scale -g rg-foundry-byoaks-krc --cluster-name aks-foundry-byoaks-krc -n sandbox --node-count 1
```

축소는 **314초**가 걸렸고, 제거된 노드는 `vmss000001`이었습니다. 그 노드에 있던 세션 Pod 2개는 **다른 노드로 다시 생성되지 않았습니다.** 제거된 세션으로 다시 호출하면 2분 뒤에도 계속 실패했습니다.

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

새 세션(`--new-session`)은 남은 노드에서 정상 동작했습니다(cold, infra 9.0초). 첫 배포 때(28.5초)보다 짧은 이유는 이미지가 이미 노드에 캐시되어 있기 때문으로 보입니다.

**판정: ✅ 통과 (주의사항 있음).** 확장된 노드는 레이블과 DaemonSet이 자동으로 갖춰지고, 새 세션이 그 노드에서 Kata로 실행됩니다. 그러나 **축소로 노드가 제거되면 그 노드의 활성 세션은 사라지고 해당 세션 ID로는 HTTP 503이 반환됩니다.** 운영에서는 다음을 고려하세요.

- sandbox 풀 축소 전 노드를 cordon/drain하거나 세션이 유휴 상태가 된 뒤 축소합니다.
- 클라이언트는 503을 받으면 `--new-session`(새 세션)으로 재시도하도록 만듭니다.
- 이 축소 테스트는 스냅샷 Storage가 아직 초기화되지 않은 상태(V2의 private endpoint 추가 전)에서 진행했습니다. 스냅샷은 일시 중지 시점에만 만들어지므로, 스냅샷이 동작하더라도 한 번도 일시 중지되지 않은 활성 세션은 노드와 함께 상태를 잃을 것으로 보입니다. 이 경우는 따로 검증하지 않았습니다.

## 다음 단계

실습 중 겪은 문제와 해결, BYO AKS 제약, 리소스 정리는 [06. 트러블슈팅과 정리](06-troubleshooting-cleanup.md)에 있습니다.
