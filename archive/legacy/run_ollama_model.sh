#!/usr/bin/env bash
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
DEFAULT_MODEL="${OLLAMA_MODEL_NAME:-phi4-instruct}"
DEFAULT_FILE="${OLLAMA_MODEL_FILE:-}"

usage() {
  cat <<'EOF'
Usage: run_ollama_model.sh [options] [prompt...]

Options:
  -m, --model NAME        Ollama model name (default: env OLLAMA_MODEL_NAME or phi4-instruct)
  -f, --file PATH         Modelfile to create the model from (defaults to models/<NAME>.Modelfile if present)
      --pull              Force pulling the model from the Ollama library instead of creating from a Modelfile
      --no-run            Only ensure the model exists; do not start an interactive session
  -h, --help              Show this help message

Examples:
  ./scripts/run_ollama_model.sh --model phi4-instruct "독도에 대해 설명해줘."
  ./scripts/run_ollama_model.sh --model gpt-oss:20b --pull
  ./scripts/run_ollama_model.sh            # interactive session with default model
EOF
}

MODEL_NAME="$DEFAULT_MODEL"
MODEL_FILE="$DEFAULT_FILE"
FORCE_PULL=0
RUN_SESSION=1
PROMPT_ARGS=()

while [[ $# -gt 0 ]]; do
  case "$1" in
    -m|--model)
      [[ $# -lt 2 ]] && { echo "Missing value for $1" >&2; exit 1; }
      MODEL_NAME="$2"
      shift 2
      ;;
    -f|--file)
      [[ $# -lt 2 ]] && { echo "Missing value for $1" >&2; exit 1; }
      MODEL_FILE="$2"
      shift 2
      ;;
    --pull)
      FORCE_PULL=1
      shift
      ;;
    --no-run)
      RUN_SESSION=0
      shift
      ;;
    -h|--help)
      usage
      exit 0
      ;;
    --)
      shift
      PROMPT_ARGS+=("$@")
      break
      ;;
    -*)
      echo "Unknown option: $1" >&2
      usage
      exit 1
      ;;
    *)
      PROMPT_ARGS+=("$1")
      shift
      ;;
  esac
done

if [[ -z "$MODEL_FILE" ]]; then
  CANDIDATE="$REPO_ROOT/models/${MODEL_NAME}.Modelfile"
  [[ -f "$CANDIDATE" ]] && MODEL_FILE="$CANDIDATE"
fi

ensure_model() {
  if ollama list 2>/dev/null | awk 'NR>1 {print $1}' | grep -qx "$MODEL_NAME"; then
    return 0
  fi

  if [[ "$FORCE_PULL" -eq 1 ]]; then
    echo "Pulling Ollama model '$MODEL_NAME' from remote registry ..."
    ollama pull "$MODEL_NAME"
    return 0
  fi

  if [[ -n "$MODEL_FILE" && -f "$MODEL_FILE" ]]; then
    echo "Creating Ollama model '$MODEL_NAME' from $MODEL_FILE ..."
    ollama create "$MODEL_NAME" -f "$MODEL_FILE"
    return 0
  fi

  echo "Model '$MODEL_NAME' not found locally."
  echo "Use --pull to download it from the Ollama library or provide a Modelfile via --file."
  exit 1
}

ensure_model

[[ "$RUN_SESSION" -eq 0 ]] && exit 0

if [[ ${#PROMPT_ARGS[@]} -gt 0 ]]; then
  PROMPT="$(printf "%s " "${PROMPT_ARGS[@]}" | sed 's/ $//')"
  ollama run "$MODEL_NAME" "$PROMPT"
else
  echo "No prompt provided. Starting interactive session with '$MODEL_NAME' (Ctrl+C to exit)."
  ollama run "$MODEL_NAME"
fi
