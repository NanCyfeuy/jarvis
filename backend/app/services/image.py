import base64
import binascii
import re

from fastapi import HTTPException, status

from app.schemas.vision import MAX_IMAGE_BYTES

_DATA_URI_RE = re.compile(r"^data:([^;,]+);base64,(.*)$", re.DOTALL | re.IGNORECASE)
_MAX_BASE64_LENGTH = ((MAX_IMAGE_BYTES * 4) // 3) + 16


def _matches_magic_bytes(raw_bytes: bytes, mime_type: str) -> bool:
    if mime_type == "image/jpeg":
        return raw_bytes.startswith(b"\xff\xd8\xff")
    if mime_type == "image/png":
        return raw_bytes.startswith(b"\x89PNG\r\n\x1a\n")
    if mime_type == "image/webp":
        return len(raw_bytes) >= 12 and raw_bytes[:4] == b"RIFF" and raw_bytes[8:12] == b"WEBP"
    return False


def validate_and_decode_image(image_base64: str, mime_type: str) -> str:
    raw = image_base64.strip()
    if raw.lower().startswith("data:"):
        match = _DATA_URI_RE.match(raw)
        if match is None:
            raise HTTPException(
                status_code=status.HTTP_400_BAD_REQUEST,
                detail={
                    "code": "INVALID_IMAGE_FORMAT",
                    "message": "Invalid data URI format for image_base64",
                    "details": {},
                },
            )
        uri_mime = match.group(1).strip().lower()
        if uri_mime != mime_type:
            raise HTTPException(
                status_code=status.HTTP_400_BAD_REQUEST,
                detail={
                    "code": "INVALID_IMAGE_FORMAT",
                    "message": "Data URI MIME type does not match declared mime_type",
                    "details": {"uri_mime_type": uri_mime, "mime_type": mime_type},
                },
            )
        raw = match.group(2)

    cleaned = re.sub(r"\s+", "", raw)
    if not cleaned:
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail={
                "code": "EMPTY_IMAGE",
                "message": "Image data is empty",
                "details": {},
            },
        )

    if len(cleaned) > _MAX_BASE64_LENGTH:
        raise HTTPException(
            status_code=status.HTTP_413_CONTENT_TOO_LARGE,
            detail={
                "code": "IMAGE_TOO_LARGE",
                "message": f"Image exceeds maximum allowed size of {MAX_IMAGE_BYTES} bytes",
                "details": {"max_bytes": MAX_IMAGE_BYTES},
            },
        )

    try:
        raw_bytes = base64.b64decode(cleaned, validate=True)
    except (ValueError, binascii.Error) as exc:
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail={
                "code": "INVALID_IMAGE_BASE64",
                "message": "Invalid base64 image payload",
                "details": {},
            },
        ) from exc

    if len(raw_bytes) == 0:
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail={
                "code": "EMPTY_IMAGE",
                "message": "Decoded image is empty",
                "details": {},
            },
        )

    if len(raw_bytes) > MAX_IMAGE_BYTES:
        raise HTTPException(
            status_code=status.HTTP_413_CONTENT_TOO_LARGE,
            detail={
                "code": "IMAGE_TOO_LARGE",
                "message": f"Image exceeds maximum allowed size of {MAX_IMAGE_BYTES} bytes",
                "details": {"max_bytes": MAX_IMAGE_BYTES, "actual_bytes": len(raw_bytes)},
            },
        )

    if not _matches_magic_bytes(raw_bytes, mime_type):
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail={
                "code": "INVALID_IMAGE_CONTENT",
                "message": "Image bytes do not match declared MIME type",
                "details": {"mime_type": mime_type},
            },
        )

    return base64.b64encode(raw_bytes).decode("ascii")
