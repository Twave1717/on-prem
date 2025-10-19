## Ollama Multi-Model Launcher

이 저장소에는 Ollama에서 여러 개의 오픈웨이트 모델(`phi4-instruct`, `gpt-oss:20b`, `qwen3-14b-instruct` 등)을 실행·테스트할 수 있는 공용 스크립트와 프롬프트/스키마가 포함되어 있습니다.

### 준비 사항
- [Ollama](https://ollama.com/)가 설치되어 있어야 합니다.
- 모델 최초 실행 시 Ollama 라이브러리에서 가중치를 다운로드합니다. 예) `phi4` ≈ 9GB, `gpt-oss:20b` ≈ 19GB.

### 실행 방법
1. 공용 실행 스크립트
   ```bash
   ./scripts/run_ollama_model.sh --model phi4-instruct "독도에 대해 설명해줘."
   ./scripts/run_ollama_model.sh --model gpt-oss:20b --pull   # 최초에는 --pull로 라이브러리에서 가져옵니다.
   ```
   프롬프트를 생략하면 지정된 모델로 인터랙티브 모드가 시작됩니다. 기존 `run_phi4_instruct.sh`는 호환성을 위해 그대로 동작하며 내부적으로 새 스크립트를 호출합니다.
2. 구조화 출력/직답/추론 모드 테스트
   ```bash
   python scripts/test_ollama_modes.py --model phi4-instruct --style structured --thinking direct
   python scripts/test_ollama_modes.py --model gpt-oss:20b --style chat --thinking reason --prompt "Harmony 포맷을 요약해줘."
   ```

### 환경 변수
- `OLLAMA_MODEL_NAME` : 기본 모델 이름(스크립트 옵션으로 재지정 가능, 기본값은 `phi4-instruct`).
- `OLLAMA_MODEL_FILE` : 기본 Modelfile 경로. 지정하지 않으면 `models/<모델명>.Modelfile`을 자동 탐색합니다.
- `OLLAMA_HOST` : 원격 Ollama 서버 주소. 기본값은 `http://127.0.0.1:11434`.

### 직접 API 호출 예시
Ollama REST API는 모델에 관계없이 동일한 엔드포인트를 사용합니다. 아래 예시는 `phi4-instruct`를 호출합니다.

```python
import requests

resp = requests.post(
    "http://localhost:11434/api/chat",
    json={
        "model": "phi4-instruct",
        "messages": [
            {"role": "user", "content": "독도의 지리적 특징을 요약해줘."}
        ],
    },
    timeout=60,
)

resp.raise_for_status()
print(resp.json()["message"]["content"])
```

## 다중 모델 실험 가이드

`gpt-oss-20B`, `phi4-instruct`, `qwen3-14B-instruct`를 직답 모드와 구조화 출력 모드로 테스트하려면 `docs/multi-model-experiments.md` 문서를 참고하세요. 필요한 시스템 프롬프트와 JSON Schema 샘플은 `prompts/`, `schemas/` 디렉터리에 포함되어 있습니다.
