#!/usr/bin/env python3
"""Google AI Studio Gemini API hybrid adapter for Soma Meetings."""

import argparse
import getpass
import json
import os
from pathlib import Path
import sys
from urllib.error import HTTPError, URLError
from urllib.parse import quote
from urllib.request import Request, urlopen


ROOT = Path(__file__).resolve().parents[1]
APP_SUPPORT_KEY_PATH = Path.home() / "Library" / "Application Support" / "SomaMeetings" / "gemini-api-key"
REPO_KEY_PATH = ROOT / "private" / "gemini-api-key"
DEFAULT_LIVE_MODEL = "gemini-3.5-flash-lite"
DEFAULT_FINAL_MODEL = "gemini-3.8-flash"
FINAL_REASONS = {"final", "manual"}

SUMMARY_SCHEMA = {
    "type": "object",
    "additionalProperties": False,
    "required": ["currentIssue", "meetingSummary"],
    "properties": {
        "currentIssue": {
            "type": "object",
            "additionalProperties": False,
            "required": ["summary", "openQuestions"],
            "properties": {
                "summary": {"type": "string"},
                "openQuestions": {
                    "type": "array",
                    "items": {"type": "string"},
                },
            },
        },
        "meetingSummary": {
            "type": "object",
            "additionalProperties": False,
            "required": ["overview", "keyPoints", "openQuestions"],
            "properties": {
                "overview": {"type": "string"},
                "keyPoints": {
                    "type": "array",
                    "items": {
                        "type": "object",
                        "additionalProperties": False,
                        "required": ["id", "text", "evidence"],
                        "properties": {
                            "id": {"type": "string"},
                            "text": {"type": "string"},
                            "evidence": {
                                "type": "array",
                                "items": {
                                    "type": "object",
                                    "additionalProperties": False,
                                    "required": ["timestamp", "speaker", "excerpt"],
                                    "properties": {
                                        "timestamp": {"type": "string"},
                                        "speaker": {"type": ["string", "null"]},
                                        "excerpt": {"type": "string"},
                                    },
                                },
                            },
                        },
                    },
                },
                "openQuestions": {
                    "type": "array",
                    "items": {
                        "type": "object",
                        "additionalProperties": False,
                        "required": ["id", "text", "evidence"],
                        "properties": {
                            "id": {"type": "string"},
                            "text": {"type": "string"},
                            "evidence": {
                                "type": "array",
                                "items": {
                                    "type": "object",
                                    "additionalProperties": False,
                                    "required": ["timestamp", "speaker", "excerpt"],
                                    "properties": {
                                        "timestamp": {"type": "string"},
                                        "speaker": {"type": ["string", "null"]},
                                        "excerpt": {"type": "string"},
                                    },
                                },
                            },
                        },
                    },
                },
            },
        },
    },
}


# final/manual 전용 — hipocampus meeting-digest 렌더에 쓴다. live 증분 schema 는 건드리지 않는다.
FINAL_SUMMARY_SCHEMA = {
    **SUMMARY_SCHEMA,
    "required": SUMMARY_SCHEMA["required"] + ["digest"],
    "properties": {
        **SUMMARY_SCHEMA["properties"],
        "digest": {
            "type": "object",
            "additionalProperties": False,
            "required": ["participants", "decisions", "actionItems", "keywords"],
            "properties": {
                "participants": {"type": "array", "items": {"type": "string"}},
                "decisions": {"type": "array", "items": {"type": "string"}},
                "actionItems": {
                    "type": "array",
                    "items": {
                        "type": "object",
                        "additionalProperties": False,
                        "required": ["owners", "task", "due"],
                        "properties": {
                            "owners": {"type": "array", "items": {"type": "string"}},
                            "task": {"type": "string"},
                            "due": {"type": ["string", "null"]},
                        },
                    },
                },
                "keywords": {"type": "array", "items": {"type": "string"}},
            },
        },
    },
}
FINAL_MAX_OUTPUT_TOKENS = 16000


def save_key(path, key, force=False):
    key = key.strip()
    if not key or any(c.isspace() for c in key):
        raise ValueError("API 키가 비어 있거나 공백이 포함되어 있습니다.")
    path.parent.mkdir(parents=True, exist_ok=True, mode=0o700)
    if force and path.exists():
        path.unlink()
    fd = os.open(path, os.O_WRONLY | os.O_CREAT | os.O_EXCL, 0o600)
    with os.fdopen(fd, "w", encoding="utf-8") as output:
        output.write(key + "\n")


def load_key(explicit_path):
    for env_name in ("GEMINI_API_KEY", "GOOGLE_API_KEY"):
        env_key = os.environ.get(env_name, "").strip()
        if env_key:
            if any(c.isspace() for c in env_key):
                raise ValueError(f"유효한 {env_name} 값을 설정하세요.")
            return env_key

    candidates = [explicit_path] if explicit_path is not None else [APP_SUPPORT_KEY_PATH, REPO_KEY_PATH]
    target = next((candidate for candidate in candidates if candidate.exists()), None)
    if target is None:
        raise ValueError(
            "Gemini API 키가 없습니다. 터미널에서 --save-key를 실행하거나 GEMINI_API_KEY를 설정하세요."
        )
    if target.stat().st_mode & 0o077:
        raise ValueError("키 파일 권한이 너무 넓습니다. chmod 600으로 변경하세요.")
    key = target.read_text(encoding="utf-8").strip()
    if not key or any(c.isspace() for c in key):
        raise ValueError("유효한 Gemini API 키를 저장하거나 GEMINI_API_KEY를 설정하세요.")
    return key


def resolve_reason():
    return os.environ.get("SOMA_MEETINGS_REASON", "").strip().lower()


def resolve_model(cli_model, live_model, final_model, reason):
    if cli_model and cli_model.strip():
        return cli_model.strip()
    for env_name in ("SOMA_MEETINGS_MODEL", "MEETING_RESCUE_LLM_MODEL"):
        env_model = os.environ.get(env_name, "").strip()
        if env_model:
            return env_model
    if reason in FINAL_REASONS:
        return final_model
    return live_model


def thinking_config_for(model):
    lowered = model.lower()
    if lowered.startswith("gemini-2.5"):
        return {"thinkingBudget": 0}
    if "flash-lite" in lowered:
        return {"thinkingLevel": "MINIMAL"}
    return {"thinkingLevel": "LOW"}


def build_request(prompt, model, smoke_test=False, final=False):
    if not prompt.strip():
        raise ValueError("분석할 prompt가 없습니다. 앱 Custom Command에서 실행하세요.")
    if smoke_test:
        schema = {
            "type": "object",
            "additionalProperties": False,
            "properties": {"ok": {"type": "boolean"}},
            "required": ["ok"],
        }
    else:
        schema = FINAL_SUMMARY_SCHEMA if final else SUMMARY_SCHEMA

    return {
        "contents": [{"parts": [{"text": prompt}]}],
        "generationConfig": {
            "responseMimeType": "application/json",
            "responseJsonSchema": schema,
            "maxOutputTokens": 128 if smoke_test else (FINAL_MAX_OUTPUT_TOKENS if final else 4000),
            "thinkingConfig": thinking_config_for(model),
        },
    }


def call_api(model, body, key):
    encoded_model = quote(model, safe="")
    url = f"https://generativelanguage.googleapis.com/v1beta/models/{encoded_model}:generateContent"
    request = Request(
        url,
        data=json.dumps(body, ensure_ascii=False).encode("utf-8"),
        headers={
            "x-goog-api-key": key,
            "Content-Type": "application/json",
        },
        method="POST",
    )
    try:
        with urlopen(request, timeout=75) as response:
            return json.load(response)
    except HTTPError as error:
        hints = {
            400: "모델명 또는 JSON schema 요청을 확인하세요.",
            401: "Gemini API 키를 확인하세요.",
            403: "API 키 권한 또는 GCP Billing(Paid Tier) 연결을 확인하세요.",
            404: f"모델 '{model}'을 찾을 수 없습니다.",
            429: "요청 한도(RPM/TPM) 또는 할당량을 초과했습니다.",
        }
        raise ValueError(
            "Gemini HTTP {}: {}".format(
                error.code, hints.get(error.code, "Google AI Studio API 상태를 확인하세요.")
            )
        ) from None
    except (URLError, TimeoutError):
        raise ValueError("Gemini API 연결 실패 또는 75초 초과. 네트워크를 확인하세요.") from None


def response_text(response):
    candidates = response.get("candidates") or []
    if not candidates:
        block_reason = (response.get("promptFeedback") or {}).get("blockReason")
        if block_reason:
            raise ValueError(f"Gemini 요청이 차단되었습니다 ({block_reason}).")
        raise ValueError("Gemini 응답에 candidate가 없습니다.")

    candidate = candidates[0]
    parts = (candidate.get("content") or {}).get("parts") or []
    text_chunks = [
        part["text"]
        for part in parts
        if isinstance(part, dict) and not part.get("thought") and isinstance(part.get("text"), str)
    ]
    text = "".join(text_chunks).strip()
    if not text:
        finish_reason = candidate.get("finishReason", "UNKNOWN")
        raise ValueError(f"Gemini 응답 텍스트가 비어 있습니다 ({finish_reason}).")

    try:
        parsed = json.loads(text)
    except (ValueError, TypeError):
        raise ValueError(
            "Gemini 응답에 유효한 JSON 객체가 없습니다 ({}).".format(candidate.get("finishReason", "UNKNOWN"))
        ) from None
    if not isinstance(parsed, dict):
        raise ValueError("Gemini 응답은 JSON 객체여야 합니다.")
    return json.dumps(parsed, ensure_ascii=False)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("mode", nargs="?", default="api", help="실행 모드 (호환용)")
    parser.add_argument("--save-key", action="store_true", help="API 키를 숨김 입력으로 로컬 저장")
    parser.add_argument("--force", action="store_true", help="--save-key 실행 시 기존 키 덮어쓰기")
    parser.add_argument("--key-file", type=Path, default=None)
    parser.add_argument("--model", default=None, help="전체 모드에 강제 적용할 단일 모델")
    parser.add_argument("--live-model", default=DEFAULT_LIVE_MODEL, help="라이브 증분 요약 모델")
    parser.add_argument("--final-model", default=DEFAULT_FINAL_MODEL, help="종료/수동 전체 요약 모델")
    parser.add_argument("--smoke-test", action="store_true", help="회의 데이터 없이 연결 테스트")
    parser.add_argument("--dry-run", action="store_true", help="네트워크·키 없이 요청 설정만 확인")
    args = parser.parse_args()

    try:
        if args.save_key:
            if not sys.stdin.isatty():
                raise ValueError("--save-key는 사용자 터미널에서 실행하세요.")
            target_path = args.key_file or APP_SUPPORT_KEY_PATH
            save_key(
                target_path,
                getpass.getpass("Google AI Studio Gemini API key (화면에 표시되지 않음): "),
                force=args.force,
            )
            print(f"저장 완료: {target_path} (권한 600)")
            return 0

        reason = resolve_reason()
        model = resolve_model(args.model, args.live_model, args.final_model, reason)
        prompt = "Return a JSON object with ok set to true." if args.smoke_test else sys.stdin.read()
        body = build_request(prompt, model, args.smoke_test, final=reason in FINAL_REASONS)

        if args.dry_run:
            print(
                json.dumps(
                    {
                        "model": model,
                        "reason": reason or "default",
                        "thinkingConfig": body["generationConfig"]["thinkingConfig"],
                        "prompt_characters": len(prompt),
                        "network_request": False,
                    },
                    ensure_ascii=False,
                )
            )
            return 0

        key = load_key(args.key_file)
        if args.smoke_test and not args.model:
            models_to_check = [args.live_model]
            if args.final_model != args.live_model:
                models_to_check.append(args.final_model)
            results = {}
            for check_model in models_to_check:
                check_body = build_request(prompt, check_model, smoke_test=True)
                response = call_api(check_model, check_body, key)
                output = response_text(response)
                if json.loads(output).get("ok") is not True:
                    raise ValueError(f"{check_model} 연결 테스트 응답의 ok가 true가 아닙니다.")
                results[check_model] = "ok"
            print(json.dumps({"ok": True, "models": results}, ensure_ascii=False))
            return 0

        response = call_api(model, body, key)
        output = response_text(response)
        if args.smoke_test and json.loads(output).get("ok") is not True:
            raise ValueError("연결 테스트 응답의 ok가 true가 아닙니다.")
        print(output)
        usage = response.get("usageMetadata") or {}
        print(
            "Gemini usage ({}): prompt={} output={} thoughts={}".format(
                model,
                usage.get("promptTokenCount", "?"),
                usage.get("candidatesTokenCount", "?"),
                usage.get("thoughtsTokenCount", 0),
            ),
            file=sys.stderr,
        )
        return 0
    except FileExistsError:
        print(
            "오류: 키 파일이 이미 있습니다. 덮어쓰려면 --save-key --force 를 사용하세요.",
            file=sys.stderr,
        )
    except (ValueError, OSError) as error:
        print(
            f"오류: {error}"
            if isinstance(error, ValueError)
            else "오류: 로컬 파일을 읽거나 저장하지 못했습니다.",
            file=sys.stderr,
        )
    return 1


if __name__ == "__main__":
    sys.exit(main())
