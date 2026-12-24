import atexit
import os
import shutil
import subprocess
import sys
import tempfile
import threading
from pathlib import Path

# Settings also reads the developer's .env. Blank provider/OAuth keys keep the suite from calling
# real external services; they must be set before any test module builds Settings.
for _name in (
    "JARVIS_LLM_SMART_API_KEY",
    "JARVIS_LLM_FAST_API_KEY",
    "GOOGLE_OAUTH_CLIENT_ID",
    "GOOGLE_OAUTH_CLIENT_SECRET",
    "GOOGLE_OAUTH_REDIRECT_URI",
    "NOTION_OAUTH_CLIENT_ID",
    "NOTION_OAUTH_CLIENT_SECRET",
    "NOTION_OAUTH_REDIRECT_URI",
):
    os.environ[_name] = ""

_BACKEND_DIR = Path(__file__).resolve().parents[1]
_ALEMBIC_INI = _BACKEND_DIR / "alembic.ini"
_TEMPLATE_LOCK = threading.Lock()
_TEMPLATE_DB: Path | None = None


def _ensure_template_db() -> Path:
    global _TEMPLATE_DB
    if _TEMPLATE_DB is not None and _TEMPLATE_DB.exists():
        return _TEMPLATE_DB
    with _TEMPLATE_LOCK:
        if _TEMPLATE_DB is not None and _TEMPLATE_DB.exists():
            return _TEMPLATE_DB
        tmp_dir = Path(tempfile.mkdtemp(prefix="jarvis_alembic_template_"))
        atexit.register(shutil.rmtree, tmp_dir, True)
        template_path = tmp_dir / "template.db"
        env = os.environ.copy()
        env["DATABASE_URL"] = f"sqlite+aiosqlite:///{template_path.as_posix()}"
        result = subprocess.run(
            [sys.executable, "-m", "alembic", "-c", str(_ALEMBIC_INI), "upgrade", "head"],
            cwd=str(_BACKEND_DIR),
            env=env,
            capture_output=True,
            text=True,
            check=False,
        )
        assert result.returncode == 0, (
            f"alembic template upgrade failed:\n{result.stdout}\n{result.stderr}"
        )
        _TEMPLATE_DB = template_path
        return template_path


def copy_migrated_db(db_path: Path) -> None:
    template = _ensure_template_db()
    db_path.parent.mkdir(parents=True, exist_ok=True)
    shutil.copy2(template, db_path)
