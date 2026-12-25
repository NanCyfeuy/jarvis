"""Build the Android app with the JARVIS server inside.

Run from any folder:
    python mobile/tool/build_apk.py [arguments for `flutter build apk`]
    python mobile/tool/build_apk.py run [arguments for `flutter run`]
Needs Flutter, a JDK, and uv. The first run downloads Python for Android and the packages.
Only 64-bit ARM phones are supported.
"""

import os
import shutil
import subprocess
import sys
from pathlib import Path

MOBILE = Path(__file__).resolve().parents[1]
BACKEND = MOBILE.parent / "backend"
STAGING = MOBILE / "build" / "server_source"
PACKAGES = MOBILE / "build" / "server_packages"
APP = MOBILE / "build" / "server_app"
REQUIREMENTS = MOBILE / "build" / "server_requirements.txt"

# Not needed for one user on SQLite, and some have no Android build.
LEFT_OUT = ("asyncpg", "httptools", "pyyaml", "uvloop", "watchfiles", "websockets")
# The newest versions with an Android build for this Python. The rest follows backend/uv.lock.
ANDROID_VERSIONS = {
    "cryptography": "48.0.0",
    "pydantic": "2.14.3",
    "pydantic-core": "2.50.4",
}


def run(*command: str, cwd: Path = MOBILE, env: dict[str, str] | None = None) -> None:
    # Resolved here because Windows does not find flutter.bat by the name alone.
    program = shutil.which(command[0]) or command[0]
    subprocess.run([program, *command[1:]], cwd=cwd, env=env, check=True)


def write_requirements() -> None:
    exported = subprocess.run(
        ["uv", "export", "--locked", "--no-dev", "--no-hashes", "--no-annotate", "--no-header",
         "--no-emit-project", *(f"--no-emit-package={name}" for name in LEFT_OUT)],
        cwd=BACKEND, capture_output=True, text=True, check=True,
    ).stdout
    lines, replaced = [], set()
    for line in exported.splitlines():
        name = line.split("==")[0].strip().lower()
        if name in ANDROID_VERSIONS:
            line = f"{name}=={ANDROID_VERSIONS[name]}"
            replaced.add(name)
        # Dropped with the packages for other systems, such as colorama for Windows.
        if "sys_platform == 'win32'" not in line:
            lines.append(line.split(";")[0].strip())
    if replaced != set(ANDROID_VERSIONS):
        sys.exit(f"Not in uv.lock any more: {set(ANDROID_VERSIONS) - replaced}")
    REQUIREMENTS.write_text("\n".join(lines) + "\n", encoding="utf-8")


def stage_server() -> None:
    shutil.rmtree(STAGING, ignore_errors=True)
    skip = shutil.ignore_patterns("__pycache__")
    shutil.copytree(BACKEND / "app", STAGING / "app", ignore=skip)
    shutil.copytree(BACKEND / "alembic", STAGING / "migrations", ignore=skip)
    shutil.copy2(MOBILE / "server" / "main.py", STAGING)


def compile_server() -> None:
    """Compile the server's own code, so that the phone does not have to at every start.

    The migrations stay as source files, because Alembic looks for those.
    """
    found = sorted((MOBILE / "build").glob("build_python_*/python"))
    if len(found) != 1:
        sys.exit(f"Expected one build Python, found {len(found)}; delete mobile/build and retry")
    python = found[0] / ("python.exe" if os.name == "nt" else "bin/python3")
    run(str(python), "-m", "compileall", "-q", "-b", str(APP / "app"))
    for source in (APP / "app").rglob("*.py"):
        source.unlink()


def main() -> None:
    env = os.environ | {
        "SERIOUS_PYTHON_VERSION": "3.14",
        "SERIOUS_PYTHON_SITE_PACKAGES": str(PACKAGES),
        "SERIOUS_PYTHON_APP": str(APP),
    }
    (MOBILE / "build").mkdir(exist_ok=True)
    write_requirements()
    stage_server()
    run("flutter", "pub", "get")
    run(
        "dart", "run", "serious_python:main", "package", str(STAGING),
        "-p", "Android", "--arch", "arm64-v8a", "-r", "-r", "-r", str(REQUIREMENTS),
        "--compile-packages", "--cleanup", env=env,
    )
    compile_server()
    if sys.argv[1:2] == ["run"]:
        run("flutter", *sys.argv[1:], env=env)
    else:
        platform = ("--target-platform", "android-arm64")
        run("flutter", "build", "apk", *platform, *sys.argv[1:], env=env)


if __name__ == "__main__":
    main()
