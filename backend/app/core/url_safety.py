import asyncio
import inspect
import ipaddress
import re
import socket
import threading
import time
from collections.abc import Awaitable, Callable
from typing import NoReturn
from urllib.parse import urlparse

from fastapi import HTTPException, status

_BLOCKED_HOSTNAMES = frozenset({"localhost", "metadata.google.internal"})
_BLOCKED_HOST_SUFFIXES = (".localhost", ".local", ".internal")
_CONTROL_OR_WHITESPACE_RE = re.compile(r"[\s\x00-\x1f\x7f]")

DEFAULT_DNS_CACHE_TTL_SECONDS = 30.0
_DNS_CACHE_MAX_ENTRIES = 256
_DNS_CACHE_LOCK = threading.Lock()
_DNS_CACHE: dict[tuple[int, str], tuple[float, tuple[str, ...]]] = {}
_dns_clock: Callable[[], float] = time.monotonic


def clear_dns_cache() -> None:
    with _DNS_CACHE_LOCK:
        _DNS_CACHE.clear()


def _get_cached_dns(cache_key: tuple[int, str]) -> list[str] | None:
    now = _dns_clock()
    with _DNS_CACHE_LOCK:
        entry = _DNS_CACHE.get(cache_key)
        if entry is None:
            return None
        expires_at, ips = entry
        if now >= expires_at:
            _DNS_CACHE.pop(cache_key, None)
            return None
        return list(ips)


def _set_cached_dns(cache_key: tuple[int, str], ips: list[str], ttl_seconds: float) -> None:
    if ttl_seconds <= 0 or not ips:
        return
    now = _dns_clock()
    expires_at = now + ttl_seconds
    with _DNS_CACHE_LOCK:
        expired_keys = [key for key, (exp, _) in _DNS_CACHE.items() if now >= exp]
        for key in expired_keys:
            _DNS_CACHE.pop(key, None)
        if cache_key not in _DNS_CACHE and len(_DNS_CACHE) >= _DNS_CACHE_MAX_ENTRIES:
            oldest_key = min(_DNS_CACHE, key=lambda key: _DNS_CACHE[key][0])
            _DNS_CACHE.pop(oldest_key, None)
        _DNS_CACHE[cache_key] = (expires_at, tuple(ips))


def _raise_invalid_ics_url(message: str) -> NoReturn:
    raise HTTPException(
        status_code=status.HTTP_400_BAD_REQUEST,
        detail={
            "code": "INVALID_ICS_URL",
            "message": message,
            "details": {},
        },
    )


def _is_blocked_ip(ip_str: str) -> bool:
    cleaned_ip = ip_str.split("%", 1)[0]
    ip = ipaddress.ip_address(cleaned_ip)
    if isinstance(ip, ipaddress.IPv6Address) and ip.ipv4_mapped is not None:
        ip = ip.ipv4_mapped
    return (
        not ip.is_global
        or ip.is_private
        or ip.is_loopback
        or ip.is_link_local
        or ip.is_multicast
        or ip.is_reserved
        or ip.is_unspecified
    )


def _default_resolve_host(host: str) -> list[str]:
    infos = socket.getaddrinfo(host, None, type=socket.SOCK_STREAM)
    addresses: list[str] = []
    for info in infos:
        sockaddr = info[4]
        if sockaddr and isinstance(sockaddr[0], str):
            addr = sockaddr[0].split("%", 1)[0]
            if addr not in addresses:
                addresses.append(addr)
    return addresses


def _validate_ics_url_preflight(url: str, *, allow_private: bool) -> tuple[str, str | None]:
    if not isinstance(url, str):
        _raise_invalid_ics_url("ICS URL must be a string")

    cleaned = url.strip()
    if not cleaned:
        _raise_invalid_ics_url("ICS URL must not be empty")
    if _CONTROL_OR_WHITESPACE_RE.search(url):
        _raise_invalid_ics_url("ICS URL must not contain whitespace or control characters")

    try:
        parsed = urlparse(cleaned)
    except ValueError:
        _raise_invalid_ics_url("ICS URL is malformed")

    if parsed.scheme.lower() not in ("http", "https"):
        _raise_invalid_ics_url("ICS URL must use http or https scheme")

    if parsed.username is not None or parsed.password is not None:
        _raise_invalid_ics_url("ICS URL must not contain embedded credentials")

    host = parsed.hostname
    if not host:
        _raise_invalid_ics_url("ICS URL must include a valid hostname")

    if allow_private:
        return cleaned, None

    normalized_host = host.rstrip(".").lower()
    if (
        not normalized_host
        or normalized_host in _BLOCKED_HOSTNAMES
        or normalized_host.endswith(_BLOCKED_HOST_SUFFIXES)
    ):
        _raise_invalid_ics_url("ICS URL hostname is not allowed")

    ip_candidate = normalized_host.split("%", 1)[0]
    is_literal_ip = False
    try:
        ipaddress.ip_address(ip_candidate)
        is_literal_ip = True
    except ValueError:
        is_literal_ip = False

    if is_literal_ip:
        if _is_blocked_ip(ip_candidate):
            _raise_invalid_ics_url("ICS URL must not target private or internal IP addresses")
        return cleaned, None

    return cleaned, normalized_host


def _validate_resolved_ips(resolved_ips: list[str]) -> None:
    if not resolved_ips:
        _raise_invalid_ics_url("ICS URL hostname resolved to no IP addresses")

    for ip_str in resolved_ips:
        try:
            if _is_blocked_ip(ip_str):
                _raise_invalid_ics_url(
                    "ICS URL hostname resolves to a private or internal IP address"
                )
        except ValueError:
            _raise_invalid_ics_url("ICS URL hostname resolved to an invalid IP address")


def validate_ics_url(
    url: str,
    *,
    allow_private: bool,
    resolve_host: Callable[[str], list[str]] | None = None,
) -> str:
    cleaned, host_to_resolve = _validate_ics_url_preflight(url, allow_private=allow_private)
    if host_to_resolve is not None:
        resolver = resolve_host or _default_resolve_host
        try:
            resolved_ips = resolver(host_to_resolve)
        except OSError:
            _raise_invalid_ics_url("ICS URL hostname could not be resolved")
        _validate_resolved_ips(resolved_ips)
    return cleaned


async def validate_ics_url_async(
    url: str,
    *,
    allow_private: bool,
    resolve_host: Callable[[str], list[str] | Awaitable[list[str]]] | None = None,
    cache_ttl_seconds: float = DEFAULT_DNS_CACHE_TTL_SECONDS,
) -> str:
    cleaned, host_to_resolve = _validate_ics_url_preflight(url, allow_private=allow_private)
    if host_to_resolve is None:
        return cleaned

    if resolve_host is None:
        resolver = _default_resolve_host
        cache_key = (id(resolver), host_to_resolve)
        if cache_ttl_seconds > 0:
            cached_ips = _get_cached_dns(cache_key)
            if cached_ips is not None:
                _validate_resolved_ips(cached_ips)
                return cleaned
        try:
            resolved_ips = await asyncio.to_thread(resolver, host_to_resolve)
        except OSError:
            _raise_invalid_ics_url("ICS URL hostname could not be resolved")
        _validate_resolved_ips(resolved_ips)
        if cache_ttl_seconds > 0:
            _set_cached_dns(cache_key, resolved_ips, cache_ttl_seconds)
        return cleaned

    try:
        if inspect.iscoroutinefunction(resolve_host):
            resolved_ips = await resolve_host(host_to_resolve)
        else:
            result = await asyncio.to_thread(resolve_host, host_to_resolve)
            resolved_ips = await result if inspect.isawaitable(result) else result
    except OSError:
        _raise_invalid_ics_url("ICS URL hostname could not be resolved")

    _validate_resolved_ips(resolved_ips)
    return cleaned
