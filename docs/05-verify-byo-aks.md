# 05. BYO AKS 추가 검증 — Kata 배치, 세션 스냅샷, App Insights, 스케일링, egress 통제

> 기본 배포와 호출이 동작하는 것을 확인했으니, 이번에는 "내 AKS에서 돌린다"는 점이 실제로 어떤 의미인지 5가지 관점(V1\~V5)에서 확인합니다. 각 검증은 이 저장소의 확인 스크립트와 `kubectl`, `az` 명령으로 근거를 남깁니다.
>
> 공식 문서: [Hosted agents on your own AKS cluster (preview)](https://learn.microsoft.com/en-us/azure/foundry/agents/concepts/hosted-agent-own-aks)


## 목표

이 모듈을 완료하면 다음을 할 수 있습니다.

- 에이전트 세션 Pod가 Kata VM 격리로 sandbox 노드에서 실행되는지 레이블과 커널 비교로 확인할 수 있습니다.
- 유휴 세션이 Blob 스냅샷으로 저장되고 복원되는 과정을 로그와 메트릭으로 추적할 수 있습니다.
- Storage 공용 접근이 막힌 구독에서 Blob private endpoint가 왜 필요한지 설명할 수 있습니다.
- 호출 trace를 App Insights에서 플랫폼 span과 컨테이너 span으로 나누어 읽을 수 있습니다.
- sandbox 노드 풀 확장·축소가 세션에 주는 영향을 설명할 수 있습니다.
- egress 정책을 Audit에서 Enforced로 바꾸며 허용·차단을 확인하고, 에이전트에 필요한 호스트를 찾아 허용할 수 있습니다.

| ID | 질문 | 판정 |
|---|---|---|
| V1 | 에이전트 세션 Pod가 정말 Kata VM 격리로, sandbox 노드에서 실행되는가? | ✅ 통과 |
| V2 | 유휴 세션이 Storage에 스냅샷으로 저장되고 복원되는가? | ✅ 통과 (Blob private endpoint 추가 후) |
| V3 | 호출 trace가 App Insights에 남는가? | ✅ 통과 |
| V4 | sandbox 노드 풀을 늘리고 줄이면 어떻게 되는가? | ✅ 통과 (주의사항 있음) |
| V5 | egress 정책으로 에이전트의 외부 호출을 기록(Audit)하고 차단(Enforced)할 수 있는가? | ✅ 통과 (모델·텔레메트리 호스트 허용 필요) |

## 예상 소요 시간

85분 (V2의 유휴 대기 약 16분, private endpoint 생성 약 3분, V4의 확장 134초·축소 314초, V5의 배포 2회와 App Insights 수집 대기 포함)

## 시작 전 상태

- [04. 에이전트 배포와 호출](04-deploy-invoke-agent.md)의 완료 체크포인트를 모두 통과했다.
- 04장 7) 로그 스트림에 나온 두 호출의 `trace-id`(또는 04장 8) `azd ai agent invoke` 출력의 `Trace ID`)를 적어 두었다.
- 03·04장 변수(`$rg`, `$aks`, `$acct`, `$st`, `$appi`, `$projEp`, `$projNs`)가 현재 셸에 있다. 새 창이면 아래 0.으로 복구합니다.
- 이 장의 명령은 04장에 이어 `$repo\work\sample`에서 실행합니다(`azd`가 `azure.yaml`을 찾아야 하므로). 이 저장소의 스크립트와 kubeconfig는 `$repo`([02장 1)](02-provision-aks.md#1-샘플-클론과-repo-지정)) 기준 경로로 지정합니다.


## 태그 범례

| 태그 | 의미 |
|------|------|
| 🟢 **실행** | 직접 입력하거나 수행하는 단계 |
| 👁️ **설명** | 왜 이 단계를 하는지 이해하기 위한 읽기 전용 안내 |
| 📋 **예상 출력** | 2026-12-05(V5는 2026-12-06) 검증 때 실제로 나온 출력(가림 처리)이며, 결과를 비교하는 기준. 당시 환경은 azd로 만들었으므로 계정·Storage 이름은 `<foundry-account>`·`<storage-account>`로 가렸습니다 |
| ⚠️ **주의** | 비용, 순서, 권한, 해석 제한 안내 |


## 진행 순서

1. V1: 세션 Pod의 RuntimeClass, 노드 레이블, 커널을 확인합니다.
2. V2: 스냅샷 Storage 초기화 상태를 확인하고, 필요하면 Blob private endpoint를 추가한 뒤 일시 중지·재개를 관찰합니다.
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
# 선택한 환경의 AKS 리소스 ID와 프로젝트 Pod 상태 확인
azd env get-value AKS_RESOURCE_ID
kubectl get pods -n $projNs
```

📋 **예상 출력**

- `AKS_RESOURCE_ID`가 `.../managedClusters/aks-foundry-byoaks-krc`로 끝납니다.
- 프로젝트 namespace에 `foundry-project-*` Pod와 04장에서 만든 `sbx-*` Pod가 보입니다. `sbx-*` Pod가 없으면 `azd ai agent invoke --new-session "hello"`로 새 세션을 만듭니다.

</details>

### 1) V1. Kata VM 격리 배치

#### 세션 Pod의 노드와 RuntimeClass

👁️ **설명**

에이전트 세션 Pod(`sbx-*`)가 어느 노드에서 어떤 RuntimeClass로 실행되는지 확인합니다. RuntimeClass가 `kata-vm-isolation`이면 Kata VM 격리(Pod Sandboxing)로 실행된다는 뜻입니다.

🟢 **실행**

```powershell
# kubectl이 BYO AKS 클러스터를 바라보도록 kubeconfig 지정
$env:KUBECONFIG = "$repo\.azure\kubeconfig"
# 프로젝트 Pod별 상태, 배치된 노드, RuntimeClass를 열로 골라 출력
kubectl get pods -n $projNs -o 'custom-columns=NAME:.metadata.name,STATUS:.status.phase,NODE:.spec.nodeName,RUNTIMECLASS:.spec.runtimeClassName'
```

📋 **예상 출력**

당시에는 같은 값을 `kubectl get pods -o json`으로 확인했습니다. 아래는 그 값을 이 명령의 출력 형식으로 옮긴 것입니다.

```text
NAME                                                              STATUS    NODE                              RUNTIMECLASS
foundry-project-2e27db61126e2c81aba6f11d-6bf5fac70dc1-758f4k9wf   Running   aks-sandbox-21153894-vmss000000   <none>
sbx-13d4400dc34c45fc96cc48754e-43a2512049e5292594fd7994ba8hzwbg   Running   aks-sandbox-21153894-vmss000000   kata-vm-isolation
```

- `sbx-*` Pod가 **에이전트 세션 Pod**입니다(컨테이너 3개: `foundry-sandbox-agent`, `sandbox-ingress`, `agent`). RuntimeClass가 `kata-vm-isolation`입니다.
- `foundry-project-*` Pod는 프로젝트 단위 텔레메트리 collector입니다. 에이전트 코드를 실행하지 않으므로 RuntimeClass가 없는(`<none>`, 기본 runc) 것이 정상이고 판정 대상이 아닙니다. `foundry-system`의 Pod 16개도 모두 runc입니다.
- `NODE`가 `<none>`이면 아직 노드에 배정되지 않은 Pending 상태입니다.

#### 노드 레이블 확인

👁️ **설명**

위에서 본 `NODE`가 sandbox 노드이면서 Kata 노드인지 레이블로 확인합니다.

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

세션 Pod 판정 기준은 다음 3가지이며, `sbx-*` Pod는 모두 만족했습니다.

- Pod의 `RUNTIMECLASS`가 `kata-vm-isolation`이다.
- 그 Pod의 `NODE`가 `SANDBOX-NODE=true`이다(`agents.ai.azure.com/sandbox-node`).
- 그 Pod의 `NODE`가 `KATA-VM-ISOLATION=true`이다(`kubernetes.azure.com/kata-vm-isolation`. 클러스터에 따라 `kubernetes.azure.com/kata-mshv-vm-isolation`일 수 있습니다).

#### 스케줄링 조건과 RuntimeClass

🟢 **실행**

```powershell
# 세션 Pod가 어떤 노드 레이블을 요구하는지 nodeSelector 확인
kubectl get pod <sbx-pod> -n $projNs -o jsonpath='{.spec.nodeSelector}'
# 클러스터에 등록된 RuntimeClass와 handler(kata/runc) 확인
kubectl get runtimeclass
```

📋 **예상 출력**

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

#### 커널 비교로 VM 격리 확인

👁️ **설명**

레이블만으로는 부족하니, 세션 Pod 안에서 보이는 커널과 노드 커널을 비교합니다.

🟢 **실행**

```powershell
# 세션 Pod의 agent 컨테이너 안에서 보이는 커널(guest VM) 버전
kubectl exec -n $projNs <sbx-pod> -c agent -- uname -r
# 같은 Pod가 올라간 sandbox 노드의 커널(host) 버전
kubectl get node <sandbox-node> -o jsonpath='{.status.nodeInfo.kernelVersion}'
```

📋 **예상 출력**

```text
6.18.58.mshv1-1.azl3   # 세션 Pod (guest VM 커널)
6.18.58.mshv2-1.azl3   # sandbox 노드 (host 커널)
```

커널 빌드가 서로 다릅니다. 세션 Pod는 노드 커널을 공유하지 않고 별도의 경량 VM(Pod Sandboxing) 안에서 실행됩니다.

**판정: ✅ 통과.** 에이전트 세션 Pod는 `kata-vm-isolation` RuntimeClass로 sandbox 노드에서 실행되고, 노드와 다른 guest 커널을 사용합니다.

⚠️ **주의**

sandbox 노드에 taint가 없어서 `foundry-system` 컴포넌트와 project collector(runc)도 같은 노드에서 실행됩니다. 이 테스트에서는 system 풀 노드에 Foundry Pod가 하나도 없었습니다.

### 2) V2. 세션 스냅샷과 복원

#### 첫 시도: 스냅샷 Storage 초기화 실패

👁️ **설명**

V4를 진행하던 중 `foundry-controller` 로그에서 다음 경고가 5분마다 반복되는 것을 발견했습니다. 먼저 내 환경에서도 같은 경고가 나오는지 확인합니다.

🟢 **실행**

```powershell
# foundry-controller Pod를 찾아 최근 30분 로그에서 스냅샷 Storage 초기화 결과만 추출
kubectl get pods -n foundry-system -o name | Where-Object { $_ -match 'foundry-controller' } | ForEach-Object {
  kubectl logs -n foundry-system $_ --all-containers --since=30m | Select-String InitializeSnapshotStorage
}
```

📋 **예상 출력**

Storage 공용 접근이 막힌 구독에서 2026-12-05에 나온 경고입니다.

```text
Operation=InitializeSnapshotStorage Outcome=Degraded FailureType=SandboxInfraException RetryIntervalSeconds=300.
Snapshot storage initialization failed; check Blob permissions and network configuration.
New automatic suspends are skipped and explicit suspend/resume are unavailable until initialization succeeds.
```

`Outcome=Succeeded`만 보이면 아래 private endpoint 절을 건너뛰고 [테스트 시나리오](#테스트-시나리오)로 갑니다.

#### 원인 확인

👁️ **설명**

원인을 차례로 확인했습니다.

1. Storage 계정 상태: `publicNetworkAccess=Disabled`이고 private endpoint가 0개였습니다.
2. 03장 2)의 `az storage account create`에는 `publicNetworkAccess` 설정이 없습니다(azd 템플릿 `infra/*.bicep`도 마찬가지). 구독에 할당된 Azure Policy를 보니 **관리 그룹 정책 `StorageAccount_PublicNetwork_Modify`(Modify 효과)** 가 Storage 생성 시 공용 네트워크 접근을 강제로 끄고 있었습니다.
3. 클러스터 안에서 Blob 엔드포인트를 호출해 보니 공용 IP로 해석되고 **HTTP 403**이 반환되었습니다.

🟢 **실행**

정책 상태 확인:

```powershell
# Storage 계정에 적용된 Azure Policy 평가 결과(효과·준수 상태) 조회
az policy state list --resource (az storage account show -g $rg -n $st --query id -o tsv) -o json
```

📋 **예상 출력**

```text
Compliant | modify | StorageAccount_PublicNetwork_Modify    | <management-group-policy-assignment>
Compliant | modify | StorageAccount_DisableLocalAuth_Modify  | <management-group-policy-assignment>
```

🟢 **실행**

클러스터 안에서 Blob 엔드포인트 확인:

```powershell
# system 풀(nodepool1)에 일회용 Pod를 띄워 Blob 호스트의 DNS 해석 결과와 HTTP 응답 코드 확인
# --rm으로 실행이 끝나면 Pod는 자동 삭제
kubectl run netcheck --rm -i --restart=Never --image=mcr.microsoft.com/azurelinux/base/core:3.0 `
  --overrides='{"spec":{"nodeSelector":{"kubernetes.azure.com/agentpool":"nodepool1"}}}' --command -- `
  sh -c "getent hosts $st.blob.core.windows.net; curl -s -o /dev/null -w 'HTTP %{http_code}\n' 'https://$st.blob.core.windows.net/?comp=list'"
```

📋 **예상 출력**

```text
20.209.46.129   blob.sel22prdstrz05a.trafficmanager.net <storage-account>.blob.core.windows.net ...
HTTP 403
```

⚠️ **주의**

BYO AKS 개념 문서의 공동 운영 모델에서도 "Virtual networks, DNS, routes, firewalls, and **private endpoints**"는 고객 책임입니다. 조직 정책으로 Storage 공용 접근이 막혀 있는 구독이라면 **Blob private endpoint를 직접 만들어야 스냅샷이 동작합니다.** 이 상태에서는 자동 일시 중지(auto-suspend)가 건너뛰어지므로, 유휴 세션도 계속 노드 자원을 차지합니다.

#### 해결: Blob private endpoint 추가

👁️ **설명**

AKS가 만든 VNet(`MC_*` 리소스 그룹)의 `aks-subnet`에 Blob private endpoint를 만들고, `privatelink.blob.core.windows.net` 사설 DNS 영역을 VNet에 연결합니다. 공용 접근은 그대로 `Disabled`이므로 정책과도 충돌하지 않습니다.

🟢 **실행**

```powershell
# AKS 노드 리소스 그룹(MC_*)을 찾아 그 안의 AKS VNet ID 조회
$mc = az aks show -g $rg -n $aks --query nodeResourceGroup -o tsv
$vnetId = az network vnet list -g $mc --query [0].id -o tsv
# private endpoint 대상이 될 스냅샷 Storage 계정의 리소스 ID 조회
$stId = az storage account show -g $rg -n $st --query id -o tsv

# Blob용 사설 DNS 영역 생성 후 AKS VNet에 연결(-e false: 자동 등록 끔)
az network private-dns zone create -g $rg -n privatelink.blob.core.windows.net
az network private-dns link vnet create -g $rg -z privatelink.blob.core.windows.net -n link-aks-vnet -v $vnetId -e false
# aks-subnet에 Storage의 blob 하위 리소스를 가리키는 private endpoint 생성
az network private-endpoint create -g $rg -n "pe-$st-blob" -l koreacentral `
  --subnet "$vnetId/subnets/aks-subnet" --private-connection-resource-id $stId --group-id blob --connection-name pec-blob
# DNS zone group으로 private endpoint의 사설 IP A 레코드를 DNS 영역에 자동 등록
az network private-endpoint dns-zone-group create -g $rg --endpoint-name "pe-$st-blob" -n default `
  --private-dns-zone privatelink.blob.core.windows.net --zone-name blob
```

📋 **예상 출력**

생성에 약 3분이 걸렸습니다. 같은 `netcheck`를 다시 실행하면 사설 IP로 해석되고, 응답이 403(네트워크 차단)에서 409(인증 필요)로 바뀝니다.

```text
10.224.0.6      <storage-account>.privatelink.blob.core.windows.net <storage-account>.blob.core.windows.net
HTTP 409
```

컨트롤러는 다음 재시도(5분 주기)에서 바로 초기화에 성공했습니다.

```text
08:35:30 Operation=InitializeSnapshotStorage Outcome=Succeeded Snapshot lifecycle operations are enabled.
```

⚠️ **주의**

직접 만든 private endpoint와 DNS 영역은 실습 리소스 그룹(`$rg`)에 두었으므로, 리소스 그룹을 지울 때 함께 삭제됩니다([06장 2)](06-troubleshooting-cleanup.md#2-리소스-그룹-삭제와-foundry-계정-purge)). private endpoint는 시간당 요금이 붙습니다.

#### 확인 도구: `Get-SessionSnapshot.ps1`

👁️ **설명**

Storage 공용 접근이 막혀 있어 내 PC에서는 `az storage blob list`를 실행할 수 없습니다. 그래서 스크립트는 아래 3가지 근거를 모읍니다.

1. `foundry-node-agent`·`foundry-controller` 로그의 스냅샷 이벤트(`SnapshotCapture`, `SnapshotRestore`, `AutoSuspend*` 등)
2. Azure Monitor의 Blob `Transactions` 메트릭(ApiName별)
3. Blob 목록(`--auth-mode login`) — 데이터 플레인에 접근할 수 있는 환경에서만 출력하고, 접근할 수 없으면 경고만 남깁니다.

`-Since`는 UTC 기준입니다. 아래 테스트 시나리오를 시작하기 직전 시각을 넣습니다.

🟢 **실행**

```powershell
# -Since(UTC) 이후의 스냅샷 로그 이벤트, Blob 트랜잭션 메트릭, Blob 목록을 모아 출력
& "$repo\scripts\Get-SessionSnapshot.ps1" -StorageAccount $st -ResourceGroup $rg `
  -Since ([datetime]'2026-12-05T08:50:00Z') -Kubeconfig "$repo\.azure\kubeconfig"
```

📋 **예상 출력**

- 시나리오를 진행하기 전에는 이벤트가 거의 없습니다. 시나리오가 끝난 뒤 다시 실행하면 아래 [실제 결과](#실제-결과)의 일시 중지·재개 이벤트와 메트릭이 나옵니다.

#### 테스트 시나리오

👁️ **설명**

대화 기억(MAGNOLIA)은 Foundry conversation에 저장되므로, 그것만으로는 세션 Pod의 상태가 복원되었는지 알 수 없습니다. 그래서 **세션 홈 디렉터리(`/home/session`)에 마커 파일을 써 두고, 일시 중지 → 재개 뒤 새 Pod에 파일이 남아 있는지** 함께 확인합니다.

세션 Pod 구조를 보면 `/home/session`은 6.4 GiB raw block PVC(`home-device`)를 guest VM 안에서 ext4로 마운트한 볼륨입니다. 이 볼륨이 스냅샷 대상입니다.

```text
/dev/foundry-home  6.3G  1.7M  5.9G   1% /home/session
```

검증 때 진행한 순서입니다.

1. 새 세션으로 호출(08:38:25Z): `Remember the test word MAGNOLIA.` → `Acknowledged: MAGNOLIA.`
2. 마커 파일 작성(08:38:50Z)
3. 아무것도 하지 않고 대기 → **08:54:25Z에 자동 일시 중지**(마지막 호출 후 약 16분, 기준 900초 + 1분 주기 sweep)
4. 같은 세션 ID와 conversation ID로 재호출(08:55:25Z): `What test word did I ask you to remember?`
5. 새 Pod에서 마커 파일 확인

🟢 **실행**

새 세션을 만들고, 출력의 `Session` 값을 `<v2-session-id>`로 적어 둡니다.

```powershell
# 새 세션으로 기억할 단어를 전달(출력의 Session 값을 적어 둠)
azd ai agent invoke --new-session "Remember the test word MAGNOLIA. Reply with a brief acknowledgment."
# 새로 생긴 sbx-* 세션 Pod 이름 확인
kubectl get pods -n $projNs
```

🟢 **실행**

새로 생긴 `sbx-*` Pod에 마커 파일을 씁니다.

```powershell
# 스냅샷 대상인 /home/session에 작성 시각과 현재 Pod 이름을 담은 마커 파일 작성
kubectl exec -n $projNs <sbx-pod> -c agent -- sh -c 'echo "V2-MARKER MAGNOLIA $(date -u +%Y-%m-%dT%H:%M:%SZ) host=$(hostname)" > /home/session/v2-marker.txt'
```

⚠️ **주의**

이제 약 16분 동안 이 세션을 호출하지 않습니다. 그 사이에 [3) V3](#3-v3-app-insights-트레이스)를 진행해도 됩니다. V3는 04장의 세션만 조회하므로 V2 세션에 영향을 주지 않습니다.

🟢 **실행**

대기한 뒤 같은 세션으로 다시 호출하고, 새 Pod에서 마커 파일을 읽습니다. `azd ai agent invoke`는 `--new-session` 없이 실행하면 마지막 세션을 이어 씁니다.

```powershell
# --new-session 없이 호출해 마지막 세션을 재개(스냅샷 복원 유도)
azd ai agent invoke "What test word did I ask you to remember?"
# 재개로 새로 만들어진 sbx-* Pod 이름 확인
kubectl get pods -n $projNs
# 새 Pod 이름과 이전 Pod에서 쓴 마커 파일이 복원되었는지 확인
kubectl exec -n $projNs <new-sbx-pod> -c agent -- sh -c 'hostname; cat /home/session/v2-marker.txt'
```

#### 실제 결과

📋 **예상 출력**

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

### 3) V3. App Insights 트레이스

#### 확인 도구: `Get-AgentTelemetry.ps1`

👁️ **설명**

`az monitor app-insights query`로 `requests`, `dependencies`, `traces`의 건수와 최근 항목을 조회합니다. `-TraceId`를 주면 04장 7) 로그의 `trace-id`(또는 `azd ai agent invoke` 출력의 `Trace ID`)로 범위를 좁힙니다. 이 값이 App Insights의 `operation_Id`입니다.

🟢 **실행**

```powershell
# 최근 120분의 requests·dependencies·traces 건수와 최근 항목 조회
& "$repo\scripts\Get-AgentTelemetry.ps1" -ResourceGroup $rg -AppInsights $appi -Minutes 120
# 04장 두 호출의 Trace ID(operation_Id)로 범위를 좁혀 조회
& "$repo\scripts\Get-AgentTelemetry.ps1" -ResourceGroup $rg -AppInsights $appi -Minutes 300 `
    -TraceId <turn1-trace-id>,<turn2-trace-id>
```

📋 **예상 출력**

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

#### 하나의 호출을 span 단위로 펼치기

👁️ **설명**

V2의 MAGNOLIA 첫 턴을 span 단위로 펼쳐 봅니다. 아래 KQL은 Azure Portal의 App Insights **Logs**에서 실행합니다.

```kusto
union requests, dependencies
| where timestamp > ago(60m) and operation_Id == '<trace-id>'
| order by timestamp asc
| project itemType, name, type, target, duration, cloud_RoleName
```

📋 **예상 출력**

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

⚠️ **주의**

V4에서 HTTP 503으로 실패한 호출도 `requests`에는 `resultCode=0`으로 기록되었습니다. 실패 여부는 `resultCode`만 보지 말고 duration과 클라이언트 오류를 함께 확인하세요.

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

👁️ **설명**

새 세션 2개를 만들고, 어느 노드에 배치되는지 확인합니다.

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

`sbx-13d4…`는 V1 세션이고, `sbx-36b5…`와 `sbx-5e77…`가 새 세션 2개입니다. `vmss000001`이 새로 늘어난 노드이며, 레이블은 바로 위 1→2 확장의 `kubectl get nodes` 출력에서 확인했습니다.

이번 관찰에서는 새 세션 2개가 모두 새 노드에 배치되었습니다(덜 사용된 노드를 고르는 기본 스케줄러 동작으로 보이며, 배치를 보장하는 것은 아닙니다). 두 세션 모두 후속 호출에 `OK`로 응답했습니다(warm, 약 3초).

#### 2→1 축소와 주의사항

🟢 **실행**

```powershell
# sandbox 노드 풀을 다시 1대로 축소(제거된 노드의 세션 Pod는 사라짐)
az aks nodepool scale -g $rg --cluster-name $aks -n sandbox --node-count 1
```

📋 **예상 출력**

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

**판정: ✅ 통과 (주의사항 있음).** 확장된 노드는 레이블과 DaemonSet이 자동으로 갖춰지고, 새 세션이 그 노드에서 Kata로 실행됩니다. 그러나 **축소로 노드가 제거되면 그 노드의 활성 세션은 사라지고 해당 세션 ID로는 HTTP 503이 반환됩니다.**

⚠️ **주의**

운영에서는 다음을 고려하세요.

- sandbox 풀 축소 전 노드를 cordon/drain하거나 세션이 유휴 상태가 된 뒤 축소합니다.
- 클라이언트는 503을 받으면 `--new-session`(새 세션)으로 재시도하도록 만듭니다.
- 이 축소 테스트는 스냅샷 Storage가 아직 초기화되지 않은 상태(V2의 private endpoint 추가 전)에서 진행했습니다. 스냅샷은 일시 중지 시점에만 만들어지므로, 스냅샷이 동작하더라도 한 번도 일시 중지되지 않은 활성 세션은 노드와 함께 상태를 잃을 것으로 보입니다. 이 경우는 따로 검증하지 않았습니다.

### 5) V5. 에이전트 egress 통제 (Audit → Enforced)

👁️ **설명**

sandbox 노드마다 `foundry-egress-proxy` DaemonSet이 떠 있습니다(V4의 DaemonSet 목록 참고). 세션 Pod에서 나가는 HTTP(S) 요청은 이 프록시를 거치고, 프록시는 **에이전트 버전에 연결된 RAI 정책의 `egressPolicy`**로 요청마다 허용·거부를 결정합니다. 이 절에서는 GitHub API(`api.github.com`)만 허용하는 정책을 만들고 다음 순서로 결과를 비교합니다.

| 단계 | 정책 | 기대 결과 |
|---|---|---|
| 5-1 기준선 | 없음 | 두 호스트 모두 HTTP 200 |
| 5-2, 5-3 Audit | GitHub만 허용, 기본 Deny, `Audit` | 두 호스트 모두 200, `example.com`은 "거부했을 요청"으로 기록 |
| 5-4 Enforced | 같은 규칙, `Enforced` | `api.github.com` 200, `example.com` HTTP 403 |
| 5-5 필수 호스트 허용 | 모델·텔레메트리 호스트 추가 | 에이전트 응답과 텔레메트리 정상 |

판정 근거는 세 군데에서 모읍니다. 세션 Pod 안에서 직접 보낸 요청의 HTTP 상태, 프록시 로그, 그리고 App Insights `dependencies`에 남는 **요청별 egress 결정**입니다.

⚠️ **주의**

- 정책은 **세션이 시작될 때** 적용됩니다. 실행 중인 세션은 바뀐 정책을 다시 읽지 않으니, 정책이나 에이전트 버전을 바꾼 뒤에는 항상 `--new-session`으로 새 세션을 만들어 확인합니다.
- 5-4에서 Enforced로 바꾸면 **에이전트 자신의 모델 호출도 막혀** 응답이 실패합니다. 이것도 이 절에서 확인할 결과이니 5-5까지 이어서 진행하세요.
- 이 절의 📋 출력은 2026-12-06 같은 구성으로 Korea Central에 다시 배포한 환경에서 얻었습니다. 계정·테넌트 등 식별자는 가렸습니다.
- 참고: [Control where your hosted agent connects with network egress (Foundry Blog)](https://devblogs.microsoft.com/foundry/egress-controls-hosted-agent/), [Govern hosted agent egress with Azure Policy](https://learn.microsoft.com/en-us/azure/foundry/agents/how-to/govern-hosted-agent-egress-azure-policy)

#### 5-1. 기준선 — 정책 없이 외부 호출

👁️ **설명**

세션 Pod의 `agent` 컨테이너 안에서 Python으로 두 주소를 호출해 봅니다. `api.github.com`은 나중에 허용할 호스트이고, `example.com`은 허용 목록에 없는 호스트입니다. 먼저 세션 Pod의 환경 변수에 프록시 설정이 있는지도 봅니다.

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

- `HTTP_PROXY` 같은 프록시 변수는 **없습니다.** 대신 플랫폼이 주입한 CA 번들 경로가 4개 런타임(OpenSSL, Python requests, Node.js, gRPC)에 지정되어 있습니다. 앱이 프록시를 의식하지 않아도 트래픽이 투명하게 가로채지고, 프록시가 TLS를 풀어 검사할 수 있도록 프록시 CA를 신뢰하게 만든 구조입니다.
- `kubectl exec`로 실행한 프로세스도 같은 경로로 나갑니다. 아래 App Insights 결정 기록에 이 probe 요청이 그대로 남습니다.

⚠️ **주의**

에이전트 코드에서 CA 번들을 직접 지정하거나(`verify=` 등) 자체 인증서 저장소를 쓰면 TLS 검사 단계에서 인증서 오류가 날 수 있습니다. 위 환경 변수를 덮어쓰지 마세요.

#### 5-2. egress 정책 만들기 (Audit)

👁️ **설명**

egress 정책은 Foundry 계정의 RAI 정책(`Microsoft.CognitiveServices/accounts/raiPolicies`) 안에 `egressPolicy`로 들어갑니다. RAI 정책이므로 `contentFilters`가 반드시 있어야 합니다. 아래 함수는 기본 콘텐츠 필터(Microsoft.DefaultV2와 같은 Medium 수준)에 egress 규칙을 붙인 본문을 만들어 `az rest`로 PUT합니다.

- 규칙: `ruleType: Fqdn`, `match.host`(필수, `*.contoso.com` 같은 와일드카드 가능), `match.path`(선택), `action.actionType`(`Allow` 등)
- `host`에 `https://`나 경로를 넣으면 `InvalidEgressRuleHost`로 거부됩니다.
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

`work\sample\azure.yaml`의 `agent-framework-agent-basic-responses-byoaks` 서비스에서 `name:` 줄 바로 아래에 다음을 추가합니다(들여쓰기는 `name:`과 같게).

```yaml
    name: agent-framework-agent-basic-responses-byoaks
    policies:
      - type: rai_policy
        raiPolicyName: /subscriptions/<subscription-id>/resourceGroups/rg-foundry-byoaks-krc-<suffix>/providers/Microsoft.CognitiveServices/accounts/cog-byoaks-<suffix>/raiPolicies/egress-audit
```

`<subscription-id>`와 `<suffix>`는 실제 값으로 바꿉니다. `"$raiBase/egress-audit" -replace '^https://management\.azure\.com'`를 실행하면 전체 ID를 그대로 복사할 수 있습니다.

배포하고, 새 버전에 정책이 들어갔는지 데이터 평면 API로 확인한 뒤 새 세션을 만듭니다.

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

정책 없는 버전 1의 세션 Pod는 `traffic-inspection: Partial`, egress 정책이 붙은 버전 2의 새 세션 Pod는 `Full`입니다. 같은 이미지라도 버전마다 새 Pod 템플릿이 만들어집니다.

🟢 **실행**

새 세션 Pod(목록의 마지막 `sbx-*`)에서 5-1의 probe를 다시 실행하고, 프록시 로그를 봅니다.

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

Audit에서는 두 호스트 모두 통과합니다. 프록시 stdout은 요청별이 아니라 "감사 거부가 있었다"는 요약(`deniedRequestCount`)만 남기므로, 어떤 요청이었는지는 App Insights에서 확인합니다.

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

- probe의 `api.github.com`은 `MatchedAllowRule`, `example.com`은 `AuditWouldDeny`로 기록되었습니다.
- **probe 외의 요청도 보입니다.** 에이전트가 보낸 모델 호출(`/openai/v1/chat/completions`), Agent 365 OTLP trace, Azure Monitor SDK 설정 조회, App Insights 수집까지 모두 `AuditWouldDeny`입니다. Enforced로 바꾸면 이 요청들이 모두 막힌다는 뜻입니다. **Audit의 목적이 바로 이 목록을 미리 얻는 것입니다.**
- KQL에서 뺀 `/api/projects/<project>/storage/...` 요청(대화 저장·조회)은 플랫폼 규칙 `foundry-token-injection`(`MatchedTransformRule`)으로 허용되므로 따로 허용할 필요가 없습니다.

#### 5-4. Enforced로 전환

👁️ **설명**

같은 규칙으로 `Enforced` 정책을 따로 만들고, 새 버전에 연결합니다. Audit 버전을 그대로 두면 문제가 생겼을 때 되돌리기 쉽습니다.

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

버전은 3이 되고, 호출은 **실패합니다**(오류는 읽기 쉽게 줄을 나누고 일부 생략했습니다).

```text
3
ERROR: agent failed (server_error): ("<class 'agent_framework_openai._chat_completion_client.OpenAIChatCompletionClient'> service failed to complete the prompt:
Error code: 403 - {'title': 'BYO AKS Egress Proxy policy denied the request', 'status': 403,
'detail': 'The effective Pod egress policy denied this request before forwarding it to the destination.', 'code': 'egress_policy_denied',
'source': 'BYO AKS Egress Proxy', 'method': 'POST', 'host': '<foundry-account>.services.ai.azure.com', 'path': '/openai/v1/chat/completions',
'decisionSource': 'default', 'matchedRule': None, 'defaultAction': 'DENY', 'enforcementMode': 'ENFORCED', ...}
```

**에이전트의 모델 호출이 egress 정책에 막혔습니다.** 같은 계정의 모델 엔드포인트라도 자동으로 허용되지 않습니다(대화 저장용 `/api/projects/...`만 플랫폼 규칙으로 허용). 403 본문에 막힌 `host`·`path`와 `decisionSource: default`(기본 Deny로 거부)가 들어 있어 원인을 바로 알 수 있습니다.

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

템플릿 이름의 `-3-`이 버전 번호입니다. 허용 호스트는 200, 그 외 호스트는 **프록시가 직접 403을 돌려줍니다**(요청은 목적지에 도달하지 않음). 5-3의 App Insights 명령을 다시 실행하면 같은 요청들이 이번에는 `Deny | DefaultDeny`로 기록됩니다.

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

5-3의 Audit 결과에서 거부 예정이던 호스트 중 에이전트 동작에 필요한 것을 허용 규칙으로 추가합니다. 이번에는 **에이전트 버전을 새로 만들지 않고** 같은 정책(`egress-enforced`)만 고칩니다. 버전 3은 정책을 ID로 참조하므로, 고친 정책은 다음에 시작하는 세션부터 적용됩니다.

| 규칙 | 호스트(경로) | 용도 |
|---|---|---|
| `allow-foundry-model` | `<foundry-account>.services.ai.azure.com` (`/openai/*`) | 모델 호출 |
| `allow-appinsights-ingest` | `*.in.applicationinsights.azure.com` | App Insights 수집(지역 endpoint가 바뀔 수 있어 와일드카드) |
| `allow-azmon-sdk-settings` | `settings.sdk.monitor.azure.com` | Azure Monitor SDK 동적 설정 |
| `allow-agent365-otlp` | `agent365.svc.cloud.microsoft` | Agent 365 관측 trace |

🟢 **실행**

```powershell
# 같은 egress-enforced 정책에 모델·텔레메트리 호스트 허용 규칙을 추가해 덮어쓰고 규칙 이름만 출력
# 에이전트 버전은 그대로이며, 고친 정책은 다음 새 세션부터 적용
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

**판정: ✅ 통과.** Audit에서는 허용 목록 밖 요청이 통과하면서 `AuditWouldDeny`로 기록되고, Enforced에서는 같은 요청이 프록시에서 HTTP 403으로 차단됩니다. 허용 규칙(`api.github.com`)은 두 모드 모두 200입니다. 프록시 로그와 App Insights 결정 기록으로 AKS 쪽 근거를 남길 수 있습니다.

⚠️ **주의**

- **Enforced 전에 반드시 Audit으로 필요한 호스트를 수집하세요.** 이번 검증에서는 모델 호출과 텔레메트리 호스트까지 기본 Deny에 걸렸습니다. 텔레메트리 호스트만 막히면 응답은 정상이지만 trace가 조용히 사라집니다.
- 정책 수정은 **새 세션부터** 적용됩니다. 5-4에서 정책이 없어 배포가 실패했을 때 이전 버전(Audit)으로 만들어진 세션은 정상 응답했습니다. 판정 전에 버전 번호와 세션 Pod의 템플릿 이름(`tpl-...-<버전>-...`)을 확인하세요.
- `raiPolicyName`에 존재하지 않는 정책을 지정하면 `azd deploy`가 `The RAI policy '...' was not found`(HTTP 400)로 실패하고, 새 버전이 만들어지지 않습니다.
- Audit은 Deny 결정만 기록으로 바꿉니다. Transform·Rewrite 규칙은 Audit에서도 실제로 적용됩니다.

## 완료 체크포인트

| ID | 확인 기준 | 2026-12-05 결과 |
|---|---|---|
| V1 | `sbx-*` Pod가 `kata-vm-isolation`, sandbox 노드, 노드와 다른 guest 커널 | ✅ 통과 |
| V2 | 컨트롤러 로그 `InitializeSnapshotStorage Outcome=Succeeded`, 일시 중지 뒤 재개한 새 Pod에 마커 파일이 남음 | ✅ 통과 (PE 추가 후) |
| V3 | trace ID로 `invoke_agent` request와 `chat gpt-oss-120b` dependency 조회 | ✅ 통과 |
| V4 | 확장 노드에 레이블·DaemonSet 자동 배치, 축소 뒤 sandbox 노드 1대로 복귀 | ✅ 통과 (주의사항 있음) |
| V5 | Audit에서 `example.com` 200과 `AuditWouldDeny`, Enforced에서 `example.com` HTTP 403과 `Deny`, 필요한 호스트 허용 뒤 새 세션 응답 정상 | ✅ 통과 (2026-12-06) |

- sandbox 노드 풀이 다시 1대다(`kubectl get nodes`).
- 직접 만든 private endpoint와 사설 DNS 영역이 `$rg`(`rg-foundry-byoaks-krc-<suffix>`) 안에 있다(06장에서 함께 삭제).
- RAI 정책 `egress-audit`, `egress-enforced`는 Foundry 계정의 하위 리소스라 06장에서 계정과 함께 삭제됩니다. egress 통제를 계속 쓰지 않으려면 `work\sample\azure.yaml`의 `policies`를 지우고 다시 배포합니다.

## 트러블슈팅

| 증상 | 확인 명령 | 조치 |
| --- | --- | --- |
| `sbx-*` Pod의 `NODE`가 `<none>`이거나 `RUNTIMECLASS`가 `kata-vm-isolation`이 아니다 | `kubectl get pod <sbx-pod> -n <project-namespace> -o wide` | Pending이면 노드 배정을 기다립니다. sandbox 노드 레이블은 [02장 7)](02-provision-aks.md#7-sandbox-노드-레이블과-runtimeclass-확인)에서 확인합니다 |
| 컨트롤러 로그에 `InitializeSnapshotStorage Outcome=Degraded`가 5분마다 반복 | `az storage account show -g $rg -n $st --query publicNetworkAccess` | `Disabled`면 2)의 Blob private endpoint와 사설 DNS 영역을 추가합니다 |
| 클러스터에서 Blob이 `HTTP 403` | 2)의 `netcheck` | 공용 IP로 해석되면 사설 DNS 영역의 VNet 연결과 DNS zone group을 확인합니다 |
| 내 PC에서 `az storage blob list`가 실패 | `Get-SessionSnapshot.ps1` 경고 메시지 | 정상입니다. 공용 접근이 막혀 있으니 로그와 메트릭으로 확인합니다 |
| 16분이 지나도 자동 일시 중지가 안 된다 | `Get-SessionSnapshot.ps1`의 controller 이벤트 | 스냅샷 초기화가 성공했는지, 그 사이에 같은 세션을 호출하지 않았는지 확인합니다 |
| App Insights 조회 결과가 비어 있다 | `Get-AgentTelemetry.ps1 -Minutes 300` | 수집 지연이 있으니 몇 분 뒤 다시 조회하고, `-Minutes` 범위가 호출 시각을 포함하는지 확인합니다 |
| `azd deploy`가 `The RAI policy '...' was not found`(HTTP 400) | `az rest --method get --url "$raiBase/<policy-name>?api-version=2026-09-01"` | 정책을 먼저 만들고, `raiPolicyName`이 계정 이름을 포함한 전체 ARM ID인지 확인합니다. 실패하면 새 버전이 만들어지지 않으니 이전 버전 세션으로 판정하지 않도록 주의합니다 |
| 정책 PUT이 `InvalidEgressRuleHost` | 규칙의 `match.host` | `https://`나 경로를 빼고 호스트만 넣습니다. 경로는 `match.path`로 지정합니다 |
| Enforced 뒤 호출이 `egress_policy_denied`(HTTP 403) | 오류 본문의 `host`·`path`, 5)의 App Insights KQL | 필요한 호스트를 허용 규칙에 추가하고 `--new-session`으로 다시 호출합니다. 모델 호출(`<foundry-account>.services.ai.azure.com/openai/*`)도 직접 허용해야 합니다 |
| 정책을 바꿨는데 결과가 그대로다 | `kubectl get pod <sbx-pod> -n <project-namespace> -o jsonpath='{.metadata.labels}'` | 실행 중인 세션은 정책을 다시 읽지 않습니다. `--new-session`으로 새 세션을 만들고 템플릿 레이블의 버전 번호를 확인합니다 |
| 축소 뒤 기존 세션 호출이 `HTTP 503` | `kubectl get pods -n <project-namespace> -o wide` | 제거된 노드의 세션은 복구되지 않습니다. `--new-session`으로 새 세션을 만듭니다 |

이전 모듈: [04. 에이전트 배포와 호출](./04-deploy-invoke-agent.md) · 다음 모듈: [06. 회고, 트러블슈팅, 정리](./06-troubleshooting-cleanup.md)
