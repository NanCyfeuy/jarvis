import base64
import hashlib
import uuid
from datetime import UTC, datetime, timedelta
from typing import Any

import jwt
from argon2 import PasswordHasher
from argon2.exceptions import InvalidHashError, VerificationError, VerifyMismatchError
from cryptography.fernet import Fernet

_pwd_hasher = PasswordHasher()


def _resolve_fernet(secret_material: str) -> Fernet:
    raw = secret_material.strip()
    if raw:
        try:
            return Fernet(raw.encode("utf-8"))
        except ValueError:
            derived = base64.urlsafe_b64encode(hashlib.sha256(raw.encode("utf-8")).digest())
            return Fernet(derived)
    derived = base64.urlsafe_b64encode(hashlib.sha256(b"jarvis-dev-ephemeral-key").digest())
    return Fernet(derived)


def encrypt_secret(plaintext: str, secret_material: str) -> str:
    if not plaintext:
        return ""
    fernet = _resolve_fernet(secret_material)
    return fernet.encrypt(plaintext.encode("utf-8")).decode("utf-8")


def decrypt_secret(ciphertext: str, secret_material: str) -> str:
    if not ciphertext:
        return ""
    fernet = _resolve_fernet(secret_material)
    return fernet.decrypt(ciphertext.encode("utf-8")).decode("utf-8")


def mask_secret(plaintext: str) -> str:
    if not plaintext:
        return ""
    if len(plaintext) <= 4:
        return "****"
    return f"****{plaintext[-4:]}"


def hash_password(password: str) -> str:
    return _pwd_hasher.hash(password)


def verify_password(password: str, password_hash: str) -> bool:
    try:
        return _pwd_hasher.verify(password_hash, password)
    except (VerifyMismatchError, InvalidHashError, VerificationError):
        return False


def hash_token(token: str) -> str:
    return hashlib.sha256(token.encode("utf-8")).hexdigest()


def create_access_token(
    user_id: str,
    role: str,
    secret: str,
    expire_minutes: int,
) -> str:
    now = datetime.now(UTC)
    expires = now + timedelta(minutes=expire_minutes)
    payload = {
        "sub": user_id,
        "role": role,
        "type": "access",
        "iat": int(now.timestamp()),
        "exp": int(expires.timestamp()),
        "jti": str(uuid.uuid4()),
    }
    return jwt.encode(payload, secret, algorithm="HS256")


def create_refresh_token(
    user_id: str,
    secret: str,
    expire_days: int,
) -> tuple[str, str, datetime]:
    now = datetime.now(UTC)
    expires = now + timedelta(days=expire_days)
    payload = {
        "sub": user_id,
        "type": "refresh",
        "iat": int(now.timestamp()),
        "exp": int(expires.timestamp()),
        "jti": str(uuid.uuid4()),
    }
    raw_token = jwt.encode(payload, secret, algorithm="HS256")
    token_hash = hash_token(raw_token)
    return raw_token, token_hash, expires


def decode_token(token: str, secret: str, expected_type: str) -> dict[str, Any]:
    try:
        payload = jwt.decode(token, secret, algorithms=["HS256"])
    except jwt.PyJWTError as e:
        raise ValueError(f"Invalid token: {e}") from e

    token_type = payload.get("type")
    if token_type != expected_type:
        raise ValueError(f"Invalid token type: expected '{expected_type}', got '{token_type}'")
    return payload
