#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_ROOT="$(cd "${SCRIPT_DIR}/../.." && pwd)"

source "${PROJECT_ROOT}/scripts/lib/ollama_env.sh"

STATE_FILE="${PROJECT_ROOT}/run/cluster_state.json"
CONFIG_FILE="${PROJECT_ROOT}/configs/generated/litellm.cluster.yaml"
TIMEOUT_SEC=120
PORT=4000
MODE="native"
DOCKER_IMAGE="ghcr.io/berriai/litellm:main"
CONTAINER_NAME="litellm-proxy"
LOG_FILE="${PROJECT_ROOT}/run/litellm_proxy.log"
CID_FILE="${PROJECT_ROOT}/run/litellm_proxy.cid"
PID_FILE="${PROJECT_ROOT}/run/litellm_proxy.pid"

usage() {
  cat <<'EOF'
사용법: proxy_up.sh [옵션]
  --state PATH        cluster_state.json 경로 (기본: run/cluster_state.json)
  --config PATH       생성할 LiteLLM YAML 경로 (기본: configs/generated/litellm.cluster.yaml)
  --timeout SEC       요청 타임아웃 (기본: 120)
  --port PORT         프록시 포트 (기본: 4000)
  --mode MODE         docker | native (기본: native)
  --image IMAGE       docker 모드일 때 사용할 이미지 (기본: ghcr.io/berriai/litellm:main)
  --container NAME    docker 컨테이너 이름 (기본: litellm-proxy)
  -h, --help          도움말
EOF
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --state) STATE_FILE="$2"; shift 2;;
    --config) CONFIG_FILE="$2"; shift 2;;
    --timeout) TIMEOUT_SEC="$2"; shift 2;;
    --port) PORT="$2"; shift 2;;
    --mode) MODE="$2"; shift 2;;
    --image) DOCKER_IMAGE="$2"; shift 2;;
    --container) CONTAINER_NAME="$2"; shift 2;;
    -h|--help) usage; exit 0;;
    *) die "알 수 없는 옵션: $1"
  esac
done

[[ -f "${STATE_FILE}" ]] || die "상태 파일을 찾을 수 없습니다: ${STATE_FILE}"

require_cmd python3

python3 "${SCRIPT_DIR}/render_litellm_config.py" \
  --state "${STATE_FILE}" \
  --output "${CONFIG_FILE}" \
  --timeout "${TIMEOUT_SEC}"

ensure_directory "${PROJECT_ROOT}/run"

if [[ "${MODE}" == "docker" ]]; then
  require_cmd docker

  if docker ps -a --format '{{.Names}}' | grep -qx "${CONTAINER_NAME}"; then
    echo "[WARN] 기존 컨테이너 ${CONTAINER_NAME} 발견. 제거합니다."
    docker rm -f "${CONTAINER_NAME}" >/dev/null 2>&1 || true
  fi

  docker run -d \
    --name "${CONTAINER_NAME}" \
    --network host \
    -v "${CONFIG_FILE}:/app/config.yaml:ro" \
    -v "${CONFIG_FILE}:/root/.litellm/config.yaml:ro" \
    "${DOCKER_IMAGE}" \
    litellm --config /app/config.yaml --port "${PORT}" \
    >/dev/null

  docker logs -f "${CONTAINER_NAME}" > "${LOG_FILE}" 2>&1 &
  echo $! > "${PID_FILE}"
  docker inspect --format '{{.Id}}' "${CONTAINER_NAME}" > "${CID_FILE}"

  echo "[SUCCESS] LiteLLM 프록시(docker)가 포트 ${PORT}에서 실행 중입니다."
else
  require_cmd litellm

  if [[ -f "${PID_FILE}" ]]; then
    die "이미 실행 중인 프록시 PID 파일이 있습니다: ${PID_FILE}"
  fi

  nohup litellm --config "${CONFIG_FILE}" --port "${PORT}" > "${LOG_FILE}" 2>&1 &
  echo $! > "${PID_FILE}"
  echo "[SUCCESS] LiteLLM 프록시(native)가 포트 ${PORT}에서 실행 중입니다."
fi
