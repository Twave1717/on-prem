# Ollama + LiteLLM 클러스터 운영 가이드

이 문서는 Ollama 기반 멀티 모델 인스턴스를 자동으로 기동하고, LiteLLM 프록시로 묶어 큐잉/부하분산을 수행하는 절차를 설명합니다. 기본 가정은 구조화 출력(JSON Schema) + 비-리저닝(Instruct) 모드입니다.

## 폴더 구조 요약

- `scripts/cluster/ollama_cluster_up.sh` : 모델 복수 개를 GPU/포트별로 띄움
- `scripts/cluster/ollama_cluster_down.sh` : 위에서 생성한 인스턴스 정리
- `scripts/cluster/proxy_up.sh` / `proxy_down.sh` : LiteLLM 프록시 기동/종료
- `scripts/cluster/test_cluster.py` : 단일/다중 요청 스모크 테스트
- `scripts/cluster/render_litellm_config.py` : 상태 파일 → LiteLLM YAML 생성기
- `configs/generated/litellm.cluster.yaml` : 자동 생성되는 프록시 설정
- `schemas/trip_plan.schema.json` : 구조화 출력 기본 스키마 (필요시 교체)
- `prompts/system_structured.txt` : instruct + structured output 시스템 프롬프트

## 1. Ollama 클러스터 기동

```bash
# 기본값: {"phi4":1,"gpt-oss:20b":1}, GPU 0, 포트 18000부터 사용
./scripts/cluster/ollama_cluster_up.sh

# 예시: phi4 2개, gpt-oss:20b 3개를 GPU 0,1에 분산
./scripts/cluster/ollama_cluster_up.sh \
  --models '{"phi4":2,"gpt-oss:20b":3}' \
  --gpus "0,1" \
  --base-port 18000 \
  --num-parallel 1 \
  --max-queue 128 \
  --keep-alive 10m
```

- 스크립트는 `run/cluster_state.json`에 인스턴스 정보(포트, GPU, PID)를 기록합니다.
- 각 replica는 독립 `ollama serve` 프로세스로 동작하며 로그는 `run/<모델>_r<번호>.log`에 저장됩니다.

## 2. LiteLLM 프록시 실행

```bash
# Docker (기본) 방식 – host 네트워크를 사용하므로 로컬 127.0.0.1:* 포트를 그대로 접근
./scripts/cluster/proxy_up.sh

# Native litellm 설치 후 직접 실행하고 싶다면
./scripts/cluster/proxy_up.sh --mode native --port 4000
```

- 프록시 실행 시 `configs/generated/litellm.cluster.yaml`이 자동 생성됩니다.
- Docker 모드에서는 컨테이너 이름이 기본 `litellm-proxy`이며, 로그는 `run/litellm_proxy.log`에 기록됩니다.

## 3. 프록시 동작 확인

```bash
# 단일 요청 + 동시 다중 요청(기본 4개)을 연이어 실행
python3 scripts/cluster/test_cluster.py \
  --endpoint http://localhost:4000 \
  --model phi4-instruct-structured \
  --schema schemas/trip_plan.schema.json \
  --clients 4

# gpt-oss:20b alias 테스트
python3 scripts/cluster/test_cluster.py \
  --model gpt-oss-20b-structured \
  --prompt "3일 부산 먹거리 투어 계획" \
  --clients 8
```

- 요청 본문은 `response_format.json_schema`를 사용하여 구조화 출력을 강제합니다.
- `keep_alive` 기본값은 `10m`로 설정되어 있어 자주 쓰는 모델은 VRAM에 오래 남도록 합니다.

## 4. 종료 절차

```bash
./scripts/cluster/proxy_down.sh    # LiteLLM 종료
./scripts/cluster/ollama_cluster_down.sh
```

- `proxy_down.sh`는 Docker/native 방식 모두 지원합니다(`--mode docker|native|auto`).
- `ollama_cluster_down.sh`는 상태 파일을 읽어 각 PID를 순차적으로 종료합니다.

## 5. 멀티 GPU 확장 팁

- `--gpus "0,1,2,3"`처럼 GPU 리스트를 늘리면 replica가 라운드로빈으로 배치됩니다.
- A100 등 여러 GPU를 사용할 때도 동일 스크립트를 그대로 사용하되, 포트 충돌이 나지 않도록 `--base-port`를 조절하세요.
- `configs/generated/litellm.cluster.yaml`에는 각 모델 별 replica들이 `simple-shuffle` 전략으로 등록됩니다. 필요하면 직접 수정해 가중치 라우팅 등을 구성할 수 있습니다.

## 6. 의존성 & 체크리스트

- 필수 명령어: `ollama`, `jq`, `curl`, `python3`, (`docker` 혹은 `litellm` CLI)
- 모델 사전 다운로드: `ollama pull phi4`, `ollama pull gpt-oss:20b` (스크립트에서 자동 시도)
- `schemas/` 및 `prompts/`는 필요에 따라 복제하여 모델별 전용 구성을 만들어 사용할 수 있습니다.
- 문제 발생 시 `run/*.log`와 `run/cluster_state.json`을 먼저 확인하세요.
