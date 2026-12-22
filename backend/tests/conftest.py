import os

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
