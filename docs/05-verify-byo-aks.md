# 05. BYO AKS 추가 검증 — Kata 배치, 세션 스냅샷, App Insights, 스케일링

기본 배포와 호출이 동작하는 것을 확인했으니, 이번에는 "내 AKS에서 돌린다"는 점이 실제로 어떤 의미인지 4가지 관점에서 확인합니다.

| ID | 질문 | 판정 |
|---|---|---|
| V1 | 에이전트 세션 Pod가 정말 Kata VM 격리로, sandbox 노드에서 실행되는가? | ✅ 통과 |
| V2 | 유휴 세션이 Storage에 스냅샷으로 저장되고 복원되는가? | (V2 섹션 참고) |
| V3 | 호출 trace가 App Insights에 남는가? | (V3 섹션 참고) |
| V4 | sandbox 노드 풀을 늘리고 줄이면 어떻게 되는가? | ✅ 통과 (주의사항 있음) |

## V1. Kata VM 격리 배치

### 확인 도구: `Get-SandboxPlacement.ps1`

`kubectl get pods -A -o json`과 `kubectl get nodes -o json`을 합쳐 Pod마다 아래 3가지를 판정하는 스크립트를 만들었습니다(`scripts/lib/SandboxPlacement.psm1`, Pester 테스트 4개).

- `NodeIsSandbox`: 노드에 `agents.ai.azure.com/sandbox-node=true` 레이블이 있는가
- `NodeIsKata`: 노드에 `kubernetes.azure.com/kata-vm-isolation=true`(또는 `kata-mshv-vm-isolation=true`) 레이블이 있는가
- `Pass`: 위 2개가 모두 참이고, Pod의 `runtimeClassName`에 `kata`가 들어 있는가

```powershell
$env:KUBECONFIG = (Resolve-Path .azure\kubeconfig).Path
.\scripts\Get-SandboxPlacement.ps1 -Kubeconfig .azure\kubeconfig -Namespace <project-namespace>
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
.\scripts\Get-SandboxPlacement.ps1 -Kubeconfig .azure\kubeconfig -Namespace <project-namespace>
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
- 세션 상태를 유지하려면 스냅샷(V2)이 동작해야 합니다. 이번 환경에서는 컨트롤러가 스냅샷 Storage 초기화에 실패하고 있었습니다(V2에서 다룹니다).
