"""Shared environment for backend tests; loaded before app imports."""
import os
import tempfile
from pathlib import Path

os.environ["KOUROSH_DB_PATH"] = str(
    Path(tempfile.gettempdir()) / f"kourosh-backend-test-{os.getpid()}.db"
)
os.environ["KOUROSH_JWT_SECRET"] = "test-only-secret-that-is-long-enough-123456"
