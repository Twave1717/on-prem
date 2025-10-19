#!/usr/bin/env python3
"""
cluster_state.json을 기반으로 LiteLLM 설정 파일을 생성한다.
"""

import argparse
import json
import sys
from pathlib import Path
from typing import Dict, List


def slugify(name: str) -> str:
    slug = name.lower()
    for ch in [":", "/", " ", "."]:
        slug = slug.replace(ch, "-")
    while "--" in slug:
        slug = slug.replace("--", "-")
    return slug.strip("-")


def build_config(state: Dict, *, timeout: int) -> str:
    instances = state.get("instances", [])
    model_map: Dict[str, List[Dict]] = {}
    for inst in instances:
        model = inst["model"]
        model_map.setdefault(model, []).append(inst)

    lines: List[str] = []
    lines.append("# 자동 생성 파일 - scripts/cluster/render_litellm_config.py")
    lines.append("model_list:")

    for model_name, deployments in model_map.items():
        slug = slugify(model_name)
        alias = f"{slug}-structured"
        primary_base = f"http://{deployments[0]['host']}:{deployments[0]['port']}"

        lines.append(f"  - model_name: {alias}")
        lines.append("    litellm_params:")
        lines.append(f"      model: ollama/{model_name}")
        lines.append(f"      api_base: {primary_base}")
        lines.append(f"      timeout: {timeout}")
        lines.append("    routing:")
        lines.append("      strategies:")
        lines.append("        - name: simple-shuffle")
        lines.append("      deployments:")
        for dep in deployments:
            api_base = f"http://{dep['host']}:{dep['port']}"
            lines.append("        - model: ollama/{model}".replace("{model}", model_name))
            lines.append(f"          api_base: {api_base}")

    lines.append("")
    lines.append("router_settings:")
    lines.append(f"  timeout: {timeout}")
    lines.append("  retry_policy:")
    lines.append("    max_retries: 2")
    lines.append("    backoff: exponential")
    lines.append("  cooldown_time: 5")
    return "\n".join(lines)


def main() -> None:
    parser = argparse.ArgumentParser(description="Generate LiteLLM config from cluster_state.json")
    parser.add_argument("--state", required=True, help="cluster_state.json 경로")
    parser.add_argument("--output", required=True, help="생성할 YAML 경로")
    parser.add_argument("--timeout", type=int, default=120, help="요청 타임아웃(초)")
    args = parser.parse_args()

    state_path = Path(args.state)
    if not state_path.exists():
        sys.exit(f"state 파일을 찾을 수 없습니다: {state_path}")

    state = json.loads(state_path.read_text(encoding="utf-8"))
    yaml_content = build_config(state, timeout=args.timeout)

    output_path = Path(args.output)
    output_path.parent.mkdir(parents=True, exist_ok=True)
    output_path.write_text(yaml_content, encoding="utf-8")
    print(f"[INFO] LiteLLM 설정 생성 완료: {output_path}")


if __name__ == "__main__":
    main()
