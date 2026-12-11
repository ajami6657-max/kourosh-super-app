import os
import tempfile
from pathlib import Path

os.environ["KOUROSH_DB_PATH"] = str(
    Path(tempfile.gettempdir()) / f"kourosh-auth-test-{os.getpid()}.db"
)
os.environ["KOUROSH_JWT_SECRET"] = "test-only-secret-that-is-long-enough-123456"

from fastapi.testclient import TestClient
from app.main import app

client = TestClient(app)


def test_registration_login_and_profile():
    email = f"tester-{os.getpid()}@example.com"
    password = "StrongPass123"

    created = client.post("/auth/register", json={"email": email, "password": password})
    assert created.status_code == 201
    assert created.json()["email"] == email

    duplicate = client.post("/auth/register", json={"email": email, "password": password})
    assert duplicate.status_code == 409

    login = client.post("/auth/login", json={"email": email, "password": password})
    assert login.status_code == 200
    token = login.json()["access_token"]

    profile = client.get("/auth/me", headers={"Authorization": f"Bearer {token}"})
    assert profile.status_code == 200
    assert profile.json()["email"] == email

    updated = client.patch(
        "/auth/me",
        headers={"Authorization": f"Bearer {token}"},
        json={"display_name": "کاربر کوروش", "avatar_url": "https://example.com/avatar.png"},
    )
    assert updated.status_code == 200
    assert updated.json()["display_name"] == "کاربر کوروش"
    assert updated.json()["avatar_url"] == "https://example.com/avatar.png"

    bad_login = client.post("/auth/login", json={"email": email, "password": "WrongPass123"})
    assert bad_login.status_code == 401


def test_profile_requires_token():
    response = client.get("/auth/me")
    assert response.status_code == 401
