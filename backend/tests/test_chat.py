import os
import tempfile
from pathlib import Path

os.environ["KOUROSH_DB_PATH"] = str(
    Path(tempfile.gettempdir()) / f"kourosh-chat-test-{os.getpid()}.db"
)
os.environ["KOUROSH_JWT_SECRET"] = "test-only-secret-that-is-long-enough-123456"

from fastapi.testclient import TestClient
from app.main import app

client = TestClient(app)


def register_and_login(tag: str) -> tuple[int, str]:
    email = f"{tag}-{os.getpid()}@example.com"
    password = "StrongPass123"
    created = client.post("/auth/register", json={"email": email, "password": password})
    assert created.status_code == 201
    user_id = created.json()["id"]
    login = client.post("/auth/login", json={"email": email, "password": password})
    assert login.status_code == 200
    return user_id, login.json()["access_token"]


def test_private_conversation_and_idempotent_message():
    alice_id, alice_token = register_and_login("alice")
    bob_id, bob_token = register_and_login("bob")

    created = client.post(
        "/chat/conversations",
        headers={"Authorization": f"Bearer {alice_token}"},
        json={"participant_ids": [bob_id]},
    )
    assert created.status_code == 201
    conversation_id = created.json()["id"]

    sent = client.post(
        f"/chat/conversations/{conversation_id}/messages",
        headers={"Authorization": f"Bearer {alice_token}"},
        json={"body": "سلام کوروش", "client_message_id": "local-001"},
    )
    assert sent.status_code == 201
    message_id = sent.json()["id"]

    retried = client.post(
        f"/chat/conversations/{conversation_id}/messages",
        headers={"Authorization": f"Bearer {alice_token}"},
        json={"body": "سلام کوروش", "client_message_id": "local-001"},
    )
    assert retried.status_code == 201
    assert retried.json()["id"] == message_id

    history = client.get(
        f"/chat/conversations/{conversation_id}/messages",
        headers={"Authorization": f"Bearer {bob_token}"},
    )
    assert history.status_code == 200
    assert len(history.json()["items"]) == 1
    assert history.json()["items"][0]["body"] == "سلام کوروش"

    outsider_id, outsider_token = register_and_login("outsider")
    forbidden = client.get(
        f"/chat/conversations/{conversation_id}/messages",
        headers={"Authorization": f"Bearer {outsider_token}"},
    )
    assert forbidden.status_code == 404

    conversations = client.get(
        "/chat/conversations",
        headers={"Authorization": f"Bearer {alice_token}"},
    )
    assert conversations.status_code == 200
    assert conversations.json()["items"][0]["id"] == conversation_id
