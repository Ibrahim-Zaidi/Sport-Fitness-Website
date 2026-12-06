import os


class Config:
    # These are configuration placeholders for local development.
    # Real database settings will be added during team integration.
    SECRET_KEY = os.getenv("SECRET_KEY", "development-only-change-this")
    JSON_SORT_KEYS = False
