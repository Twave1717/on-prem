#!/usr/bin/env python3
"""
Multi-model sanity check for Ollama deployments with chat/structured styles
and direct/reasoning modes.

Usage examples:
  python scripts/test_ollama_modes.py --model phi4-instruct --style structured --thinking direct
  python scripts/test_ollama_modes.py --model gpt-oss:20b --style structured --thinking reason --prompt "Summarize the Harmony spec."
  python scripts/test_ollama_modes.py --model gpt-oss:20b --style chat --thinking reason
"""

import argparse
import json
import pathlib
import sys
from typing import Any, Dict

import requests


REPO_ROOT = pathlib.Path(__file__).resolve().parents[2]
DEFAULT_MODEL = "phi4-instruct"
DEFAULT_HOST = "http://localhost:11434"


MODEL_BASE_PROMPTS = {
    "phi4-instruct": {
        "chat": REPO_ROOT / "prompts" / "system_chat.txt",
        "structured": REPO_ROOT / "prompts" / "system_structured.txt",
    },
    "gpt-oss:20b": {
        # GPT-OSS models follow the Harmony message format; the system prompts
        # below align with the public guidance at https://github.com/openai/harmony.
        "chat": REPO_ROOT / "prompts" / "gpt_oss_system_chat.txt",
        "structured": REPO_ROOT / "prompts" / "gpt_oss_system_structured.txt",
    },
    "gpt-oss-20b": {  # compatibility alias (some environments hyphenate the name)
        "chat": REPO_ROOT / "prompts" / "gpt_oss_system_chat.txt",
        "structured": REPO_ROOT / "prompts" / "gpt_oss_system_structured.txt",
    },
}


def resolve_base_prompt(model: str, style: str) -> pathlib.Path:
    config = MODEL_BASE_PROMPTS.get(model)
    if config is None:
        # Fall back to generic prompts.
        return REPO_ROOT / "prompts" / ("system_structured.txt" if style == "structured" else "system_chat.txt")
    return config.get(style) or (REPO_ROOT / "prompts" / "system_chat.txt")


def load_text(path: pathlib.Path) -> str:
    try:
        return path.read_text(encoding="utf-8").strip()
    except FileNotFoundError:
        sys.exit(f"Missing file: {path}")


def load_json(path: pathlib.Path) -> Dict[str, Any]:
    try:
        return json.loads(path.read_text(encoding="utf-8"))
    except FileNotFoundError:
        sys.exit(f"Missing schema: {path}")
    except json.JSONDecodeError as exc:
        sys.exit(f"Invalid JSON in {path}: {exc}")


def build_system_prompt(model: str, style: str, thinking: str) -> str:
    prompts_dir = REPO_ROOT / "prompts"
    base_prompt_path = resolve_base_prompt(model, style)
    base_prompt = load_text(base_prompt_path)

    additions = []
    if thinking == "direct":
        additions.append(load_text(prompts_dir / "system_direct.txt"))
    elif thinking == "reason":
        reason_text = load_text(prompts_dir / "thinking_reason.txt")
        if style == "structured":
            reason_text += (
                "\nDespite exposing your reasoning, the final output must remain valid JSON "
                "that matches the provided schema with no extra fields."
            )
        additions.append(reason_text)

    return "\n\n".join([base_prompt, *additions]) if additions else base_prompt


def run_chat(
    prompt: str,
    model: str,
    style: str,
    thinking: str,
    host: str,
) -> Dict[str, Any]:
    system_prompt = build_system_prompt(model, style, thinking)

    payload: Dict[str, Any] = {
        "model": model,
        "stream": False,
        "messages": [
            {"role": "system", "content": system_prompt},
            {"role": "user", "content": prompt},
        ],
        "options": {"temperature": 0.2, "top_p": 0.9},
    }

    if style == "structured":
        schema_path = REPO_ROOT / "schemas" / "qa_response.json"
        payload["format"] = load_json(schema_path)

    response = requests.post(
        f"{host}/api/chat",
        json=payload,
        timeout=90,
    )
    response.raise_for_status()
    return response.json()


def main() -> None:
    parser = argparse.ArgumentParser(
        description=(
            "Quick Ollama sanity check across chat/structured styles and direct/reasoning modes. "
            "Defaults to phi4-instruct but can target gpt-oss:20b (Harmony) or other models."
        )
    )
    parser.add_argument(
        "--prompt",
        default="독도의 기후와 관광 정보를 요약해줘.",
        help="User prompt to send.",
    )
    parser.add_argument(
        "--style",
        choices=("structured", "chat"),
        default="structured",
        help="Response style: structured (JSON schema) or chat (plain text).",
    )
    parser.add_argument(
        "--thinking",
        choices=("direct", "reason"),
        default="direct",
        help="Direct answers (hide CoT) or reasoning answers (expose CoT).",
    )
    parser.add_argument(
        "--model",
        default=DEFAULT_MODEL,
        help="Ollama model name to query.",
    )
    parser.add_argument(
        "--host",
        default=DEFAULT_HOST,
        help="Ollama server base URL.",
    )

    args = parser.parse_args()

    try:
        result = run_chat(
            args.prompt,
            args.model,
            args.style,
            args.thinking,
            args.host.rstrip("/"),
        )
    except requests.HTTPError as exc:
        sys.exit(f"Ollama error ({exc.response.status_code}): {exc.response.text}")
    except requests.RequestException as exc:
        sys.exit(f"Request failed: {exc}")

    message = result.get("message", {})
    content = message.get("content")
    if content is None:
        print(json.dumps(result, ensure_ascii=False, indent=2))
        return

    if args.style == "structured":
        try:
            parsed = json.loads(content)
        except json.JSONDecodeError:
            print("Received non-JSON content:")
            print(content)
        else:
            print(json.dumps(parsed, ensure_ascii=False, indent=2))
    else:
        print(content)


if __name__ == "__main__":
    main()
