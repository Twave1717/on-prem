## 개요

이 저장소는 **Ollama + LiteLLM** 조합으로 여러 오픈웨이트 모델(`phi4`, `gpt-oss:20b` 등)을 구조화 출력(Structured Output) + Instruct 모드로 운영하기 위한 스크립트 묶음입니다. 하나의 명령으로 다수의 Ollama 인스턴스를 GPU/포트별로 띄우고, LiteLLM 프록시를 통해 큐잉/부하 분산을 수행합니다.

> 기존 단일 모델 실행 스크립트는 `archive/legacy/`에 보관되어 있습니다.

## 빠른 시작

```bash
# 1) 모델 복수개 기동 (예: phi4 2개)
./scripts/cluster/ollama_cluster_up.sh

# 2) LiteLLM 프록시 실행 (Docker 기본)
./scripts/cluster/proxy_up.sh --mode native

# 3) 프록시 연동 테스트 (단일 + 동시 요청)
python3 scripts/cluster/test_cluster.py --model phi4-instruct-structured

# 4) 종료
./scripts/cluster/proxy_down.sh
./scripts/cluster/ollama_cluster_down.sh
```

`ollama_cluster_up.sh` 실행 시 `run/cluster_state.json`에 모든 인스턴스 정보가 기록되며, `proxy_up.sh`는 해당 상태 파일을 기반으로 LiteLLM 설정을 자동 생성합니다.

## 주요 스크립트

| 스크립트 | 설명 |
| --- | --- |
| `scripts/cluster/ollama_cluster_up.sh` | `--models '{"phi4":2,"gpt-oss:20b":3}'` 형태로 모델/복제 수를 지정해 Ollama 서버를 다중 실행 |
| `scripts/cluster/ollama_cluster_down.sh` | 상태 파일을 읽어 모든 Ollama 프로세스를 종료 |
| `scripts/cluster/proxy_up.sh` | LiteLLM 프록시 기동 (docker/native 지원) |
| `scripts/cluster/proxy_down.sh` | LiteLLM 프록시 종료 |
| `scripts/cluster/test_cluster.py` | 구조화 출력 JSON을 이용한 단일/동시 요청 스모크 테스트 |
| `scripts/cluster/render_litellm_config.py` | `cluster_state.json` → LiteLLM YAML 변환 |

## 구성 요소

- `configs/generated/` : 자동 생성 LiteLLM 설정 저장소
- `prompts/` : 시스템/추론 프롬프트 (기본 instruct + structured output)
- `schemas/` : JSON Schema 샘플 (`trip_plan.schema.json` 포함)
- `models/phi4-instruct.Modelfile` : 로컬 Modelfile 예시
- `run/` : 실행 중인 PID/로그/상태 파일이 생성되는 위치
- `archive/legacy/` : 이전 단일 모델 실행 스크립트 및 문서 백업

## 문서

- `docs/cluster_playbook.md` : 전체 운영 절차, 확장(TPU/A100 등) 팁, 의존성 체크리스트를 상세히 다룹니다.

## 필요 의존성

- 필수: `ollama`, `jq`, `curl`, `python3`, `requests` (테스트 스크립트)
- Docker 모드 사용 시: `docker`
- Native 프록시 모드 사용 시: `litellm` CLI

> `gpt-oss:20b` 모델은 최신 Ollama 버전이 필요합니다. `ollama --version`으로 버전을 확인하고, 0.4.0 이상을 권장합니다.

## LiteLLM 프록시 실행

기본적으로 프록시는 **native** 모드로 실행하도록 구성되어 있습니다. 처음 한 번만 아래 명령으로 의존성을 설치한 뒤 스크립트를 실행하세요.

```bash
python3 -m pip install 'litellm[proxy]'
./scripts/cluster/proxy_up.sh --mode native
```

Docker 이미지(`ghcr.io/berriai/litellm:main`)를 사용하려면 `--mode docker`를 지정하세요. 이 경우 컨테이너 내부의 기본 Azure 예제 설정이 로드되지 않도록 `config.yaml`이 정상적으로 마운트되었는지 반드시 확인해야 합니다.

## 문제 해결

1. **모델 다운로드 실패** : `ollama pull <model>`을 수동으로 실행한 뒤 다시 시도하세요.
2. **LiteLLM 프록시가 Ollama에 연결 안 됨** : Docker를 사용할 경우 호스트 네트워크(`--network host`)를 사용했는지 확인하세요.
3. **GPU 메모리 부족** : `--models` 카운트를 줄이거나 `keep_alive` 시간을 짧게 조절하고, 필요 시 `OLLAMA_NUM_PARALLEL` 값을 낮추세요.

## 라이선스 / 기타

- 각 모델 라이선스는 모델 배포처(Hugging Face, Ollama Library 등)를 참고하세요.
- 스크립트 자체는 MIT 라이선스로 사용할 수 있도록 구성되어 있습니다. (별도 LICENSE 파일 준비 예정)
