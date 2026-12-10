# 발표 스크립트 — Foundry Hosted Agent on your own AKS

3장 · L200 · 예상 4분 57초

## 1. Hosted agent on your own AKS란? — Foundry가 관리·호출을 맡고, 에이전트 컨테이너는 내 AKS의 Kata 격리 노드에서 실행
_1분 34초 · 593자_

오늘은 Foundry에 새로 나온 preview 기능, Hosted agent on your own AKS를 세 장으로 정리해 보겠습니다. 줄여서 BYO AKS라고 부를게요.

한 문장으로 말하면 이렇습니다. Foundry가 에이전트의 관리와 호출을 맡고, 실제 에이전트 컨테이너는 우리 AKS에서 돕니다.

왼쪽 카드부터 보시면, 위쪽 Foundry가 관리와 호출을 맡는 쪽이에요. 에이전트 정의와 버전을 관리하고, 인증된 호출을 라우팅합니다. 클러스터에 들어가는 플랫폼 구성 요소도 Foundry가 배포하고 업데이트해 줍니다. 아래쪽 AKS는 실행을 맡는 쪽입니다. 에이전트 컨테이너는 Kata VM으로 격리된 sandbox 노드 풀에서 돌고요, 네트워크와 ID, Storage, ACR은 모두 우리 구독에 있습니다.

오른쪽 표는 Learn 문서의 공동 운영 모델을 그대로 옮긴 거예요. Microsoft는 Agent Service와 API, 플랫폼 구성 요소, 호출 라우팅, 서비스 상태를 책임집니다. 우리는 클러스터와 노드 풀, 네트워크, ID와 Storage, 그리고 에이전트 코드와 용량, 모니터링을 책임지죠. 그러니까 도입 전에 이 오른쪽 열을 누가 맡을지부터 정하셔야 합니다.

아래 한 줄도 기억해 주세요. fully managed 호스팅과 다른 점은 인프라가 어디에 있느냐입니다. 그리고 이 방식은 Foundry 리소스를 만들 때 고릅니다.

그럼 굳이 내 AKS에서 돌리면 무엇이 좋을까요? 다음 장에서 이점을 네 가지로 보겠습니다.

> 출처: Microsoft Learn — Hosted agents on your own AKS cluster (concepts, 2026-12-03 업데이트): https://learn.microsoft.com/en-us/azure/foundry/agents/concepts/hosted-agent-own-aks · Feature availability (2026-12-08 업데이트): https://learn.microsoft.com/en-us/azure/foundry/agents/concepts/hosted-agent-own-aks-feature-availability

## 2. 왜 내 AKS에서 실행하나? — 기존 AKS 거버넌스·네트워크·운영 관행 안에서 hosted agent를 실행
_1분 42초 · 684자_

방금 역할이 어떻게 나뉘는지 봤는데요, 그럼 왜 이 방식을 고를까요? 핵심은 이미 운영하는 AKS의 거버넌스, 네트워크, 운영 관행 안에서 hosted agent를 돌릴 수 있다는 겁니다.

카드 네 장의 제목은 Learn 문서가 꼽은 이유 네 가지고요, 아래 작은 글씨는 저희가 Korea Central에서 직접 확인한 근거입니다.

첫 번째, 기존 Kubernetes 거버넌스 경계를 그대로 씁니다. 세션 Pod가 kata-vm-isolation 런타임으로 sandbox 노드에 뜨는 걸 확인했어요.

두 번째, 네트워크와 ID, Storage, ACR을 우리가 관리합니다. 세션 스냅샷은 Blob private endpoint로 저장됐습니다. 권한은 workload MI와 agent identity로 나눴고, egress 정책도 Audit에서 Enforced까지 걸어 봤어요.

세 번째, 용량과 정책, 모니터링 관행을 그대로 가져갑니다. sandbox 노드 풀을 한 대에서 두 대로 늘렸다가 다시 한 대로 줄여 봤고, trace는 Application Insights에 모였습니다.

네 번째, 배포와 호출, 플랫폼 구성 요소 관리는 여전히 Foundry가 합니다. az rest와 azd로 버전을 만들고 호출했고, 포털에서도 에이전트가 그대로 보였죠.

다만 아래 고려사항은 꼭 챙기셔야 해요. 아직 preview라서 fully managed와 기능 차이가 있습니다. 노드를 줄이면 그 노드에 있던 활성 세션은 HTTP 503을 받고요. egress를 Enforced로 걸 때는 모델 경로인 openai 경로를 허용해야 응답이 옵니다.

그럼 이 구성 요소들이 실제로 어떻게 연결될까요? 마지막 장에서 호출 흐름을 번호 순서대로 따라가 보겠습니다.

> 출처: Microsoft Learn — Why host agents on your own AKS cluster? (concepts): https://learn.microsoft.com/en-us/azure/foundry/agents/concepts/hosted-agent-own-aks · 검증 근거: 이 저장소 README 검증 결과 요약, docs/04·06·07 (Korea Central, 2026-12-05~08)

## 3. 구성 요소와 호출 흐름 — Foundry는 관리·라우팅을, 실행과 데이터는 내 구독에서
_1분 41초 · 707자_

이점을 봤으니 이제 구성 요소가 어떻게 이어지는지 그림으로 보겠습니다. 핵심은 Foundry는 관리와 라우팅만 하고, 실행과 데이터는 우리 구독 안에 머문다는 점이에요.

동그라미 번호를 따라가시면 됩니다. 먼저 개발자가 에이전트 이미지를 Container Registry에 올리고, Foundry Agent Service에 버전을 만든 다음 호출을 보냅니다. 이게 1번과 2번이에요.

3번, Agent Service는 이 요청을 우리 AKS 클러스터로 라우팅합니다. 클러스터 안에는 foundry-system이라는 구성 요소들이 있어요. router, controller, egress 프록시, 텔레메트리 수집기가 여기 들어 있습니다.

4번, 이 구성 요소가 sandbox 노드 풀에 세션 Pod를 띄웁니다. 이미지는 점선처럼 Container Registry에서 pull 하고요. 5번, 에이전트가 모델을 부를 때는 egress 프록시를 거쳐 Foundry Models의 gpt-oss-120b로 나갑니다.

6번, 세션 스냅샷은 private endpoint를 거쳐 우리 Storage Account에 저장됩니다. 7번, trace와 log는 수집기를 거쳐 Application Insights로 모이죠.

왼쪽 아래 Managed Identity도 보시죠. hosting identity는 확장 설치를, workload identity는 Storage 쓰기를, agent identity는 모델 호출 권한을 맡습니다.

그래서 문제가 생기면 이 그림으로 Foundry 쪽인지, 우리 클러스터 쪽인지부터 나눠 보시면 됩니다. 실제 구축 순서와 명령어, 트러블슈팅은 저장소 가이드에 정리해 두었으니 직접 따라 해 보시길 권합니다. 들어 주셔서 감사합니다.

> 출처: 이 저장소 README 아키텍처, docs/03 연결 구조, docs/06 egress 제어 (Korea Central 검증, 2026-12-05~08) · Microsoft Learn concepts: https://learn.microsoft.com/en-us/azure/foundry/agents/concepts/hosted-agent-own-aks
