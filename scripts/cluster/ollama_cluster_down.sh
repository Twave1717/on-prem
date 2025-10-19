#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_ROOT="$(cd "${SCRIPT_DIR}/../.." && pwd)"

source "${PROJECT_ROOT}/scripts/lib/ollama_env.sh"

STATE_FILE="${PROJECT_ROOT}/run/cluster_state.json"

usage() {
  cat <<'EOF'
사용법: ollama_cluster_down.sh [--state 파일경로]
EOF
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --state)
      STATE_FILE="$2"; shift 2;;
    -h|--help)
      usage; exit 0;;
    *)
      die "알 수 없는 옵션: $1"
  esac
done

if [[ ! -f "${STATE_FILE}" ]]; then
  die "상태 파일을 찾을 수 없습니다: ${STATE_FILE}"
fi

require_cmd jq

echo "[INFO] 상태 파일: ${STATE_FILE}"

while read -r INSTANCE; do
  MODEL=$(echo "${INSTANCE}" | jq -r '.model')
  PORT=$(echo "${INSTANCE}" | jq -r '.port')
  MANAGED=$(echo "${INSTANCE}" | jq -r '.managed // true')
  PID_FILE=$(echo "${INSTANCE}" | jq -r '.pid_file // empty')
  LOG_FILE=$(echo "${INSTANCE}" | jq -r '.log_file // empty')

  if [[ "${MANAGED}" != "true" ]]; then
    echo "[INFO] 외부 관리 인스턴스 감지 (모델=${MODEL}, 포트=${PORT}). 종료는 건너뜁니다."
    continue
  fi

  if [[ -f "${PID_FILE}" ]]; then
    PID=$(cat "${PID_FILE}")
    if [[ -n "${PID}" ]] && kill -0 "${PID}" >/dev/null 2>&1; then
      echo "[INFO] 종료 중: 모델=${MODEL}, 포트=${PORT}, PID=${PID}"
      kill "${PID}" || true
      sleep 1
      if kill -0 "${PID}" >/dev/null 2>&1; then
        echo "[WARN] 프로세스가 즉시 종료되지 않아 SIGKILL 전송" >&2
        kill -9 "${PID}" || true
      fi
    else
      echo "[WARN] PID 파일은 있으나 프로세스가 없습니다: ${PID_FILE}"
    fi
    rm -f "${PID_FILE}"
  else
    echo "[WARN] PID 파일이 없습니다: ${PID_FILE}"
  fi

  if [[ -f "${LOG_FILE}" ]]; then
    echo "[INFO] 로그 파일 위치: ${LOG_FILE}"
  fi
done < <(jq -c '.instances[]' "${STATE_FILE}")

rm -f "${STATE_FILE}"

echo "[SUCCESS] Ollama 클러스터를 종료했습니다."
