#!/usr/bin/env bash

# 공용 헬퍼 함수. 여러 스크립트에서 `source` 해서 사용한다.

if [[ -n "${OLLAMA_ENV_LIB_SOURCED:-}" ]]; then
  return 0
fi
export OLLAMA_ENV_LIB_SOURCED=1

die() {
  echo "[ERROR] $*" >&2
  exit 1
}

require_cmd() {
  local cmd="$1"
  command -v "$cmd" >/dev/null 2>&1 || die "'$cmd' 명령을 찾을 수 없습니다. 설치 후 다시 시도하세요."
}

iso_now() {
  date -u +"%Y-%m-%dT%H:%M:%SZ"
}

slugify_model() {
  # 모델명에서 :, /, 공백 등을 제거하고 - 로 치환
  echo "$1" | tr '[:upper:]' '[:lower:]' | sed -e 's/[^a-z0-9]/-/g' -e 's/-\+/-/g' -e 's/^-//' -e 's/-$//'
}

ensure_directory() {
  local dir="$1"
  mkdir -p "$dir"
}

has_local_model() {
  local model="$1"
  local found=1
  while IFS= read -r line; do
    [[ -z "$line" ]] && continue
    local base="${line%%:*}"
    if [[ "$line" == "$model" || "$base" == "$model" ]]; then
      found=0
      break
    fi
  done < <(ollama list 2>/dev/null | awk 'NR>1 {print $1}')
  return $found
}

has_model_on_host() {
  local endpoint="$1"
  local model="$2"
  local found=1
  while IFS= read -r line; do
    [[ -z "$line" ]] && continue
    local base="${line%%:*}"
    if [[ "$line" == "$model" || "$base" == "$model" ]]; then
      found=0
      break
    fi
  done < <(OLLAMA_HOST="$endpoint" ollama list 2>/dev/null | awk 'NR>1 {print $1}')
  return $found
}

wait_for_port() {
  local host="$1"
  local port="$2"
  local timeout="${3:-30}"

  local start
  start=$(date +%s)

  while true; do
    if curl -fsS "http://${host}:${port}/api/tags" >/dev/null 2>&1; then
      return 0
    fi
    sleep 1
    local now
    now=$(date +%s)
    if (( now - start >= timeout )); then
      return 1
    fi
  done
}

port_has_ollama() {
  local host="$1"
  local port="$2"
  curl -fsS "http://${host}:${port}/api/version" >/dev/null 2>&1
}

kill_port_process() {
  local host="$1"
  local port="$2"
  local pids
  pids=$(ss -tlnp 2>/dev/null | awk -v h="${host}" -v p=":${port}" '$4 ~ h p {print $NF}' | sed -e 's/.*pid=\([0-9]\+\).*/\1/' | sort -u)
  if [[ -z "${pids}" ]]; then
    return 0
  fi
  local success=0
  for pid in ${pids}; do
    if kill "${pid}" >/dev/null 2>&1; then
      success=1
      sleep 1
      if kill -0 "${pid}" >/dev/null 2>&1; then
        kill -9 "${pid}" >/dev/null 2>&1 || true
      fi
    fi
  done
  ss -tlnp 2>/dev/null | awk -v h="${host}" -v p=":${port}" '$4 ~ h p {exit 1}'
  return $?
}
