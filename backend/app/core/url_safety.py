import ipaddress
import re
import socket
from collections.abc import Callable
from typing import NoReturn
from urllib.parse import urlparse

from fastapi import HTTPException, status

_BLOCKED_HOSTNAMES = frozenset({"localhost", "metadata.google.internal"})
_BLOCKED_HOST_SUFFIXES = (".localhost", ".local", ".internal")
_CONTROL_OR_WHITESPACE_RE = re.compile(r"[\s\x00-\x1f\x7f]")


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


def validate_ics_url(
    url: str,
    *,
    allow_private: bool,
    resolve_host: Callable[[str], list[str]] | None = None,
) -> str:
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

    if not allow_private:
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
        else:
            resolver = resolve_host or _default_resolve_host
            try:
                resolved_ips = resolver(normalized_host)
            except OSError:
                _raise_invalid_ics_url("ICS URL hostname could not be resolved")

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

    return cleaned
