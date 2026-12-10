# Foundry Hosted Agent on your own AKS — Korea Central 실습 가이드

> Microsoft Foundry의 **Hosted agent on your own AKS cluster (preview)**(BYO AKS)를 Foundry와 AKS 모두 **Korea Central**에 배포하고, 기본 배포·호출, Microsoft Agent Framework로 직접 만든 에이전트 배포, 에이전트 egress 통제를 약 2시간 35분 동안 직접 따라 하는 hands-on 가이드입니다. 같은 환경에서 추가로 확인한 Kata 격리, 세션 스냅샷, App Insights trace, 노드 스케일링 결과는 07장에 정리했습니다. 모든 📋 예상 출력은 2026-12-05\~08에 실제로 실행한 결과(가림 처리)이며, 장별 실행 날짜는 각 장의 태그 범례에 있습니다. **실습 전용 Azure 구독의 Owner 권한**을 전제로 하며, 운영 구독이나 공유 클러스터에서는 재현하지 마세요.

> [!IMPORTANT]
> - BYO AKS는 **preview** 기능입니다. 동작과 명령은 바뀔 수 있습니다. 이 가이드는 2026-12-05\~08 검증 기준입니다.
> - 실습 중에는 AKS 노드 2대(system 1, sandbox 1)와 Foundry 모델 배포 등에 **비용이 발생**합니다. 끝나면 [07장의 정리](docs/07-troubleshooting-cleanup.md#2-리소스-그룹-삭제와-foundry-계정-purge)를 꼭 실행하세요.
> - 에이전트 코드는 내 AKS에서 실행되지만, 에이전트 관리·호출 라우팅·대화 기록은 Foundry Agent Service(Korea Central 리소스)를 거칩니다. 모델은 `GlobalStandard` 배포를 사용했으므로 추론 처리 위치는 Korea Central로 한정되지 않습니다.

---

## 아키텍처

```mermaid
flowchart LR
    user["개발자 PC<br/>az · kubectl · azd"]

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

    user -- "az CLI 생성 · az rest 배포/호출<br/>(04장 8)·06장은 azd)" --> acct
    acct -- "확장 설치 · 호출 라우팅" --> fs
    fs --> sbx
    sbx -- "chat/completions" --> model
    sbx -. "이미지 pull" .- acr
    fs -- "스냅샷 업로드/복원" --> pe --> st
    sbx -. "trace·log (OTLP)" .-> fs
    fs -. "텔레메트리 수집기 경유" .-> appi
    hmi -. "Kubernetes Extension Contributor" .- aks
    wmi -. "Storage Blob Data Contributor" .- st
    aid -. "Cognitive Services OpenAI User" .- acct
```

개발자 PC에서 az CLI로 Kata sandbox 풀이 있는 AKS를 만들고(02), 관리 ID·Storage·역할 할당을 하나씩 준비한 뒤 `az cognitiveservices account create --agent-hosting-*`로 Foundry 계정을 그 클러스터에 연결합니다(03). 그다음 `az acr build`와 Foundry 데이터 평면 API(`az rest`)로 에이전트를 배포해 호출하고(04), Microsoft Agent Framework로 함수 도구 하나를 가진 에이전트를 직접 만들어 같은 방법으로 배포한 뒤(05), egress 정책을 Audit 모드로 걸어 에이전트의 외부 호출을 기록합니다(06). Blob private endpoint는 Storage 공용 접근이 막힌 구독에서도 스냅샷이 동작하도록 03장에서 Storage와 함께 만듭니다.

---

## 소개 장표

BYO AKS를 처음 접하는 엔지니어에게 개념을 설명할 때 쓰는 3장짜리 기술 장표입니다. 실습 전에 훑어보거나 팀 공유용으로 쓰세요.

- 장표: [slides/byoaks-intro.pptx](slides/byoaks-intro.pptx) (편집 가능한 PowerPoint)
- 발표 노트: [slides/byoaks-intro.script.md](slides/byoaks-intro.script.md) (약 5분 25초 분량)
- 원본: [slides/byoaks-intro.yaml](slides/byoaks-intro.yaml) (msdeck으로 빌드)

| # | 제목 | 내용 |
| --- | --- | --- |
| 1 | Hosted agent on your own AKS란? | Foundry가 맡는 관리·호출과 내 AKS가 맡는 실행, 공동 운영 모델 |
| 2 | 왜 내 AKS에서 실행하나? | 기존 Kubernetes 거버넌스 경계, 고객이 관리하는 네트워크·ID·Storage·ACR, 기존 용량·정책·모니터링 관행, Foundry가 맡는 배포·호출·구성 요소 관리, preview 고려사항 |
| 3 | 구성 요소와 호출 흐름 | Foundry, AKS(foundry-system, sandbox 노드 풀), 내 구독 리소스 사이의 ①\~⑦ 흐름 |

![1장 — Hosted agent on your own AKS란?](slides/images/byoaks-intro-01.png)

![2장 — 왜 내 AKS에서 실행하나?](slides/images/byoaks-intro-02.png)

![3장 — 구성 요소와 호출 흐름](slides/images/byoaks-intro-03.png)

---

## 학습 목표

이 가이드를 완료하면 다음을 할 수 있습니다.

1. BYO AKS에서 Foundry(제어·라우팅·대화 저장)와 내 AKS(에이전트 실행)가 나누어 맡는 역할과, 고객이 책임지는 범위(네트워크, 노드 풀)를 설명할 수 있다.
2. Korea Central에서 권한, quota, 모델, AKS 버전을 점검하고, az CLI만으로 Kata sandbox 풀이 있는 AKS를 Foundry에 연결하고, 그 연결이 만든 리소스·권한을 하나씩 확인할 수 있다.
3. `az acr build`와 Foundry 데이터 평면 API로 에이전트를 배포·호출하고, cold/warm 지연과 세션 로그를 읽을 수 있다. 같은 환경을 `azd ai agent`로도 다룰 수 있다.
4. Microsoft Agent Framework(`Agent`, `@tool`, `ResponsesHostServer`)로 함수 도구가 있는 에이전트를 직접 작성해 컨테이너 이미지로 배포하고, 응답과 세션 로그로 도구 호출을 확인할 수 있다.
5. 에이전트 egress 정책을 Audit 모드로 적용하고, App Insights의 egress 결정 기록을 근거로 Enforced 전에 허용할 호스트를 정할 수 있다.
6. 리소스 그룹 삭제와 Foundry 계정 purge로 정리하고, 남은 리소스 그룹과 soft-delete 계정이 없는지 확인할 수 있다.

---

## 사전 요구사항

| 항목 | 설명 |
|------|------|
| Windows + PowerShell 7 | 문서의 모든 명령은 PowerShell 7 기준입니다. 02\~07장은 한 PowerShell 창에서 이어서 진행합니다 |
| 실습 전용 구독과 **Owner** 권한 | 역할 할당과 identity 생성이 필요합니다. Owner 대신 User Access Administrator + Contributor도 됩니다 |
| Korea Central quota | `Standard_D4ds_v5` ×1(4 vCPU), `Standard_D8as_v5` ×1(8 vCPU) |
| BYO AKS public preview | 별도 등록 절차는 없습니다. 다만 공개된 지원 리전 목록이 없어서, Korea Central 외 리전은 03장의 계정 생성 결과로 확인합니다 |
| 도구 | Azure CLI 2.94.0 이상(`--agent-hosting-*` 옵션, `aks-preview`, `application-insights` 확장), azd(`azure.ai.agents`, `azure.ai.projects` 확장, 04장 8)과 06장에서 사용), `kubectl`, `kubelogin`, `git`, Pester 5 이상. 버전은 01장에서 맞춥니다 |
| 로그인 | `az login`과 `azd auth login`을 같은 계정으로 마칩니다 |

---

## 모듈 목차

01 → 07 순서로 진행합니다. 01에서 실습 가능 여부를 판정하고, 02\~03에서 AKS와 Foundry를 연결합니다. 04에서 샘플 에이전트를 배포·호출하고, 05에서 Microsoft Agent Framework로 나만의 에이전트를 만들어 배포합니다. 06에서 에이전트의 외부 호출을 egress 정책으로 통제한 뒤, 07에서 회고(추가 검증 결과 포함)하고 모두 삭제합니다.

| # | 모듈 | 한 줄 설명 |
|---|------|------------|
| 00 | [개요](README.md) | 아키텍처, 검증 결과, 비용, 진행 방식을 확인합니다. |
| 01 | [사전 준비](docs/01-prerequisites.md) | 도구·확장 최소 버전, 권한·quota·리전 가용성을 판정합니다. |
| 02 | [AKS 프로비저닝](docs/02-provision-aks.md) | `az aks create`/`az aks nodepool add`로 Kata sandbox 풀이 있는 AKS를 만들고 요구사항을 검사합니다. |
| 03 | [Foundry 프로비저닝](docs/03-provision-foundry.md) | 관리 ID·Storage·역할 할당을 만들고 `az cognitiveservices account create --agent-hosting-*`로 Foundry 계정을 AKS에 연결한 뒤, 클러스터에 생긴 구성 요소를 확인합니다. |
| 04 | [에이전트 배포와 호출](docs/04-deploy-invoke-agent.md) | `az acr build`로 이미지를 만들고 `az rest`로 버전 생성·모델 권한·멀티턴 호출·세션 로그를 단계별로 확인한 뒤, 06장용 azd 환경을 구성합니다. |
| 05 | [Microsoft Agent Framework로 나만의 에이전트 만들기](docs/05-build-agent-framework-agent.md) | 함수 도구 1개(서울 현재 시각)를 가진 최소 에이전트를 작성해 같은 클러스터에 배포하고, 응답과 세션 로그로 도구 호출을 확인합니다. |
| 06 | [에이전트 egress 통제](docs/06-egress-control.md) | egress 정책을 Audit 모드로 에이전트 버전에 연결하고, 허용·거부 기록으로 에이전트가 호출하는 호스트를 확인합니다. Enforced 전환 시 반드시 열어야 할 URL도 정리합니다. |
| 07 | [회고, 트러블슈팅, 정리](docs/07-troubleshooting-cleanup.md) | 추가 검증 결과(Kata 격리, 스냅샷, trace, 스케일링)와 preview 제약을 정리하고 전체 리소스를 삭제합니다. |

02\~07장은 한 PowerShell 창에서 이어서 진행하는 것을 전제로 합니다. 부득이하게 새 창에서 다시 들어올 때의 최소 시작점은 아래와 같습니다. 04\~06장의 에이전트 변수(`$agent`, `$verUrl` 등)는 진행 중인 장의 해당 단계를 다시 실행해 맞춥니다.

```powershell
# 저장소 루트로 이동해 이후 명령의 기준 경로를 $repo에 저장
Set-Location <이 저장소를 클론한 경로>; $repo = (Get-Location).Path
# 이 실습 전용 kubeconfig를 쓰고, 02장 2)에서 저장한 접미사로 리소스 그룹 이름 복구
$env:KUBECONFIG = "$repo\.azure\kubeconfig"; $suffix = Get-Content "$repo\.azure\suffix.txt"; $rg = "rg-foundry-byoaks-krc-$suffix"
# (03장 6) 이후에만) 03장 1)의 변수 설정을 다시 실행한 다음, 프로젝트 endpoint와 namespace 복구
$projEp = "https://$acct.services.ai.azure.com/api/projects/$proj"
$projNs = kubectl get ns -l foundry.ai/hosted-agent-project=true -o jsonpath='{.items[0].metadata.name}'
# (04장 8) 이후에만) azd의 BYO AKS preview 기능을 켜고, 샘플 폴더에서 04장 8)에서 만든 azd 환경 선택. 그 전에는 아래 두 줄을 건너뜁니다
$env:AZD_ALPHA_ENABLE_AGENTS_BYO_AKS = 'true'
Set-Location "$repo\work\sample"; azd env select "byoaks-$suffix"
```

---

## 검증 결과 요약

| 항목 | 판정 | 근거 |
| --- | --- | --- |
| Korea Central에서 BYO AKS 프로비저닝 | ✅ 성공 (Foundry 계정 생성 8분 32초) | [03장](docs/03-provision-foundry.md) |
| 기본 배포·호출 (멀티턴) | ✅ 성공 (이미지 빌드 1분 11초 + 버전 생성 42초, cold 37.9초 / warm 4.3초) | [04장](docs/04-deploy-invoke-agent.md) |
| Agent Framework로 직접 만든 에이전트 (함수 도구 1개) | ✅ 성공 — 응답에 `function_call`(`get_seoul_time`)·`function_call_output`이 기록되고, 같은 세션의 후속 질문은 도구 없이 답함 (cold 12.9초 / warm 3.2초) | [05장](docs/05-build-agent-framework-agent.md) |
| V1. Kata VM 격리 배치 | ✅ 통과 — 세션 Pod가 `kata-vm-isolation`으로 sandbox 노드에서 실행, guest 커널이 host와 다름 | [07장 1)](docs/07-troubleshooting-cleanup.md#추가-검증-결과-2026-12-05) |
| V2. 세션 스냅샷·복원 | ✅ 통과 (03장의 Blob private endpoint 필요) — 유휴 900초 뒤 자동 일시 중지, 재개 시 `/home/session` 복원 | [07장 1)](docs/07-troubleshooting-cleanup.md#추가-검증-결과-2026-12-05) |
| V3. App Insights 트레이스 | ✅ 통과 — `invoke_agent` request와 `chat gpt-oss-120b` dependency가 같은 trace에 연결. 단, 텔레메트리 수집기가 약 10분마다 20\~30초 재시작되어 그 구간의 기록은 빠질 수 있음([05장 6)](docs/05-build-agent-framework-agent.md#6-세션-로그에서-도구-루프-확인)) | [07장 1)](docs/07-troubleshooting-cleanup.md#추가-검증-결과-2026-12-05) |
| V4. sandbox 노드 풀 스케일링 | ✅ 통과 (주의사항 있음) — 확장 시 레이블·DaemonSet 자동, 축소 시 해당 노드의 활성 세션은 HTTP 503 | [07장 1)](docs/07-troubleshooting-cleanup.md#추가-검증-결과-2026-12-05) |
| egress 통제 (Audit → Enforced) | ✅ 통과 — Audit은 허용 외 호출을 `AuditWouldDeny`로 기록, Enforced는 프록시가 HTTP 403으로 차단. 모델 경로(`/openai/*`)는 직접 허용해야 응답이 나오고, 텔레메트리 호스트를 막으면 응답은 정상이지만 trace가 유실됨 | [06장](docs/06-egress-control.md) |

가장 중요한 교훈 세 가지:

1. **조직 정책으로 Storage 공용 접근이 막힌 구독이라면 Blob private endpoint를 직접 만들어야 세션 스냅샷이 동작합니다**([03장 2)](docs/03-provision-foundry.md#2-hosting-identity-workload-identity-storage와-blob-private-endpoint-생성)). 그렇지 않으면 컨트롤러가 `InitializeSnapshotStorage Outcome=Degraded`를 5분마다 남기고, 자동 일시 중지가 건너뛰어집니다.
2. **sandbox 노드를 줄이면 그 노드에 있던 활성 세션은 사라집니다.** 축소 전에 drain하거나, 클라이언트가 503을 받으면 새 세션으로 재시도하도록 만드세요.
3. **egress 정책을 Enforced로 바꾸면 같은 Foundry 계정의 모델 호출도 기본 Deny에 걸려 에이전트 응답이 실패합니다.** 텔레메트리 호스트(App Insights 등)는 막혀도 응답은 나오지만 trace가 사라집니다. 먼저 Audit으로 App Insights의 egress 결정 기록을 보고 필요한 호스트를 허용한 뒤 Enforced로 전환하세요([06장 4)](docs/06-egress-control.md#4-특정-url만-허용할-때-반드시-열어야-할-url)).

---

## 시간표

| 모듈 | 제목 | 예상 시간 |
|------|------|-----------|
| 00 | 개요 (선택) | 5분 |
| 01 | 사전 준비 | 15분 |
| 02 | AKS 프로비저닝 | 20분 |
| 03 | Foundry 프로비저닝 | 35분 |
| 04 | 에이전트 배포와 호출 | 20분 |
| 05 | Agent Framework로 나만의 에이전트 만들기 | 15분 |
| 06 | 에이전트 egress 통제 | 25분 |
| 07 | 회고, 트러블슈팅, 정리 | 20분 |
| | **합계** | **약 155분** |

---

## 비용 개요

> 고정 금액은 약속하지 않습니다. 구독, 계약 가격, 실행 시간, 로그 수집량에 따라 달라집니다. 아래 단가는 2026-12-05에 [Azure Retail Prices API](https://learn.microsoft.com/en-us/rest/api/cost-management/retail-prices/azure-retail-prices)에서 조회한 Korea Central 종량제(Linux) 가격입니다. 실습이 끝나면 반드시 [07장 정리](docs/07-troubleshooting-cleanup.md#2-리소스-그룹-삭제와-foundry-계정-purge)를 실행하세요.

| 리소스 | 과금 기준 | 실습 관점 메모 |
|--------|-----------|----------------|
| AKS system 노드 `Standard_D4ds_v5` ×1 | 실행 시간 (약 $0.278/시간) | 02장부터 07장 삭제까지 계속 켜져 있습니다 |
| AKS sandbox 노드 `Standard_D8as_v5` ×1 | 실행 시간 (약 $0.424/시간) | 02장부터 07장 삭제까지 계속 켜져 있습니다 |
| AKS 컨트롤 플레인 | Free 계층 | 02장 `az aks create`에서 `--tier`를 지정하지 않아 Free 계층으로 만들어집니다 |
| ACR Premium | 일 단위 (약 $1.67/일) | 03장 7)에서 만든 레지스트리입니다. 샘플 azd 템플릿이 만드는 레지스트리와 같은 Premium SKU입니다 |
| 모델 `gpt-oss-120b` GlobalStandard | 토큰 사용량 | 이 실습은 수십 번 호출하므로 소액입니다 |
| Storage(ZRS), App Insights + Log Analytics | 용량, 트랜잭션, 수집량 | 스냅샷 1개가 약 27 KB이고, 로그 수집량도 적습니다 |
| Blob private endpoint | 시간 + 처리량 | 03장 2)에서 Storage와 함께 만듭니다 |

전체 실습(약 155분) 기준 예상 비용: **USD $2–4 수준**입니다. AKS 노드 2대(시간당 약 $0.70)가 대부분을 차지하고, ACR, 모델 토큰, 로그 수집이 소액 더해집니다. 07장 정리를 미루면 노드 요금이 계속 쌓입니다.

---

## 태그 범례

| 태그 | 의미 |
|------|------|
| 🟢 **실행** | 직접 입력하거나 수행하는 단계 |
| 👁️ **설명** | 왜 이 단계를 하는지 이해하기 위한 읽기 전용 안내 |
| 📋 **예상 출력** | 2026-12-05\~08 검증 때 실제로 나온 출력(가림 처리)이며, 결과를 비교하는 기준. 장별 날짜는 각 장의 범례 참고 |
| ⚠️ **주의** | 비용, 순서, 권한, 해석 제한 안내 |

---

## 트러블슈팅 색인

| 증상 | 참조 모듈 |
|------|-----------|
| 확장 버전이 beta로 남거나, 권한·quota·모델 확인이 실패한다 | [docs/01-prerequisites.md#트러블슈팅](docs/01-prerequisites.md#트러블슈팅) |
| AKS 생성, 요구사항 검사, `kubectl` 권한(`Forbidden`)에서 막힌다 | [docs/02-provision-aks.md#트러블슈팅](docs/02-provision-aks.md#트러블슈팅) |
| Foundry 계정 생성(`--agent-hosting-*`)이 실패하거나 클러스터에 Foundry 구성 요소가 보이지 않는다 | [docs/03-provision-foundry.md#트러블슈팅](docs/03-provision-foundry.md#트러블슈팅) |
| 이미지 빌드, 버전 활성화, 모델 권한, 호출 출력이 기대와 다르다 | [docs/04-deploy-invoke-agent.md#트러블슈팅](docs/04-deploy-invoke-agent.md#트러블슈팅) |
| 직접 만든 에이전트의 버전 실패, 모델 권한 오류, 도구 미호출, `az rest` 출력의 한글 깨짐(cp949), 세션 로그의 `agents` traceback 경고 | [docs/05-build-agent-framework-agent.md#트러블슈팅](docs/05-build-agent-framework-agent.md#트러블슈팅) |
| egress 정책 연결 실패, Audit 기록 없음, Enforced로 바꾼 뒤 `egress_policy_denied`(403) | [docs/06-egress-control.md#트러블슈팅](docs/06-egress-control.md#트러블슈팅) |
| 스냅샷 초기화 실패(`Degraded`), trace 누락, 세션 로그의 `:4318` 연결 거부, 노드 축소 뒤 `HTTP 503`, 리소스 삭제·purge 등 실습 전체에서 겪은 문제 모음 | [docs/07-troubleshooting-cleanup.md#트러블슈팅](docs/07-troubleshooting-cleanup.md#트러블슈팅) |

---

## 스크립트

| 파일 | 용도 |
| --- | --- |
| `scripts/Test-AksRequirements.ps1` | AKS 클러스터가 BYO AKS 요구사항(버전, SKU, 네트워크, OIDC·Workload Identity, Kata sandbox 풀, 노드 이미지)을 만족하는지 검사(02장) |
| `scripts/Get-SandboxPlacement.ps1` | (선택) Pod별 노드·RuntimeClass·노드 레이블을 판정. 07장에 정리한 V1·V4 결과를 재현할 때 사용 |
| `scripts/Get-SessionSnapshot.ps1` | (선택) 스냅샷 이벤트 로그, Blob 트랜잭션 메트릭, (가능하면) Blob 목록을 조회. 07장에 정리한 V2 결과를 재현할 때 사용 |
| `scripts/Get-AgentTelemetry.ps1` | (선택) App Insights의 requests·dependencies·traces 건수와 최근 항목을 조회. 07장에 정리한 V3 결과를 재현할 때 사용 |
| `scripts/lib/*.psm1` | 위 스크립트의 판정 로직(`AksRequirements`, `SandboxPlacement`, `SnapshotBlob`)과 문서 민감정보 검사(`Redaction`) |
| `samples/seoul-time-agent/` | 05장에서 빌드·배포하는 Microsoft Agent Framework 샘플 에이전트(`main.py`, `requirements.txt`, `Dockerfile`) |
| `tests/DocStyle.Tests.ps1` | README와 각 모듈이 이 가이드의 형식(섹션 순서, 태그, 내비게이션, 링크·앵커)을 지키는지 검사 |

판정 로직과 문서 형식은 Pester로 테스트합니다.

```powershell
# 문서 형식과 도우미 스크립트 단위 테스트를 상세 출력으로 실행
Invoke-Pester tests -Output Detailed
```

---

## 검증 환경

| 항목 | 값 |
| --- | --- |
| 검증 날짜 | 2026-12-05\~08 |
| 리전 | Korea Central (Foundry, AKS, Storage, ACR, App Insights 모두) |
| AKS | 1.36.3, Azure CNI Overlay, Azure RBAC, system `Standard_D4ds_v5` ×1, sandbox `Standard_D8as_v5` ×1 (AzureLinux3, Kata) |
| 모델 | `gpt-oss-120b` v1, GlobalStandard, capacity 10 |
| 샘플 | [`Azure-Samples/foundry-hosted-agents-on-your-aks`](https://github.com/Azure-Samples/foundry-hosted-agents-on-your-aks) 커밋 `7f7e4c3` |
| 도구 | Azure CLI 2.94.0 (`aks-preview` 22.0.0b17, `application-insights` 1.2.3), azd 1.40.1 (`azure.ai.agents` 1.3.0, `azure.ai.projects` 1.1.2, `microsoft.foundry` 1.3.0), kubectl v1.37.2, kubelogin v0.2.22, PowerShell 7, Pester 6 |
| Foundry 확장 | `Microsoft.Foundry.HostedAgents` (preview release train), 컴포넌트 이미지 `0.20261202.3` |

---

## 참고 자료

- [Hosted agent on your own AKS cluster (preview)](https://learn.microsoft.com/en-us/azure/foundry/agents/concepts/hosted-agent-own-aks)
- [Prerequisites and AKS requirements](https://learn.microsoft.com/en-us/azure/foundry/agents/how-to/hosted-agent-own-aks-prerequisites)
- [Feature availability and limitations (preview)](https://learn.microsoft.com/en-us/azure/foundry/agents/concepts/hosted-agent-own-aks-feature-availability)
- [Quickstart: Deploy a hosted agent to AKS](https://learn.microsoft.com/en-us/azure/foundry/agents/quickstarts/quickstart-hosted-agent-own-aks)
- [Azure Retail Prices API](https://learn.microsoft.com/en-us/rest/api/cost-management/retail-prices/azure-retail-prices)
