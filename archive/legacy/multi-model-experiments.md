# Multi-Model Experiment Setup

이 가이드는 `gpt-oss-20B`, `phi4-instruct`, `qwen3-14B-instruct` 모델을 두 가지 모드(직답, 구조화 출력)로 실험할 수 있도록 로컬 환경을 구성하는 방법을 정리합니다. 모델별 시스템 프롬프트는 각 공식 안내문(예: [Introducing GPT-OSS](https://openai.com/index/introducing-gpt-oss/), [OpenAI Harmony](https://github.com/openai/harmony), [Phi-4 논문](https://arxiv.org/pdf/2412.08905), [Microsoft Phi-4 HF 카드](https://huggingface.co/microsoft/phi-4))의 지침을 반영했습니다.

## 0. 빠르게 훑어보기
- 모델 실행: `./scripts/run_ollama_model.sh --model <name> "<prompt>"`
- 프롬프트/스키마 테스트: `python scripts/test_ollama_modes.py --model <name> --style <chat|structured> --thinking <direct|reason> --prompt "..."`
- 시스템 프롬프트는 `prompts/` 디렉터리에서 모델별·모드별로 제공됩니다 (예: `gpt_oss_system_chat.txt`, `gpt_oss_system_structured.txt`, `system_structured.txt`).

## 1. 공통 준비
- GPU 메모리 요구 사항이 크므로 24GB 이상 VRAM을 권장합니다 (gpt-oss-20B ≥ 24GB, qwen3-14B ≥ 18GB, phi4 ≥ 12GB).
- Docker + NVIDIA Container Toolkit를 설치하면 vLLM 이미지를 쉽게 활용할 수 있습니다.
- `prompts/` 디렉터리에 있는 시스템 프롬프트와 `schemas/qa_response.json`을 공통으로 사용합니다.

## 2. 모델별 런타임 추천

| 모델 | 권장 런타임 | 비고 |
| --- | --- | --- |
| `phi4-instruct` | Ollama | 9GB GGUF, `models/phi4-instruct.Modelfile` 제공 |
| `gpt-oss-20B` | Ollama 또는 vLLM | Ollama `gpt-oss:20b`, Harmony 포맷. vLLM JSON 가이드 디코딩 지원 |
| `qwen3-14B-instruct` | vLLM 또는 Ollama (공식 GGUF 제공 시) | Function Calling 가이드 존재, vLLM에서 JSON schema 강제 가능 |

## 3. phi4-instruct (Ollama)

### 모델 준비
```bash
./scripts/run_ollama_model.sh --model phi4-instruct "테스트 프롬프트"
```

### 직답 모드
```bash
curl http://localhost:11434/api/chat \
  -H "Content-Type: application/json" \
  -d @<(jq -n \
    --arg system "$(cat prompts/system_direct.txt)" \
    --arg prompt "독도는 어디에 있나요?" \
    '{model:"phi4-instruct", messages:[{role:"system", content:$system}, {role:"user", content:$prompt}], options:{temperature:0.2, top_p:0.9}}')
```

### 구조화 출력 모드
Ollama 0.4 이상에서는 `format` 값에 **JSON Schema 객체 자체**를 넣습니다.
```bash
curl http://localhost:11434/api/chat \
  -H "Content-Type: application/json" \
  -d @<(jq -n \
    --arg system "$(cat prompts/system_structured.txt)" \
    --arg prompt "독도의 기후와 관광 정보를 요약해줘." \
    --argjson schema "$(cat schemas/qa_response.json)" \
    '{model:"phi4-instruct", format:$schema, messages:[{role:"system", content:$system}, {role:"user", content:$prompt}], options:{temperature:0.2}}')
```

> 참고: Microsoft의 [Phi-4 모델 카드](https://huggingface.co/microsoft/phi-4)와 논문([2412.08905](https://arxiv.org/pdf/2412.08905))에서는 JSON 기반 툴 호출 포맷과 함수 서명이 제시되어 있습니다. `prompts/system_structured.txt`는 해당 권장사항을 반영하여, JSON 키 외의 설명을 출력하지 않도록 설계되었습니다.

## 4. gpt-oss-20B (Harmony)

### Ollama 모델 준비
```bash
./scripts/run_ollama_model.sh --model gpt-oss:20b --pull --no-run
```

`prompts/gpt_oss_system_chat.txt`와 `prompts/gpt_oss_system_structured.txt`는 OpenAI의 Harmony 저장소에서 제시하는 “정확한 JSON 스키마를 준수해야 한다”는 지침(예: *You should respond with valid JSON that matches the schema exactly* — [github.com/openai/harmony](https://github.com/openai/harmony))과 [Introducing GPT-OSS](https://openai.com/index/introducing-gpt-oss/) 블로그의 보수적 안전 정책을 반영했습니다.

### Ollama 직답 모드
```bash
curl http://localhost:11434/api/chat \
  -H "Content-Type: application/json" \
  -d @<(jq -n \
    --arg system "$(cat prompts/gpt_oss_system_chat.txt)" \
    --arg prompt "독도의 역사적 배경을 알려줘." \
    '{model:"gpt-oss:20b", messages:[{role:"system", content:$system}, {role:"user", content:$prompt}], options:{temperature:0.2, top_p:0.9}}')
```

### Ollama 구조화 출력 모드
```bash
curl http://localhost:11434/api/chat \
  -H "Content-Type: application/json" \
  -d @<(jq -n \
    --arg system "$(cat prompts/gpt_oss_system_structured.txt)" \
    --arg prompt "독도 관련 최신 소식을 요약해줘." \
    --argjson schema "$(cat schemas/qa_response.json)" \
    '{model:"gpt-oss:20b", format:$schema, messages:[{role:"system", content:$system}, {role:"user", content:$prompt}], options:{temperature:0.2}}')
```

### vLLM 컨테이너 (OpenAI 호환 API 필요 시)
```bash
docker run --gpus all --rm -it -p 8000:8000 \
  -v $HOME/.cache/huggingface:/root/.cache/huggingface \
  vllm/vllm-openai:latest \
  --model openai/gpt-oss-20b \
  --max-model-len 8192 \
  --guided-decoding-backend json \
  --disable-log-requests
```

```bash
curl http://localhost:8000/v1/chat/completions \
  -H "Content-Type: application/json" \
  -d @<(jq -n \
    --arg system "$(cat prompts/gpt_oss_system_chat.txt)" \
    --arg prompt "독도는 어디에 있나요?" \
    '{model:"openai/gpt-oss-20b", temperature:0.2, messages:[{role:"system", content:$system}, {role:"user", content:$prompt}]}' )
```

```bash
curl http://localhost:8000/v1/chat/completions \
  -H "Content-Type: application/json" \
  -d @<(jq -n \
    --arg system "$(cat prompts/gpt_oss_system_structured.txt)" \
    --arg prompt "독도에 대한 최신 뉴스를 정리해줘." \
    --argjson schema "$(cat schemas/qa_response.json)" \
    '{model:"openai/gpt-oss-20b", temperature:0.2, guided_json:$schema, messages:[{role:"system", content:$system}, {role:"user", content:$prompt}]}' )
```

## 5. qwen3-14B-instruct

### 옵션 A: vLLM (권장)
```bash
docker run --gpus all --rm -it -p 8001:8000 \
  -v $HOME/.cache/huggingface:/root/.cache/huggingface \
  vllm/vllm-openai:latest \
  --model qwen/Qwen2.5-14B-Instruct \
  --max-model-len 8192 \
  --guided-decoding-backend json
```

직답/구조화 출력 호출은 위 gpt-oss-20B 예시에서 모델 이름과 포트만 변경하면 됩니다.

### 옵션 B: Ollama (GGUF 사용 시)
1. GGUF 파일을 다운로드하여 `models/qwen3-14b-instruct.Modelfile`을 작성합니다.
   ```
   FROM ./path/to/qwen3-14b-instruct.Q6_K.gguf
   ```
2. `ollama create qwen3-14b-instruct -f models/qwen3-14b-instruct.Modelfile`
3. phi4 예시와 동일한 `curl` 명령에서 모델 이름만 교체하여 실행합니다.

## 6. 실험 자동화를 위한 팁

- `jq`를 사용해 JSON 요청을 템플릿으로 만들었습니다. macOS나 Linux에서는 `brew install jq` 또는 `apt install jq`.
- Python 스크립트 사용 시 `pip install requests`로 의존성을 설치하세요.
- `python scripts/test_ollama_modes.py --model <name> --style structured` 명령으로 네 가지 조합(직답/추론 × 채팅/구조화)을 빠르게 검증할 수 있습니다.
- 여러 시나리오를 반복하려면 `scripts/` 디렉터리에 Bash 스크립트를 추가해 위 명령을 래핑합니다.
- 구조화 출력이 깨질 때는
  1. 온도와 탑-p를 낮춘다.
  2. 스키마를 단순화한다.
  3. vLLM에서 `--guided-decoding-backend lm-format-enforcer`로 변경해본다.

## 7. 검증 체크리스트
- [ ] 각 모델이 정상적으로 로드되는지 (`ollama list`, `docker logs`).
- [ ] 직답 모드에서 체인 오브 쏘트가 출력되지 않는지.
- [ ] 구조화 출력이 JSON Lint에서 유효성 검사를 통과하는지.
- [ ] 응답 지연과 GPU 사용량을 모니터링할 스크립트가 준비됐는지.

필요 시 추가 스키마나 프롬프트 변형을 만들어 `schemas/`, `prompts/` 폴더에 확장하세요.
