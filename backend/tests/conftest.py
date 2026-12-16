import os

# Settings also reads the developer's .env. Blank provider keys keep the suite from calling a
# real LLM; they must be set before any test module builds Settings.
for _name in ("JARVIS_LLM_SMART_API_KEY", "JARVIS_LLM_FAST_API_KEY"):
    os.environ[_name] = ""
