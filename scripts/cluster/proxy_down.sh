#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_ROOT="$(cd "${SCRIPT_DIR}/../.." && pwd)"

source "${PROJECT_ROOT}/scripts/lib/ollama_env.sh"

MODE="auto"  # auto | docker | native
CONTAINER_NAME="litellm-proxy"
CID_FILE="${PROJECT_ROOT}/run/litellm_proxy.cid"
PID_FILE="${PROJECT_ROOT}/run/litellm_proxy.pid"

usage() {
  cat <<'EOF'
사용법: proxy_down.sh [옵션]
  --mode MODE        auto | docker | native (기본: auto)
  --container NAME   docker 컨테이너 이름 (기본: litellm-proxy)
  -h, --help         도움말
EOF
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --mode) MODE="$2"; shift 2;;
    --container) CONTAINER_NAME="$2"; shift 2;;
    -h|--help) usage; exit 0;;
    *) die "알 수 없는 옵션: $1"
  esac
done

shopt -s nocasematch

if [[ "${MODE}" == "auto" || "${MODE}" == "docker" ]]; then
  if [[ -f "${CID_FILE}" || "${MODE}" == "docker" ]]; then
    require_cmd docker
    if docker ps -a --format '{{.Names}}' | grep -qx "${CONTAINER_NAME}"; then
      echo "[INFO] docker 컨테이너 종료: ${CONTAINER_NAME}"
      docker rm -f "${CONTAINER_NAME}" >/dev/null 2>&1 || true
    fi
    rm -f "${CID_FILE}"
    if [[ -f "${PID_FILE}" ]]; then
      PID=$(cat "${PID_FILE}")
      if [[ -n "${PID}" ]]; then
        kill "${PID}" >/dev/null 2>&1 || true
      fi
      rm -f "${PID_FILE}"
    fi
    echo "[SUCCESS] Docker 기반 LiteLLM 프록시를 종료했습니다."
    exit 0
  fi
fi

if [[ "${MODE}" == "auto" || "${MODE}" == "native" ]]; then
  if [[ -f "${PID_FILE}" ]]; then
    PID=$(cat "${PID_FILE}")
    if [[ -n "${PID}" ]]; then
      echo "[INFO] native 프록시 종료 (PID=${PID})"
      kill "${PID}" >/dev/null 2>&1 || true
      sleep 1
      if kill -0 "${PID}" >/dev/null 2>&1; then
        kill -9 "${PID}" >/dev/null 2>&1 || true
      fi
    fi
    rm -f "${PID_FILE}"
    echo "[SUCCESS] Native LiteLLM 프록시를 종료했습니다."
    exit 0
  fi
fi

die "종료할 LiteLLM 프록시가 감지되지 않았습니다."
