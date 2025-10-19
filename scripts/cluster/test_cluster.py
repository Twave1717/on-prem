#!/usr/bin/env python3
"""
LiteLLM 프록시를 통해 Ollama 클러스터를 연동한 뒤,
단일 요청 및 동시 다중 요청을 검증하는 스모크 테스트 스크립트.
"""

import argparse
import json
import sys
import time
from concurrent.futures import ThreadPoolExecutor, as_completed
from datetime import datetime, timezone
from pathlib import Path
from typing import Dict, Tuple, Any

import requests


def load_text(path: Path) -> str:
    try:
        return path.read_text(encoding="utf-8").strip()
    except FileNotFoundError:
        sys.exit(f"파일을 찾을 수 없습니다: {path}")


def load_schema(path: Path) -> Dict:
    try:
        return json.loads(path.read_text(encoding="utf-8"))
    except FileNotFoundError:
        sys.exit(f"스키마 파일을 찾을 수 없습니다: {path}")
    except json.JSONDecodeError as exc:
        sys.exit(f"스키마 JSON 파싱 실패: {path} ({exc})")


def build_payload(model: str, prompt: str, system_prompt: str, schema: Dict, keep_alive: Any, temperature: float) -> Dict[str, Any]:
    return {
        "model": model,
        "messages": [
            {"role": "system", "content": system_prompt},
            {"role": "user", "content": prompt},
        ],
        "temperature": temperature,
        "response_format": {
            "type": "json_schema",
            "json_schema": {
                "name": schema.get("title", "StructuredResponse"),
                "schema": schema,
            },
        },
        "extra_body": {
            "keep_alive": keep_alive,
        },
    }


def invoke(endpoint: str, payload: Dict[str, Any], timeout: int) -> Tuple[int, Dict[str, Any]]:
    url = f"{endpoint.rstrip('/')}/v1/chat/completions"
    response = requests.post(url, json=payload, timeout=timeout)
    data: Dict[str, Any] = {}
    try:
        data = response.json()
    except json.JSONDecodeError:
        pass
    return response.status_code, data


def extract_content(data: Dict[str, Any]) -> Any:
    choice = data.get("choices", [{}])[0]
    return choice.get("message", {}).get("content")


def record_request(
    index: int,
    endpoint: str,
    payload: Dict[str, Any],
    timeout: int,
) -> Dict[str, Any]:
    start_time = time.perf_counter()
    start_iso = datetime.now(timezone.utc).isoformat()
    status, data = invoke(endpoint, payload, timeout)
    latency = time.perf_counter() - start_time

    result: Dict[str, Any] = {
        "request_index": index,
        "start_time": start_iso,
        "status": status,
        "latency_seconds": latency,
        "response": data,
    }
    if status == 200:
        result["response_content"] = extract_content(data)
    return result


def main() -> None:
    parser = argparse.ArgumentParser(description="LiteLLM 프록시 스모크 테스트")
    parser.add_argument("--endpoint", default="http://localhost:4000", help="LiteLLM 엔드포인트 기본 URL")
    parser.add_argument("--model", default="phi4-instruct-structured", help="요청에 사용할 모델 이름(프록시 alias)")
    parser.add_argument("--prompt", default="독도의 기후와 추천 관광코스를 JSON으로 요약해줘.", help="유저 프롬프트")
    parser.add_argument("--system-prompt", default="prompts/system_structured.txt", help="시스템 프롬프트 파일 경로")
    parser.add_argument("--schema", default="schemas/trip_plan.schema.json", help="JSON 스키마 경로")
    parser.add_argument("--keep-alive", default="infinite", help="keep_alive 값")
    parser.add_argument("--temperature", type=float, default=0.0, help="샘플링 온도")
    parser.add_argument("--timeout", type=int, default=120, help="요청 타임아웃(초)")
    parser.add_argument("--clients", type=int, default=30, help="동시 요청 개수")
    args = parser.parse_args()

    system_prompt = load_text(Path(args.system_prompt))
    schema = load_schema(Path(args.schema))
    keep_alive_value = args.keep_alive
    if isinstance(keep_alive_value, str) and keep_alive_value.lower() in {"infinite", "inf", "-1"}:
        serialized_keep_alive: Any = -1
    else:
        serialized_keep_alive = keep_alive_value

    payload = build_payload(
        model=args.model,
        prompt=args.prompt,
        system_prompt=system_prompt,
        schema=schema,
        keep_alive=serialized_keep_alive,
        temperature=args.temperature,
    )

    logs_dir = Path("test_log")
    logs_dir.mkdir(parents=True, exist_ok=True)
    log_entries = {
        "created_at": datetime.now(timezone.utc).isoformat(),
        "endpoint": args.endpoint,
        "model": args.model,
        "prompt": args.prompt,
        "system_prompt_path": str(Path(args.system_prompt)),
        "schema_path": str(Path(args.schema)),
        "keep_alive": keep_alive_value,
        "temperature": args.temperature,
        "timeout": args.timeout,
        "clients": args.clients,
        "requests": [],
        "summary": {},
    }

    # Single request
    single_result = record_request(0, args.endpoint, payload, args.timeout)
    log_entries["requests"].append({**single_result, "phase": "single", "completion_order": 1})
    if single_result["status"] != 200:
        print(f"[FAIL] 단일 요청 실패 (status={single_result['status']})")
        print(json.dumps(single_result["response"], ensure_ascii=False, indent=2))
        log_path = logs_dir / f"test_{datetime.now().strftime('%Y%m%d_%H%M%S')}.json"
        log_path.write_text(json.dumps(log_entries, ensure_ascii=False, indent=2), encoding="utf-8")
        sys.exit(1)

    print("[OK] 단일 요청 응답:")
    print(single_result.get("response_content"))

    # Concurrent requests
    print(f"[INFO] 동시 요청 {args.clients}개 실행 중...")
    latencies = [single_result["latency_seconds"]] if single_result["status"] == 200 else []
    failures = 0
    start_total = time.perf_counter()
    completion_counter = 1  # already used for single

    with ThreadPoolExecutor(max_workers=args.clients) as pool:
        futures = [
            pool.submit(record_request, idx + 1, args.endpoint, payload, args.timeout)
            for idx in range(args.clients)
        ]
        for future in as_completed(futures):
            completion_counter += 1
            result = future.result()
            result["phase"] = "concurrent"
            result["completion_order"] = completion_counter
            log_entries["requests"].append(result)
            if result["status"] != 200:
                failures += 1
                print(f"[WARN] 실패 status={result['status']}, data={result['response']}")
            else:
                latencies.append(result["latency_seconds"])
    duration = time.perf_counter() - start_total
    print(f"[INFO] 총 실행 시간: {duration:.2f}s, 실패 {failures}건")
    if latencies:
        avg_latency = sum(latencies) / len(latencies)
        print(f"[INFO] 평균 지연: {avg_latency:.2f}s (최대 {max(latencies):.2f}s)")
    else:
        avg_latency = None

    if failures > 0:
        log_entries["summary"]["status"] = "partial_failure"
    else:
        log_entries["summary"]["status"] = "success"

    log_entries["summary"].update(
        {
            "total_requests": len(log_entries["requests"]),
            "failures": failures,
            "average_latency_seconds": avg_latency,
            "max_latency_seconds": max(latencies) if latencies else None,
            "min_latency_seconds": min(latencies) if latencies else None,
        }
    )

    log_filename = f"test_{datetime.now().strftime('%Y%m%d_%H%M%S')}.json"
    log_path = logs_dir / log_filename
    log_path.write_text(json.dumps(log_entries, ensure_ascii=False, indent=2), encoding="utf-8")
    print(f"[INFO] 로그 저장: {log_path}")

    if failures > 0:
        sys.exit(1)

    print("[SUCCESS] 모든 테스트가 통과했습니다.")


if __name__ == "__main__":
    main()
