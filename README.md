# Foundry Hosted Agent on your own AKS — Korea Central 실습 가이드

Microsoft Foundry의 **Hosted agent on your own AKS cluster (preview)**(BYO AKS)를 Foundry와 AKS 모두 **Korea Central**에 배포하고, 기본 동작과 추가 검증 4가지(Kata 격리, 세션 스냅샷, App Insights, 노드 스케일링)를 직접 확인한 기록입니다.

> [!IMPORTANT]
> - BYO AKS는 **preview** 기능입니다. 동작과 명령은 바뀔 수 있습니다. 이 가이드는 2026-12-05 기준입니다.
> - 실습 중에는 AKS 노드 2대(system 1, sandbox 1)와 Foundry 모델 배포 등에 **비용이 발생**합니다. 끝나면 [06장의 정리](docs/06-troubleshooting-cleanup.md#3-정리)를 꼭 실행하세요.
> - 에이전트 코드는 내 AKS에서 실행되지만, 에이전트 관리·호출 라우팅·대화 기록은 Foundry Agent Service(Korea Central 리소스)를 거칩니다. 모델은 `GlobalStandard` 배포를 사용했으므로 추론 처리 위치는 Korea Central로 한정되지 않습니다.

## 아키텍처

```mermaid
flowchart LR
    user["개발자 PC<br/>azd · az · kubectl"]

    subgraph foundry["Foundry (Korea Central)"]
        acct["Foundry account<br/>+ project"]
        model["gpt-oss-120b<br/>GlobalStandard"]
    end

    subgraph aks["AKS (Korea Central)"]
        sys["system 풀<br/>Standard_D4ds_v5"]
        subgraph sbxpool["sandbox 풀 (Kata VM 격리)<br/>Standard_D8as_v5"]
            fs["foundry-system<br/>controller · router · node-agent …"]
            sbx["세션 Pod (sbx-*)<br/>runtimeClass: kata-vm-isolation"]
        end
    end

    acr["ACR<br/>에이전트 이미지"]
    st["Storage<br/>세션 스냅샷"]
    pe["Blob private endpoint<br/>+ privatelink DNS"]
    appi["App Insights<br/>+ Log Analytics"]

    subgraph ids["Identity"]
        hmi["hosting MI<br/>(AKS 확장 관리)"]
        wmi["workload MI<br/>(federated credential)"]
        aid["agent instance identity<br/>(모델 호출)"]
    end

    user -- "azd provision / deploy / invoke" --> acct
    acct -- "확장 설치 · 호출 라우팅" --> fs
    fs --> sbx
    sbx -- "chat/completions" --> model
    sbx -. "이미지 pull" .- acr
    fs -- "스냅샷 업로드/복원" --> pe --> st
    sbx -. "trace" .-> appi
    hmi -. "Kubernetes Extension Contributor" .- aks
    wmi -. "Storage Blob Data Contributor" .- st
    aid -. "Cognitive Services OpenAI User" .- acct
```

## 검증 결과 요약

| 항목 | 판정 | 근거 |
| --- | --- | --- |
| Korea Central에서 BYO AKS 프로비저닝 | ✅ 성공 (`azd provision` 9분 40초) | [03장](docs/03-provision-foundry.md) |
| 기본 배포·호출 (멀티턴) | ✅ 성공 (`azd deploy` 2분 53초, cold 33.6초 / warm 2.4초) | [04장](docs/04-deploy-invoke-agent.md) |
| V1. Kata VM 격리 배치 | ✅ 통과 — 세션 Pod가 `kata-vm-isolation`으로 sandbox 노드에서 실행, guest 커널이 host와 다름 | [05장 V1](docs/05-verify-byo-aks.md#v1-kata-vm-격리-배치) |
| V2. 세션 스냅샷·복원 | ✅ 통과 (Blob private endpoint 추가 후) — 유휴 900초 뒤 자동 일시 중지, 재개 시 `/home/session` 복원 | [05장 V2](docs/05-verify-byo-aks.md#v2-세션-스냅샷과-복원) |
| V3. App Insights 트레이스 | ✅ 통과 — `invoke_agent` request와 `chat gpt-oss-120b` dependency가 같은 trace에 연결 | [05장 V3](docs/05-verify-byo-aks.md#v3-app-insights-트레이스) |
| V4. sandbox 노드 풀 스케일링 | ✅ 통과 (주의사항 있음) — 확장 시 레이블·DaemonSet 자동, 축소 시 해당 노드의 활성 세션은 HTTP 503 | [05장 V4](docs/05-verify-byo-aks.md#v4-sandbox-노드-풀-스케일링) |

가장 중요한 교훈 두 가지:

1. **조직 정책으로 Storage 공용 접근이 막힌 구독이라면 Blob private endpoint를 직접 만들어야 세션 스냅샷이 동작합니다.** 그렇지 않으면 컨트롤러가 `InitializeSnapshotStorage Outcome=Degraded`를 5분마다 남기고, 자동 일시 중지가 건너뛰어집니다.
2. **sandbox 노드를 줄이면 그 노드에 있던 활성 세션은 사라집니다.** 축소 전에 drain하거나, 클라이언트가 503을 받으면 새 세션으로 재시도하도록 만드세요.

## 문서 목차

| 장 | 내용 |
| --- | --- |
| [01. 사전 준비](docs/01-prerequisites.md) | 도구·확장 버전, BYO AKS 지원 여부 확인, 권한·quota·리전 가용성 |
| [02. AKS 프로비저닝](docs/02-provision-aks.md) | 샘플 스크립트로 Kata sandbox 풀이 있는 AKS 만들기, 요구사항 검사 |
| [03. Foundry 프로비저닝](docs/03-provision-foundry.md) | `azd provision`으로 Foundry 계정을 AKS에 연결, 생성 리소스와 클러스터 변화 |
| [04. 에이전트 배포와 호출](docs/04-deploy-invoke-agent.md) | `azd deploy`, 모델 권한, `doctor`, 멀티턴 호출, 로그 |
| [05. 추가 검증](docs/05-verify-byo-aks.md) | V1 Kata 배치, V2 스냅샷, V3 App Insights, V4 스케일링 |
| [06. 트러블슈팅과 정리](docs/06-troubleshooting-cleanup.md) | 실제로 겪은 문제와 해결, BYO AKS 제약, 리소스 정리 |

## 스크립트

| 파일 | 용도 |
| --- | --- |
| `scripts/Test-AksRequirements.ps1` | AKS 클러스터가 BYO AKS 요구사항(버전, SKU, 네트워크, OIDC·Workload Identity, Kata sandbox 풀, 노드 이미지)을 만족하는지 검사 |
| `scripts/Get-SandboxPlacement.ps1` | Pod별 노드·RuntimeClass를 확인해 Kata sandbox 배치 여부 판정(V1·V4) |
| `scripts/Get-SessionSnapshot.ps1` | 스냅샷 이벤트 로그, Blob 트랜잭션 메트릭, (가능하면) Blob 목록 조회(V2) |
| `scripts/Get-AgentTelemetry.ps1` | App Insights의 requests·dependencies·traces 조회(V3) |
| `scripts/lib/*.psm1` | 위 스크립트의 판정 로직과 문서 민감정보 검사(`Redaction.psm1`) |

판정 로직은 Pester로 테스트합니다.

```powershell
Invoke-Pester tests -Output Detailed
```

## 검증 환경

| 항목 | 값 |
| --- | --- |
| 검증 날짜 | 2026-12-05 |
| 리전 | Korea Central (Foundry, AKS, Storage, ACR, App Insights 모두) |
| AKS | 1.36.3, Azure CNI Overlay, Azure RBAC, system `Standard_D4ds_v5` ×1, sandbox `Standard_D8as_v5` ×1 (AzureLinux3, Kata) |
| 모델 | `gpt-oss-120b` v1, GlobalStandard, capacity 10 |
| 샘플 | [`Azure-Samples/foundry-hosted-agents-on-your-aks`](https://github.com/Azure-Samples/foundry-hosted-agents-on-your-aks) 커밋 `7f7e4c3` |
| 도구 | Azure CLI 2.94.0 (`aks-preview` 22.0.0b17, `application-insights` 1.2.3), azd 1.40.1 (`azure.ai.agents` 1.3.0, `azure.ai.projects` 1.1.2, `microsoft.foundry` 1.3.0), kubectl v1.37.2, kubelogin v0.2.22, PowerShell 7, Pester 6 |
| Foundry 확장 | `Microsoft.Foundry.HostedAgents` (preview release train), 컴포넌트 이미지 `0.20261202.3` |

## 참고 문서

- [Hosted agent on your own AKS cluster (preview)](https://learn.microsoft.com/en-us/azure/foundry/agents/concepts/hosted-agent-own-aks)
- [Prerequisites and AKS requirements](https://learn.microsoft.com/en-us/azure/foundry/agents/how-to/hosted-agent-own-aks-prerequisites)
- [Feature availability and limitations (preview)](https://learn.microsoft.com/en-us/azure/foundry/agents/concepts/hosted-agent-own-aks-feature-availability)
- [Quickstart: Deploy a hosted agent to AKS](https://learn.microsoft.com/en-us/azure/foundry/agents/quickstarts/quickstart-hosted-agent-own-aks)
