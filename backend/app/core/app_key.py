import hmac

from starlette.datastructures import Headers
from starlette.responses import JSONResponse
from starlette.types import ASGIApp, Receive, Scope, Send

APP_KEY_HEADER = "X-Jarvis-App-Key"

# The browser opens the OAuth callbacks and cannot send the header. Their signed, single-use
# state protects them.
_OPEN_PATHS = frozenset(
    {
        "/health",
        "/api/v1/integrations/google/callback",
        "/api/v1/integrations/notion/callback",
    }
)


class AppKeyMiddleware:
    """Refuse requests that do not come from the app itself.

    Other apps on the phone and web pages in its browser can reach 127.0.0.1 too.
    """

    def __init__(self, app: ASGIApp, app_key: str) -> None:
        self.app = app
        self._app_key = app_key.encode()

    async def __call__(self, scope: Scope, receive: Receive, send: Send) -> None:
        if scope["type"] == "http" and scope["path"] not in _OPEN_PATHS:
            sent = Headers(scope=scope).get(APP_KEY_HEADER, "")
            if not hmac.compare_digest(sent.encode(), self._app_key):
                response = JSONResponse(
                    status_code=403,
                    content={
                        "error": {
                            "code": "APP_KEY_REQUIRED",
                            "message": "This server only answers its own app",
                            "details": {},
                        }
                    },
                )
                await response(scope, receive, send)
                return
        await self.app(scope, receive, send)
