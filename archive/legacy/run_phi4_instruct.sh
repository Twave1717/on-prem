#!/usr/bin/env bash
# Backward-compatible wrapper that defaults to phi4-instruct.
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
exec "$SCRIPT_DIR/run_ollama_model.sh" --model phi4-instruct "$@"
