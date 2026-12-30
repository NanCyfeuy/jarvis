import asyncio
import json
import math
import random
from dataclasses import dataclass, field
from typing import Any

import httpx

from app.schemas.llm_config import LLMFailureReason
from app.services.llm_config import ResolvedLLMConfig

_RETRYABLE_HTTP_STATUSES: frozenset[int] = frozenset({429, 503, 529})
_MAX_RETRY_AFTER_SECONDS: float = 10.0

# OpenAI accepts tools for these models on chat completions only without reasoning.
_OPENAI_TOOLS_WITHOUT_REASONING: tuple[str, ...] = ("gpt-6-luna", "gpt-5.6-")


@dataclass
class LLMToolCall:
    id: str
    name: str
    arguments: dict[str, Any] = field(default_factory=dict)


@dataclass
class LLMUsage:
    model: str
    prompt_tokens: int = 0
    completion_tokens: int = 0


@dataclass
class LLMResponse:
    content: str
    tool_calls: list[LLMToolCall]
    usage: LLMUsage
    raw_turn: Any = None


class LLMError(Exception):
    def __init__(self, code: str, message: str, reason: LLMFailureReason = "other") -> None:
        super().__init__(message)
        self.code = code
        self.message = message
        self.reason: LLMFailureReason = reason


def _sanitize(text: str, secret: str) -> str:
    cleaned = text
    if secret and secret.strip():
        cleaned = cleaned.replace(secret.strip(), "[REDACTED]")
    if len(cleaned) > 300:
        cleaned = cleaned[:300] + "..."
    return cleaned


def _transport_error(exc: httpx.HTTPError, secret: str) -> LLMError:
    # Timeouts usually carry no text, so name the failure as well.
    detail = f"{type(exc).__name__}: {exc}" if str(exc) else type(exc).__name__
    reason: LLMFailureReason = "other"
    if isinstance(exc, httpx.ReadTimeout):
        reason = "busy"
    elif isinstance(exc, (httpx.NetworkError, httpx.TimeoutException, httpx.ProxyError)):
        reason = "network"
    return LLMError("LLM_PROVIDER_ERROR", _sanitize(detail, secret), reason)


def _failure_reason(status: int, body: str) -> LLMFailureReason:
    text = body.lower()
    # Gemini answers 400 for a wrong key.
    if status == 401 or any(
        part in text for part in ("api_key_invalid", "api key not valid", "api key expired")
    ):
        return "key"
    # Anthropic answers 400 at a spend limit.
    if status in (402, 429) or "credit balance" in text or "usage limits" in text:
        return "quota"
    if status == 403:
        return "refused"
    if status == 404:
        return "model"
    if status == 408 or status >= 500:
        return "busy"
    return "other"


def _status_error(resp: httpx.Response, secret: str) -> LLMError:
    return LLMError(
        "LLM_PROVIDER_ERROR",
        f"HTTP {resp.status_code}: {_sanitize(resp.text, secret)}",
        _failure_reason(resp.status_code, resp.text),
    )


def _parse_retry_after(header_value: str | None) -> float | None:
    if not header_value:
        return None
    try:
        val = float(header_value.strip())
    except ValueError:
        return None
    if not math.isfinite(val) or val <= 0:
        return None
    return min(val, _MAX_RETRY_AFTER_SECONDS)


async def _post_with_retry(
    url: str,
    *,
    headers: dict[str, str],
    payload: dict[str, Any],
    timeout: float,
    api_key: str,
    max_retries: int = 2,
    base_delay: float = 1.0,
) -> httpx.Response:
    retries = max(0, max_retries)
    attempt = 0
    while True:
        async with httpx.AsyncClient(timeout=timeout) as client:
            try:
                resp = await client.post(url, headers=headers, json=payload)
            except httpx.HTTPError as exc:
                raise _transport_error(exc, api_key) from exc

        if resp.status_code in _RETRYABLE_HTTP_STATUSES and attempt < retries:
            retry_after = _parse_retry_after(resp.headers.get("Retry-After"))
            if retry_after is not None:
                delay = retry_after
            else:
                delay = min(
                    base_delay * (2**attempt) + random.uniform(0.0, 0.25),
                    _MAX_RETRY_AFTER_SECONDS,
                )
            await asyncio.sleep(delay)
            attempt += 1
            continue

        return resp


async def call_llm(
    config: ResolvedLLMConfig,
    messages: list[dict[str, Any]],
    *,
    tools: list[dict[str, Any]] | None = None,
    allow_tool_calls: bool = True,
    max_tokens: int = 8192,
    timeout: float = 120.0,
    max_retries: int = 2,
) -> LLMResponse:
    provider = config.provider.lower()

    if provider in ("openai", "openrouter", "ollama"):
        if config.base_url and config.base_url.strip():
            base_url = config.base_url.strip().rstrip("/")
            if provider == "ollama" and not base_url.endswith("/v1"):
                base_url = f"{base_url}/v1"
        else:
            if provider == "openai":
                base_url = "https://api.openai.com/v1"
            elif provider == "openrouter":
                base_url = "https://openrouter.ai/api/v1"
            else:
                base_url = "http://localhost:11434/v1"

        url = f"{base_url}/chat/completions"
        headers = {"Content-Type": "application/json"}
        if config.api_key and config.api_key.strip():
            headers["Authorization"] = f"Bearer {config.api_key.strip()}"

        openai_messages: list[dict[str, Any]] = []
        for m in messages:
            if m.get("role") == "assistant" and isinstance(m.get("raw_turn"), dict):
                openai_messages.append(m["raw_turn"])
                continue
            images = m.get("images")
            cleaned = {k: v for k, v in m.items() if k not in ("raw_turn", "images")}
            if m.get("role") == "user" and isinstance(images, list) and images:
                content_blocks: list[dict[str, Any]] = [
                    {"type": "text", "text": str(m.get("content", ""))}
                ]
                for img in images:
                    if isinstance(img, dict) and img.get("mime_type") and img.get("data_base64"):
                        content_blocks.append(
                            {
                                "type": "image_url",
                                "image_url": {
                                    "url": f"data:{img['mime_type']};base64,{img['data_base64']}"
                                },
                            }
                        )
                cleaned["content"] = content_blocks
            openai_messages.append(cleaned)

        payload: dict[str, Any] = {
            "model": config.model_name,
            "messages": openai_messages,
        }
        if provider == "openai":
            payload["max_completion_tokens"] = max_tokens
        else:
            payload["max_tokens"] = max_tokens
        if tools:
            payload["tools"] = [
                {
                    "type": "function",
                    "function": {
                        "name": t["name"],
                        "description": t.get("description", ""),
                        "parameters": t.get("parameters", {"type": "object", "properties": {}}),
                    },
                }
                for t in tools
            ]
            if not allow_tool_calls:
                payload["tool_choice"] = "none"
            if provider == "openai" and config.model_name.startswith(
                _OPENAI_TOOLS_WITHOUT_REASONING
            ):
                payload["reasoning_effort"] = "none"

        resp = await _post_with_retry(
            url,
            headers=headers,
            payload=payload,
            timeout=timeout,
            api_key=config.api_key,
            max_retries=max_retries,
        )

        if resp.status_code >= 400:
            raise _status_error(resp, config.api_key)

        data = resp.json()
        choice = data.get("choices", [{}])[0]
        msg = choice.get("message", {})
        content = msg.get("content") or ""
        raw_tool_calls = msg.get("tool_calls") or []
        tool_calls: list[LLMToolCall] = []
        for tc in raw_tool_calls:
            fn = tc.get("function", {})
            raw_args = fn.get("arguments", "{}")
            if isinstance(raw_args, str):
                try:
                    args = json.loads(raw_args)
                except Exception:
                    args = {}
            elif isinstance(raw_args, dict):
                args = raw_args
            else:
                args = {}
            tool_calls.append(
                LLMToolCall(
                    id=tc.get("id", f"call_{len(tool_calls)}"),
                    name=fn.get("name", ""),
                    arguments=args,
                )
            )
        usage_raw = data.get("usage") or {}
        usage = LLMUsage(
            model=config.model_name,
            prompt_tokens=usage_raw.get("prompt_tokens", 0) or 0,
            completion_tokens=usage_raw.get("completion_tokens", 0) or 0,
        )
        raw_turn = dict(msg) if isinstance(msg, dict) and msg else None
        if raw_turn is not None and "role" not in raw_turn:
            raw_turn["role"] = "assistant"
        return LLMResponse(
            content=content,
            tool_calls=tool_calls,
            usage=usage,
            raw_turn=raw_turn,
        )

    elif provider == "gemini":
        base_url = (
            config.base_url.strip().rstrip("/")
            if config.base_url and config.base_url.strip()
            else "https://generativelanguage.googleapis.com"
        )
        url = f"{base_url}/v1beta/models/{config.model_name}:generateContent"
        headers = {
            "Content-Type": "application/json",
        }
        if config.api_key and config.api_key.strip():
            headers["x-goog-api-key"] = config.api_key.strip()

        system_texts = [
            m["content"] for m in messages if m.get("role") == "system" and m.get("content")
        ]
        contents: list[dict[str, Any]] = []

        for m in messages:
            role = m.get("role")
            if role == "system":
                continue
            elif role == "user":
                user_parts: list[dict[str, Any]] = [{"text": m.get("content", "")}]
                images = m.get("images")
                if isinstance(images, list):
                    for img in images:
                        if (
                            isinstance(img, dict)
                            and img.get("mime_type")
                            and img.get("data_base64")
                        ):
                            user_parts.append(
                                {
                                    "inlineData": {
                                        "mimeType": img["mime_type"],
                                        "data": img["data_base64"],
                                    }
                                }
                            )
                contents.append({"role": "user", "parts": user_parts})
            elif role == "assistant":
                raw_parts = m.get("raw_turn")
                if isinstance(raw_parts, list):
                    contents.append({"role": "model", "parts": raw_parts})
                    continue
                parts: list[dict[str, Any]] = []
                if m.get("content"):
                    parts.append({"text": m["content"]})
                if m.get("tool_calls"):
                    for tc in m["tool_calls"]:
                        if isinstance(tc, LLMToolCall):
                            tc_name = tc.name
                            tc_args = tc.arguments
                        elif isinstance(tc, dict):
                            fn = tc.get("function", {})
                            tc_name = fn.get("name", tc.get("name", ""))
                            raw_args = fn.get("arguments", tc.get("arguments", {}))
                            if isinstance(raw_args, str):
                                try:
                                    tc_args = json.loads(raw_args)
                                except Exception:
                                    tc_args = {}
                            else:
                                tc_args = raw_args
                        else:
                            tc_name = ""
                            tc_args = {}
                        parts.append({"functionCall": {"name": tc_name, "args": tc_args}})
                if not parts:
                    parts.append({"text": ""})
                contents.append({"role": "model", "parts": parts})
            elif role == "tool":
                content_val = m.get("content", "")
                if isinstance(content_val, str):
                    try:
                        resp_obj = json.loads(content_val)
                    except Exception:
                        resp_obj = {"result": content_val}
                elif isinstance(content_val, dict):
                    resp_obj = content_val
                else:
                    resp_obj = {"result": content_val}
                if not isinstance(resp_obj, dict):
                    resp_obj = {"result": resp_obj}
                fn_response: dict[str, Any] = {
                    "name": m.get("name", "tool"),
                    "response": resp_obj,
                }
                tool_call_id = m.get("tool_call_id")
                if tool_call_id:
                    fn_response["id"] = tool_call_id
                fn_part = {"functionResponse": fn_response}
                if (
                    contents
                    and contents[-1]["role"] == "user"
                    and contents[-1]["parts"]
                    and "functionResponse" in contents[-1]["parts"][0]
                ):
                    contents[-1]["parts"].append(fn_part)
                else:
                    contents.append({"role": "user", "parts": [fn_part]})

        payload: dict[str, Any] = {
            "contents": contents,
            "generationConfig": {
                "maxOutputTokens": max_tokens,
            },
        }
        if system_texts:
            payload["systemInstruction"] = {"parts": [{"text": "\n\n".join(system_texts)}]}
        if tools:
            declarations = [
                {
                    "name": t["name"],
                    "description": t.get("description", ""),
                    "parameters": t.get("parameters", {"type": "object", "properties": {}}),
                }
                for t in tools
            ]
            payload["tools"] = [{"functionDeclarations": declarations}]
            if not allow_tool_calls:
                payload["toolConfig"] = {"functionCallingConfig": {"mode": "NONE"}}

        resp = await _post_with_retry(
            url,
            headers=headers,
            payload=payload,
            timeout=timeout,
            api_key=config.api_key,
            max_retries=max_retries,
        )

        if resp.status_code >= 400:
            raise _status_error(resp, config.api_key)

        data = resp.json()
        candidates = data.get("candidates") or []
        candidate = candidates[0] if candidates else {}
        parts = candidate.get("content", {}).get("parts", [])
        text_parts: list[str] = []
        tool_calls = []
        for p in parts:
            if "text" in p and p["text"] and not p.get("thought"):
                text_parts.append(p["text"])
            if "functionCall" in p:
                fc = p["functionCall"]
                name = fc.get("name", "")
                args = fc.get("args") or {}
                tool_calls.append(
                    LLMToolCall(id=fc.get("id") or "", name=name, arguments=args)
                )
        usage_raw = data.get("usageMetadata") or {}
        usage = LLMUsage(
            model=config.model_name,
            prompt_tokens=usage_raw.get("promptTokenCount", 0) or 0,
            completion_tokens=(usage_raw.get("candidatesTokenCount", 0) or 0)
            + (usage_raw.get("thoughtsTokenCount", 0) or 0),
        )
        return LLMResponse(
            content="".join(text_parts),
            tool_calls=tool_calls,
            usage=usage,
            raw_turn=list(parts) if parts else None,
        )

    elif provider == "anthropic":
        base_url = (
            config.base_url.strip().rstrip("/")
            if config.base_url and config.base_url.strip()
            else "https://api.anthropic.com"
        )
        url = f"{base_url}/messages" if base_url.endswith("/v1") else f"{base_url}/v1/messages"
        headers = {
            "Content-Type": "application/json",
            "anthropic-version": "2023-06-01",
        }
        if config.api_key and config.api_key.strip():
            headers["x-api-key"] = config.api_key.strip()

        system_texts = [
            m["content"] for m in messages if m.get("role") == "system" and m.get("content")
        ]
        anthropic_messages: list[dict[str, Any]] = []

        for m in messages:
            role = m.get("role")
            if role == "system":
                continue
            elif role == "user":
                images = m.get("images")
                if isinstance(images, list) and images:
                    user_blocks: list[dict[str, Any]] = []
                    for img in images:
                        if (
                            isinstance(img, dict)
                            and img.get("mime_type")
                            and img.get("data_base64")
                        ):
                            user_blocks.append(
                                {
                                    "type": "image",
                                    "source": {
                                        "type": "base64",
                                        "media_type": img["mime_type"],
                                        "data": img["data_base64"],
                                    },
                                }
                            )
                    user_blocks.append({"type": "text", "text": str(m.get("content", ""))})
                    anthropic_messages.append({"role": "user", "content": user_blocks})
                else:
                    anthropic_messages.append({"role": "user", "content": m.get("content", "")})
            elif role == "assistant":
                raw_blocks = m.get("raw_turn")
                if isinstance(raw_blocks, list):
                    anthropic_messages.append({"role": "assistant", "content": raw_blocks})
                    continue
                blocks: list[dict[str, Any]] = []
                if m.get("content"):
                    blocks.append({"type": "text", "text": m["content"]})
                if m.get("tool_calls"):
                    for tc in m["tool_calls"]:
                        if isinstance(tc, LLMToolCall):
                            tc_id = tc.id
                            tc_name = tc.name
                            tc_args = tc.arguments
                        elif isinstance(tc, dict):
                            tc_id = tc.get("id", "")
                            fn = tc.get("function", {})
                            tc_name = fn.get("name", tc.get("name", ""))
                            raw_args = fn.get("arguments", tc.get("arguments", {}))
                            if isinstance(raw_args, str):
                                try:
                                    tc_args = json.loads(raw_args)
                                except Exception:
                                    tc_args = {}
                            else:
                                tc_args = raw_args
                        else:
                            tc_id = ""
                            tc_name = ""
                            tc_args = {}
                        blocks.append(
                            {
                                "type": "tool_use",
                                "id": tc_id or f"tool_{tc_name}",
                                "name": tc_name,
                                "input": tc_args,
                            }
                        )
                if not blocks:
                    blocks.append({"type": "text", "text": ""})
                anthropic_messages.append({"role": "assistant", "content": blocks})
            elif role == "tool":
                content_str = m.get("content", "")
                if not isinstance(content_str, str):
                    content_str = json.dumps(content_str)
                tool_block = {
                    "type": "tool_result",
                    "tool_use_id": m.get("tool_call_id", ""),
                    "content": content_str,
                }
                if (
                    anthropic_messages
                    and anthropic_messages[-1]["role"] == "user"
                    and isinstance(anthropic_messages[-1]["content"], list)
                ):
                    anthropic_messages[-1]["content"].append(tool_block)
                else:
                    anthropic_messages.append({"role": "user", "content": [tool_block]})

        payload = {
            "model": config.model_name,
            "messages": anthropic_messages,
            "max_tokens": max_tokens,
        }
        if system_texts:
            payload["system"] = "\n\n".join(system_texts)
        if tools:
            payload["tools"] = [
                {
                    "name": t["name"],
                    "description": t.get("description", ""),
                    "input_schema": t.get("parameters", {"type": "object", "properties": {}}),
                }
                for t in tools
            ]
            if not allow_tool_calls:
                payload["tool_choice"] = {"type": "none"}

        resp = await _post_with_retry(
            url,
            headers=headers,
            payload=payload,
            timeout=timeout,
            api_key=config.api_key,
            max_retries=max_retries,
        )

        if resp.status_code >= 400:
            raise _status_error(resp, config.api_key)

        data = resp.json()
        content_blocks = data.get("content") or []
        text_parts = []
        tool_calls = []
        for b in content_blocks:
            if b.get("type") == "text":
                text_parts.append(b.get("text", ""))
            elif b.get("type") == "tool_use":
                tool_calls.append(
                    LLMToolCall(
                        id=b.get("id", ""),
                        name=b.get("name", ""),
                        arguments=b.get("input") or {},
                    )
                )
        usage_raw = data.get("usage") or {}
        usage = LLMUsage(
            model=config.model_name,
            prompt_tokens=usage_raw.get("input_tokens", 0) or 0,
            completion_tokens=usage_raw.get("output_tokens", 0) or 0,
        )
        return LLMResponse(
            content="".join(text_parts),
            tool_calls=tool_calls,
            usage=usage,
            raw_turn=list(content_blocks) if content_blocks else None,
        )

    raise LLMError("UNSUPPORTED_PROVIDER", f"Provider '{config.provider}' is not supported")
