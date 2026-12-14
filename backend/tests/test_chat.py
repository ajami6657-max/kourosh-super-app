import os
import pytest
from fastapi.testclient import TestClient
from app.main import app

client = TestClient(app)


@pytest.fixture(autouse=True)
def reset_rate_limits():
    from app import rate_limit, chat
    rate_limit._BUCKETS.clear()
    chat._ACTIVE_WEBSOCKETS = 0
    chat._USER_WEBSOCKETS.clear()
    yield
    rate_limit._BUCKETS.clear()
    chat._ACTIVE_WEBSOCKETS = 0
    chat._USER_WEBSOCKETS.clear()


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

    opened_again = client.post(
        "/chat/conversations",
        headers={"Authorization": f"Bearer {alice_token}"},
        json={"participant_ids": [bob_id]},
    )
    assert opened_again.status_code == 201
    assert opened_again.json()["id"] == conversation_id

    sent = client.post(
        f"/chat/conversations/{conversation_id}/messages",
        headers={"Authorization": f"Bearer {alice_token}"},
        json={"body": "سلام کوروش", "client_message_id": "local-001"},
    )
    assert sent.status_code == 201
    message_id = sent.json()["id"]
    assert sent.json()["client_message_id"] == "local-001"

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
    assert history.json()["items"][0]["client_message_id"] == "local-001"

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
    assert conversations.json()["items"][0]["member_names"] is not None



def test_user_search_returns_public_profiles_only():
    alice_id, alice_token = register_and_login("search-alice")
    bob_id, bob_token = register_and_login("search-bob")

    updated = client.patch(
        "/auth/me",
        headers={"Authorization": f"Bearer {bob_token}"},
        json={"display_name": "KouroshFriend"},
    )
    assert updated.status_code == 200

    found = client.get(
        "/chat/users/search",
        params={"q": "Kourosh"},
        headers={"Authorization": f"Bearer {alice_token}"},
    )
    assert found.status_code == 200
    assert found.json()["items"] == [{"id": bob_id, "display_name": "KouroshFriend"}]
    assert "email" not in found.json()["items"][0]

    own_search = client.get(
        "/chat/users/search",
        params={"q": "search-alice"},
        headers={"Authorization": f"Bearer {alice_token}"},
    )
    assert own_search.status_code == 200
    assert all(item["id"] != alice_id for item in own_search.json()["items"])

    unauthenticated = client.get("/chat/users/search", params={"q": "Ko"})
    assert unauthenticated.status_code == 401



def test_group_conversation_has_all_members_and_shared_messages():
    owner_id, owner_token = register_and_login("group-owner")
    member_a_id, member_a_token = register_and_login("group-a")
    member_b_id, member_b_token = register_and_login("group-b")

    created = client.post(
        "/chat/conversations",
        headers={"Authorization": f"Bearer {owner_token}"},
        json={"participant_ids": [member_a_id, member_b_id], "name": "Kourosh Friends"},
    )
    assert created.status_code == 201
    conversation_id = created.json()["id"]
    assert created.json()["name"] == "Kourosh Friends"

    renamed = client.patch(
        f"/chat/conversations/{conversation_id}",
        headers={"Authorization": f"Bearer {owner_token}"},
        json={"name": "Family Group"},
    )
    assert renamed.status_code == 200
    assert renamed.json()["name"] == "Family Group"

    persisted = client.get(
        "/chat/conversations",
        headers={"Authorization": f"Bearer {owner_token}"},
    )
    group_item = next(item for item in persisted.json()["items"] if item["id"] == conversation_id)
    assert group_item["name"] == "Family Group"
    assert set(created.json()["member_ids"]) == {owner_id, member_a_id, member_b_id}

    for token in (owner_token, member_a_token, member_b_token):
        inbox = client.get(
            "/chat/conversations",
            headers={"Authorization": f"Bearer {token}"},
        )
        assert inbox.status_code == 200
        assert any(item["id"] == conversation_id for item in inbox.json()["items"])

    sent = client.post(
        f"/chat/conversations/{conversation_id}/messages",
        headers={"Authorization": f"Bearer {member_a_token}"},
        json={"body": "سلام به اعضای گروه", "client_message_id": "group-message-001"},
    )
    assert sent.status_code == 201

    history = client.get(
        f"/chat/conversations/{conversation_id}/messages",
        headers={"Authorization": f"Bearer {member_b_token}"},
    )
    assert history.status_code == 200
    assert history.json()["items"][0]["body"] == "سلام به اعضای گروه"



def test_image_attachment_requires_membership_and_is_bound_to_message(tmp_path, monkeypatch):
    from app import chat

    monkeypatch.setattr(chat, "UPLOAD_DIR", tmp_path)
    owner_id, owner_token = register_and_login("media-owner")
    member_id, member_token = register_and_login("media-member")
    outsider_id, outsider_token = register_and_login("media-outsider")

    created = client.post(
        "/chat/conversations",
        headers={"Authorization": f"Bearer {owner_token}"},
        json={"participant_ids": [member_id]},
    )
    conversation_id = created.json()["id"]
    headers = {"Authorization": f"Bearer {owner_token}"}
    png = b"\x89PNG\r\n\x1a\n" + b"test-image-bytes"

    uploaded = client.post(
        f"/chat/conversations/{conversation_id}/attachments",
        headers=headers,
        files={"file": ("sample.png", png, "image/png")},
    )
    assert uploaded.status_code == 201
    attachment_id = uploaded.json()["id"]

    sent = client.post(
        f"/chat/conversations/{conversation_id}/messages",
        headers=headers,
        json={"body": "تصویر پیوست شد", "attachment_id": attachment_id},
    )
    assert sent.status_code == 201
    assert sent.json()["attachment_id"] == attachment_id

    downloaded = client.get(
        f"/chat/attachments/{attachment_id}",
        headers={"Authorization": f"Bearer {member_token}"},
    )
    assert downloaded.status_code == 200
    assert downloaded.content == png

    forbidden = client.get(
        f"/chat/attachments/{attachment_id}",
        headers={"Authorization": f"Bearer {outsider_token}"},
    )
    assert forbidden.status_code == 404

    wrong_type = client.post(
        f"/chat/conversations/{conversation_id}/attachments",
        headers=headers,
        files={"file": ("fake.txt", b"not-an-image", "image/png")},
    )
    assert wrong_type.status_code == 415


def test_authenticated_websocket_receives_new_messages():
    alice_id, alice_token = register_and_login("socket-alice")
    bob_id, bob_token = register_and_login("socket-bob")
    created = client.post(
        "/chat/conversations",
        headers={"Authorization": f"Bearer {alice_token}"},
        json={"participant_ids": [bob_id]},
    )
    assert created.status_code == 201
    conversation_id = created.json()["id"]

    with client.websocket_connect(f"/chat/ws/{conversation_id}") as socket:
        socket.send_json({"type": "auth", "token": alice_token, "after_id": 0})
        ready = socket.receive_json()
        assert ready["type"] == "ready"

        sent = client.post(
            f"/chat/conversations/{conversation_id}/messages",
            headers={"Authorization": f"Bearer {bob_token}"},
            json={"body": "پیام بلادرنگ کوروش", "client_message_id": "socket-message-1"},
        )
        assert sent.status_code == 201
        event = socket.receive_json()
        assert event["type"] == "message"
        assert event["message"]["body"] == "پیام بلادرنگ کوروش"
        assert event["message"]["sender_id"] == bob_id


def test_websocket_rejects_invalid_token():
    with client.websocket_connect("/chat/ws/1") as socket:
        socket.send_json({"type": "auth", "token": "invalid"})
        with pytest.raises(Exception):
            socket.receive_json()


def test_websocket_limits_concurrent_connections_per_user(monkeypatch):
    from app import chat

    monkeypatch.setattr(chat, "MAX_USER_WEBSOCKETS", 1)
    alice_id, alice_token = register_and_login("socket-limit-alice")
    bob_id, bob_token = register_and_login("socket-limit-bob")
    created = client.post(
        "/chat/conversations",
        headers={"Authorization": f"Bearer {alice_token}"},
        json={"participant_ids": [bob_id]},
    )
    conversation_id = created.json()["id"]

    with client.websocket_connect(f"/chat/ws/{conversation_id}") as first:
        first.send_json({"type": "auth", "token": alice_token, "after_id": 0})
        assert first.receive_json()["type"] == "ready"

        with client.websocket_connect(f"/chat/ws/{conversation_id}") as second:
            second.send_json({"type": "auth", "token": alice_token, "after_id": 0})
            with pytest.raises(Exception):
                second.receive_json()

        assert chat._ACTIVE_WEBSOCKETS == 1
        assert chat._USER_WEBSOCKETS[alice_id] == 1

    assert chat._ACTIVE_WEBSOCKETS == 0
    assert alice_id not in chat._USER_WEBSOCKETS


def test_image_upload_rate_limit_is_per_user(tmp_path, monkeypatch):
    from app import chat

    monkeypatch.setattr(chat, "UPLOAD_DIR", tmp_path)
    owner_id, owner_token = register_and_login("upload-limit-owner")
    member_id, member_token = register_and_login("upload-limit-member")
    created = client.post(
        "/chat/conversations",
        headers={"Authorization": f"Bearer {owner_token}"},
        json={"participant_ids": [member_id]},
    )
    conversation_id = created.json()["id"]
    headers = {"Authorization": f"Bearer {owner_token}"}
    png = b"\x89PNG\r\n\x1a\n" + b"test-image"

    for index in range(10):
        uploaded = client.post(
            f"/chat/conversations/{conversation_id}/attachments",
            headers=headers,
            files={"file": (f"sample-{index}.png", png, "image/png")},
        )
        assert uploaded.status_code == 201

    blocked = client.post(
        f"/chat/conversations/{conversation_id}/attachments",
        headers=headers,
        files={"file": ("sample-blocked.png", png, "image/png")},
    )
    assert blocked.status_code == 429
    assert int(blocked.headers["Retry-After"]) > 0

    other_member_upload = client.post(
        f"/chat/conversations/{conversation_id}/attachments",
        headers={"Authorization": f"Bearer {member_token}"},
        files={"file": ("member.png", png, "image/png")},
    )
    assert other_member_upload.status_code == 201



def test_message_history_paginates_without_gaps_or_duplicates():
    _, alice_token = register_and_login("pagination-alice")
    bob_id, bob_token = register_and_login("pagination-bob")
    created = client.post(
        "/chat/conversations",
        headers={"Authorization": f"Bearer {alice_token}"},
        json={"participant_ids": [bob_id]},
    )
    assert created.status_code == 201
    conversation_id = created.json()["id"]
    headers = {"Authorization": f"Bearer {alice_token}"}

    sent_ids = []
    for index in range(5):
        sent = client.post(
            f"/chat/conversations/{conversation_id}/messages",
            headers=headers,
            json={"body": f"pagination-{index}", "client_message_id": f"pagination-{index}"},
        )
        assert sent.status_code == 201
        sent_ids.append(sent.json()["id"])

    newest = client.get(
        f"/chat/conversations/{conversation_id}/messages",
        params={"limit": 2},
        headers=headers,
    )
    assert newest.status_code == 200
    newest_items = newest.json()["items"]
    assert [item["id"] for item in newest_items] == sent_ids[-2:]

    older = client.get(
        f"/chat/conversations/{conversation_id}/messages",
        params={"limit": 2, "before_id": newest_items[0]["id"]},
        headers=headers,
    )
    assert older.status_code == 200
    older_items = older.json()["items"]
    assert [item["id"] for item in older_items] == sent_ids[-4:-2]
    assert set(item["id"] for item in older_items).isdisjoint(
        item["id"] for item in newest_items
    )

    oldest = client.get(
        f"/chat/conversations/{conversation_id}/messages",
        params={"limit": 2, "before_id": older_items[0]["id"]},
        headers={"Authorization": f"Bearer {bob_token}"},
    )
    assert oldest.status_code == 200
    assert [item["id"] for item in oldest.json()["items"]] == sent_ids[:1]

    invalid_limit = client.get(
        f"/chat/conversations/{conversation_id}/messages",
        params={"limit": 101},
        headers=headers,
    )
    assert invalid_limit.status_code == 422
