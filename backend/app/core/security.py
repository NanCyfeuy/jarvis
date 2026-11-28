import base64
import hashlib

from cryptography.fernet import Fernet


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
