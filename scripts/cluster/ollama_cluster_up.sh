#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_ROOT="$(cd "${SCRIPT_DIR}/../.." && pwd)"

source "${PROJECT_ROOT}/scripts/lib/ollama_env.sh"

MODELS_JSON='{"phi4-instruct":2}'
GPU_LIST="0"
BASE_PORT=18000
NUM_PARALLEL=1
MAX_QUEUE=128
KEEP_ALIVE="infinite"
STATE_FILE="${PROJECT_ROOT}/run/cluster_state.json"

usage() {
  cat <<'EOF'
사용법: ollama_cluster_up.sh [옵션]

옵션:
  --models JSON     예: '{"phi4":2,"gpt-oss:20b":1}' (기본값: {"phi4":1,"gpt-oss:20b":1})
  --gpus LIST       콤마 구분 GPU 목록. 예: "0,1" (기본값: 0)
  --base-port PORT  첫 Ollama 포트 (기본값: 18000)
  --num-parallel N  OLLAMA_NUM_PARALLEL 값 (기본값: 1)
  --max-queue N     OLLAMA_MAX_QUEUE 값 (기본값: 128)
  --keep-alive DUR  모델 유지 시간, 예: "10m" (기본값: infinite = 환경변수 미설정)
  --state FILE      상태 파일 경로 (기본값: run/cluster_state.json)
  -h, --help        도움말

예시:
  ./scripts/cluster/ollama_cluster_up.sh --models '{"phi4":2,"gpt-oss:20b":2}' --gpus "0,1"
EOF
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --models)
      MODELS_JSON="$2"; shift 2;;
    --gpus)
      GPU_LIST="$2"; shift 2;;
    --base-port)
      BASE_PORT="$2"; shift 2;;
    --num-parallel)
      NUM_PARALLEL="$2"; shift 2;;
    --max-queue)
      MAX_QUEUE="$2"; shift 2;;
    --keep-alive)
      KEEP_ALIVE="$2"; shift 2;;
    --state)
      STATE_FILE="$2"; shift 2;;
    -h|--help)
      usage; exit 0;;
    *)
      die "알 수 없는 옵션: $1"
  esac
done

require_cmd jq
require_cmd ollama
require_cmd curl

ensure_directory "${PROJECT_ROOT}/run"
ensure_directory "${PROJECT_ROOT}/configs/generated"

STARTED_PIDS=()
cleanup_on_error() {
  local status=$?
  if [[ $status -ne 0 ]]; then
    echo "[WARN] 오류가 발생하여 기동한 Ollama 프로세스를 정리합니다." >&2
    for pid in "${STARTED_PIDS[@]}"; do
      if kill -0 "$pid" >/dev/null 2>&1; then
        kill "$pid" || true
      fi
    done
  fi
  exit $status
}
trap cleanup_on_error EXIT

echo "${MODELS_JSON}" | jq '.' >/dev/null 2>&1 || die "--models 인자가 올바른 JSON 객체가 아닙니다."

GPU_JSON=$(printf '%s' "${GPU_LIST}" | jq -R 'split(",") | map(gsub(" "; ""))')
GPU_COUNT=$(printf '%s' "${GPU_JSON}" | jq 'length')
(( GPU_COUNT > 0 )) || die "GPU 목록이 비어 있습니다."

echo "[INFO] 모델 맵: ${MODELS_JSON}"
echo "[INFO] GPU 목록: ${GPU_LIST}"

# 사전 모델 풀
echo "${MODELS_JSON}" | jq -r 'keys[]' | while read -r MODEL; do
  if has_local_model "${MODEL}"; then
    echo "[INFO] 모델 '${MODEL}'이 이미 로컬에 존재하므로 pull을 건너뜁니다."
  else
    echo "[INFO] 모델 '${MODEL}'이 없어 pull 시도"
    if ! ollama pull "${MODEL}"; then
      echo "[WARN] '${MODEL}' pull 중 오류가 발생했습니다. (필요 시 수동으로 생성/다운로드하세요)"
    fi
  fi
done

INSTANCE_LIST='[]'
GLOBAL_INDEX=0
HOST_ADDR="127.0.0.1"

set +e
while read -r ENTRY; do
  MODEL_NAME=$(echo "${ENTRY}" | jq -r '.key')
  REPLICA_COUNT=$(echo "${ENTRY}" | jq -r '.value')
  if ! [[ "${REPLICA_COUNT}" =~ ^[0-9]+$ ]] || (( REPLICA_COUNT < 1 )); then
    die "모델 '${MODEL_NAME}'의 replica 수가 올바르지 않습니다."
  fi

  MODEL_SLUG=$(slugify_model "${MODEL_NAME}")
  for (( idx=1; idx<=REPLICA_COUNT; idx++ )); do
    PORT=$(( BASE_PORT + GLOBAL_INDEX ))
    GPU_INDEX=$(( GLOBAL_INDEX % GPU_COUNT ))
    GPU_ID=$(printf '%s' "${GPU_JSON}" | jq -r ".[$GPU_INDEX]")

    PID_FILE="${PROJECT_ROOT}/run/${MODEL_SLUG}_r${idx}.pid"
    LOG_FILE="${PROJECT_ROOT}/run/${MODEL_SLUG}_r${idx}.log"
    ENDPOINT="${HOST_ADDR}:${PORT}"
    MANAGED_INSTANCE="true"

    if port_has_ollama "${HOST_ADDR}" "${PORT}"; then
      echo "[WARN] 포트 ${PORT}에서 기존 Ollama 인스턴스를 감지했습니다. 새 인스턴스를 위해 종료합니다."
      if ! kill_port_process "${HOST_ADDR}" "${PORT}"; then
        echo "[ERROR] 포트 ${PORT}에 실행 중인 Ollama를 종료하지 못했습니다." >&2
        exit 1
      fi
      # 포트가 완전히 해제될 때까지 잠시 대기
      for _ in {1..10}; do
        if ! port_has_ollama "${HOST_ADDR}" "${PORT}"; then
          break
        fi
        sleep 1
      done
    fi

    if [[ -f "${PID_FILE}" ]]; then
      echo "[WARN] 기존 PID 파일(${PID_FILE})이 감지되어 삭제합니다."
      rm -f "${PID_FILE}"
    fi

    echo "[INFO] ${MODEL_NAME} replica ${idx}/${REPLICA_COUNT} → GPU ${GPU_ID}, PORT ${PORT}"

    if [[ "${KEEP_ALIVE}" == "infinite" ]]; then
      env \
        CUDA_VISIBLE_DEVICES="${GPU_ID}" \
        OLLAMA_HOST="${ENDPOINT}" \
        OLLAMA_NUM_PARALLEL="${NUM_PARALLEL}" \
        OLLAMA_MAX_LOADED_MODELS=1 \
        OLLAMA_MAX_QUEUE="${MAX_QUEUE}" \
        nohup ollama serve > "${LOG_FILE}" 2>&1 &
    else
      env \
        CUDA_VISIBLE_DEVICES="${GPU_ID}" \
        OLLAMA_HOST="${ENDPOINT}" \
        OLLAMA_NUM_PARALLEL="${NUM_PARALLEL}" \
        OLLAMA_MAX_LOADED_MODELS=1 \
        OLLAMA_MAX_QUEUE="${MAX_QUEUE}" \
        OLLAMA_KEEP_ALIVE="${KEEP_ALIVE}" \
        nohup ollama serve > "${LOG_FILE}" 2>&1 &
    fi

    PID=$!
    echo "${PID}" > "${PID_FILE}"
    STARTED_PIDS+=("${PID}")

    if ! wait_for_port "${HOST_ADDR}" "${PORT}" 45; then
      echo "[ERROR] 포트 ${PORT}에서 Ollama가 기동하지 않았습니다. 로그: ${LOG_FILE}" >&2
      exit 1
    fi

    if has_model_on_host "${ENDPOINT}" "${MODEL_NAME}"; then
      echo "[INFO] ${MODEL_NAME} replica ${idx}/${REPLICA_COUNT} → 모델이 이미 존재합니다."
    else
      echo "[INFO] ${MODEL_NAME} replica ${idx}/${REPLICA_COUNT} → 모델 다운로드/검증 중 (최초 실행 시 수 분 소요될 수 있습니다)"
      if ! OLLAMA_HOST="${ENDPOINT}" ollama pull "${MODEL_NAME}"; then
        SAFE_MODEL_FILE="${PROJECT_ROOT}/models/${MODEL_NAME}.Modelfile"
        if [[ -f "${SAFE_MODEL_FILE}" ]]; then
          echo "[INFO] Modelfile(${SAFE_MODEL_FILE})을 이용해 '${MODEL_NAME}'을 생성합니다."
          if ! OLLAMA_HOST="${ENDPOINT}" ollama create "${MODEL_NAME}" -f "${SAFE_MODEL_FILE}"; then
            echo "[WARN] '${MODEL_NAME}' Modelfile 생성에 실패했습니다. 수동으로 확인하세요."
          fi
        elif has_local_model "${MODEL_NAME}"; then
          echo "[INFO] '${MODEL_NAME}'이 이미 로컬 저장소에 존재하므로 pull 실패를 무시합니다."
        else
          echo "[WARN] 모델 '${MODEL_NAME}' 다운로드 중 오류가 발생했습니다. 해당 인스턴스는 모델을 수동으로 로드해야 합니다."
        fi
      fi
    fi

    MANAGED_JSON=$([[ "${MANAGED_INSTANCE}" == "true" ]] && echo true || echo false)
    PID_VALUE="${PID_FILE:-}"
    LOG_VALUE="${LOG_FILE:-}"
    if [[ "${MANAGED_INSTANCE}" == "false" ]]; then
      PID_VALUE=""
      LOG_VALUE=""
    fi

    INSTANCE_LIST=$(printf '%s' "${INSTANCE_LIST}" | jq \
      --arg model "${MODEL_NAME}" \
      --arg slug "${MODEL_SLUG}" \
      --argjson replica "${idx}" \
      --argjson port "${PORT}" \
      --arg gpu "${GPU_ID}" \
      --arg host "${HOST_ADDR}" \
      --arg pid_file "${PID_VALUE}" \
      --arg log_file "${LOG_VALUE}" \
      --argjson managed "${MANAGED_JSON}" \
      '. + [{
        model:$model,
        slug:$slug,
        replica:$replica,
        port:$port,
        host:$host,
        gpu:$gpu,
        managed:$managed,
        pid_file: (if $pid_file == "" then null else $pid_file end),
        log_file: (if $log_file == "" then null else $log_file end)
      }]'
    )
    (( GLOBAL_INDEX++ ))
  done
done < <(echo "${MODELS_JSON}" | jq -c 'to_entries[]')
LOOP_STATUS=$?
set -e
if (( LOOP_STATUS != 0 && LOOP_STATUS != 1 )); then
  die "모델 인스턴스 생성 중 오류가 발생했습니다."
fi

STATE_JSON=$(jq -n \
  --arg created "$(iso_now)" \
  --argjson model_map "${MODELS_JSON}" \
  --argjson instances "${INSTANCE_LIST}" \
  --argjson base_port "${BASE_PORT}" \
  --argjson num_parallel "${NUM_PARALLEL}" \
  --argjson max_queue "${MAX_QUEUE}" \
  --arg keep_alive "${KEEP_ALIVE}" \
  --argjson gpus "${GPU_JSON}" \
  '{
    created_at: $created,
    models: $model_map,
    gpus: $gpus,
    settings: {
      base_port: $base_port,
      num_parallel: $num_parallel,
      max_queue: $max_queue,
      keep_alive: $keep_alive
    },
    instances: $instances
  }'
)

printf '%s\n' "${STATE_JSON}" > "${STATE_FILE}"

trap - EXIT

echo "[SUCCESS] Ollama 클러스터가 기동되었습니다. 상태 파일: ${STATE_FILE}"

STATE_JSON=$(jq -n \
  --arg created "$(iso_now)" \
  --argjson model_map "${MODELS_JSON}" \
  --argjson instances "${INSTANCE_LIST}" \
  --argjson base_port "${BASE_PORT}" \
  --argjson num_parallel "${NUM_PARALLEL}" \
  --argjson max_queue "${MAX_QUEUE}" \
  --arg keep_alive "${KEEP_ALIVE}" \
  --argjson gpus "${GPU_JSON}" \
  '{
    created_at: $created,
    models: $model_map,
    gpus: $gpus,
    settings: {
      base_port: $base_port,
      num_parallel: $num_parallel,
      max_queue: $max_queue,
      keep_alive: $keep_alive
    },
    instances: $instances
  }'
)

printf '%s\n' "${STATE_JSON}" > "${STATE_FILE}"

trap - EXIT

echo "[SUCCESS] Ollama 클러스터가 기동되었습니다. 상태 파일: ${STATE_FILE}"
