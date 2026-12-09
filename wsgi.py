"""Gunicorn entry point: one worker (cameras and models live in this process), many threads."""
from app import app, create_engine, require_real_password

require_real_password()
create_engine()
