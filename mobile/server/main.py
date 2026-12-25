"""Entry point of the server inside the Android app; see docs/ON_DEVICE.md."""

import os
import sys
from pathlib import Path

# The embedded interpreter runs this file without __file__; its folder is on sys.path.
root = next(Path(p) for p in sys.path if (Path(p) / "migrations").is_dir())
os.environ["JARVIS_MIGRATIONS_DIR"] = str(root / "migrations")

from app.on_device import run  # noqa: E402

run()
