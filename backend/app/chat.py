"""Persistent, authenticated one-to-one and group messaging for Kourosh.

This messaging slice supports text and authenticated image attachments. Realtime delivery and E2E
encryption are deliberately not advertised as implemented yet.
"""
import asyncio
import os
import time
import uuid
from pathlib import Path
from typing import Annotated

from fastapi import APIRouter, Depends, File, HTTPException, Query, Request, UploadFile, WebSocket, WebSocketDisconnect
from fastapi.responses import FileResponse
from pydantic import BaseModel, Field

from app.auth import UserPublic, connect, current_user, user_from_token
from app.rate_limit import enforce_rate_limit

router = APIRouter(prefix="/chat", tags=["messaging"])
MAX_ACTIVE_WEBSOCKETS = 500
MAX_USER_WEBSOCKETS = 5
_ACTIVE_WEBSOCKETS = 0
_USER_WEBSOCKETS: dict[int, int] = {}
_WEBSOCKET_LOCK = asyncio.Lock()
UPLOAD_DIR = Path(os.getenv("KOUROSH_UPLOAD_DIR", "./data/uploads"))
MAX_ATTACHMENT_BYTES = 8 * 1024 * 1024
ALLOWED_IMAGE_TYPES = {"image/jpeg": ".jpg", "image/png": ".png", "image/webp": ".webp"}


class ConversationCreate(BaseModel):
    participant_ids: list[int] = Field(min_length=1, max_length=99)
    name: str | None = Field(default=None, max_length=80)


class ConversationRename(BaseModel):
    name: str = Field(min_length=1, max_length=80)


class MessageCreate(BaseModel):
    body: str = Field(min_length=1, max_length=10000)
    client_message_id: str | None = Field(default=None, max_length=80)
    attachment_id: str | None = Field(default=None, max_length=32)


def init_chat_db() -> None:
    with connect() as con:
        con.execute("""
            CREATE TABLE IF NOT EXISTS conversations (
                id INTEGER PRIMARY KEY AUTOINCREMENT,
                created_at INTEGER NOT NULL
            )
        """)
        columns = {row["name"] for row in con.execute("PRAGMA table_info(conversations)").fetchall()}
        if "name" not in columns:
            con.execute("ALTER TABLE conversations ADD COLUMN name TEXT")

        con.execute("""
            CREATE TABLE IF NOT EXISTS conversation_members (
                conversation_id INTEGER NOT NULL REFERENCES conversations(id) ON DELETE CASCADE,
                user_id INTEGER NOT NULL REFERENCES users(id) ON DELETE CASCADE,
                joined_at INTEGER NOT NULL,
                PRIMARY KEY (conversation_id, user_id)
            )
        """)
        con.execute("""
            CREATE TABLE IF NOT EXISTS chat_messages (
                id INTEGER PRIMARY KEY AUTOINCREMENT,
                conversation_id INTEGER NOT NULL REFERENCES conversations(id) ON DELETE CASCADE,
                sender_id INTEGER NOT NULL REFERENCES users(id),
                body TEXT NOT NULL,
                client_message_id TEXT,
                created_at INTEGER NOT NULL,
                UNIQUE(sender_id, client_message_id)
            )
        """)
        con.execute("CREATE INDEX IF NOT EXISTS idx_chat_messages_conversation ON chat_messages(conversation_id, id)")
        con.execute("CREATE INDEX IF NOT EXISTS idx_conversation_members_user ON conversation_members(user_id)")
        con.execute("""
            CREATE TABLE IF NOT EXISTS chat_attachments (
                id TEXT PRIMARY KEY,
                conversation_id INTEGER NOT NULL REFERENCES conversations(id) ON DELETE CASCADE,
                uploader_id INTEGER NOT NULL REFERENCES users(id),
                original_name TEXT NOT NULL,
                content_type TEXT NOT NULL,
                file_path TEXT NOT NULL,
                size_bytes INTEGER NOT NULL,
                created_at INTEGER NOT NULL
            )
        """)
        message_columns = {row["name"] for row in con.execute("PRAGMA table_info(chat_messages)").fetchall()}
        if "attachment_id" not in message_columns:
            con.execute("ALTER TABLE chat_messages ADD COLUMN attachment_id TEXT REFERENCES chat_attachments(id)")


def require_member(con, conversation_id: int, user_id: int) -> None:
    row = con.execute(
        "SELECT 1 FROM conversation_members WHERE conversation_id = ? AND user_id = ?",
        (conversation_id, user_id),
    ).fetchone()
    if row is None:
        raise HTTPException(status_code=404, detail="Conversation not found.")


init_chat_db()


@router.post("/conversations", status_code=201)
def create_conversation(
    data: ConversationCreate,
    user: Annotated[UserPublic, Depends(current_user)],
):
    member_ids = list(dict.fromkeys([user.id, *data.participant_ids]))
    if len(member_ids) < 2:
        raise HTTPException(status_code=422, detail="At least one other participant is required.")
    with connect() as con:
        placeholders = ",".join("?" for _ in member_ids)
        rows = con.execute(
            f"SELECT id FROM users WHERE id IN ({placeholders})", member_ids
        ).fetchall()
        if len(rows) != len(member_ids):
            raise HTTPException(status_code=404, detail="One or more users were not found.")
        if len(member_ids) == 2:
            existing = con.execute(
                """
                SELECT c.id, c.created_at, c.name
                FROM conversations c
                JOIN conversation_members cm ON cm.conversation_id = c.id
                GROUP BY c.id
                HAVING COUNT(*) = 2
                   AND SUM(CASE WHEN cm.user_id IN (?, ?) THEN 1 ELSE 0 END) = 2
                ORDER BY c.id
                LIMIT 1
                """,
                (member_ids[0], member_ids[1]),
            ).fetchone()
            if existing is not None:
                return {
                    "id": existing["id"],
                    "member_ids": member_ids,
                    "created_at": existing["created_at"],
                    "name": existing["name"],
                }
        now = int(time.time())
        group_name = (data.name or "").strip() or None
        if len(member_ids) == 2:
            group_name = None
        cursor = con.execute("INSERT INTO conversations(created_at, name) VALUES (?, ?)", (now, group_name))
        conversation_id = cursor.lastrowid
        con.executemany(
            "INSERT INTO conversation_members(conversation_id, user_id, joined_at) VALUES (?, ?, ?)",
            [(conversation_id, member_id, now) for member_id in member_ids],
        )
    return {"id": conversation_id, "member_ids": member_ids, "name": group_name, "created_at": now}


@router.patch("/conversations/{conversation_id}")
def rename_conversation(
    conversation_id: int,
    data: ConversationRename,
    user: Annotated[UserPublic, Depends(current_user)],
):
    name = data.name.strip()
    if not name:
        raise HTTPException(status_code=422, detail="Group name cannot be blank.")
    with connect() as con:
        require_member(con, conversation_id, user.id)
        member_count = con.execute(
            "SELECT COUNT(*) FROM conversation_members WHERE conversation_id = ?",
            (conversation_id,),
        ).fetchone()[0]
        if member_count < 3:
            raise HTTPException(status_code=400, detail="Only group conversations can be renamed.")
        con.execute("UPDATE conversations SET name = ? WHERE id = ?", (name, conversation_id))
    return {"id": conversation_id, "name": name}


@router.get("/conversations")
def list_conversations(user: Annotated[UserPublic, Depends(current_user)]):
    with connect() as con:
        rows = con.execute("""
            SELECT c.id, c.created_at, c.name,
                   (SELECT COUNT(*) FROM conversation_members cm WHERE cm.conversation_id = c.id) AS member_count,
                   (SELECT body FROM chat_messages m WHERE m.conversation_id = c.id ORDER BY m.id DESC LIMIT 1) AS last_message,
                   (SELECT created_at FROM chat_messages m WHERE m.conversation_id = c.id ORDER BY m.id DESC LIMIT 1) AS last_message_at,
                   (SELECT group_concat(COALESCE(NULLIF(trim(u.display_name), ''), 'کاربر کوروش'), '، ')
                    FROM conversation_members cm
                    JOIN users u ON u.id = cm.user_id
                    WHERE cm.conversation_id = c.id AND cm.user_id != ?) AS member_names
            FROM conversations c
            JOIN conversation_members mine ON mine.conversation_id = c.id
            WHERE mine.user_id = ?
            ORDER BY COALESCE(last_message_at, c.created_at) DESC, c.id DESC
        """, (user.id, user.id)).fetchall()
    return {"items": [dict(row) for row in rows]}


@router.post("/conversations/{conversation_id}/attachments", status_code=201)
async def upload_attachment(
    conversation_id: int,
    request: Request,
    user: Annotated[UserPublic, Depends(current_user)],
    file: UploadFile = File(...),
):
    enforce_rate_limit(request, "chat-upload", 10, 10 * 60, identity=f"user:{user.id}")
    content_type = (file.content_type or "").lower()
    if content_type not in ALLOWED_IMAGE_TYPES:
        raise HTTPException(status_code=415, detail="Only JPEG, PNG and WebP images are supported.")
    with connect() as con:
        require_member(con, conversation_id, user.id)
    data = await file.read(MAX_ATTACHMENT_BYTES + 1)
    if not data:
        raise HTTPException(status_code=400, detail="Uploaded image is empty.")
    if len(data) > MAX_ATTACHMENT_BYTES:
        raise HTTPException(status_code=413, detail="Image must be 8 MB or smaller.")
    signatures = {
        "image/jpeg": data.startswith(b"\xff\xd8\xff"),
        "image/png": data.startswith(b"\x89PNG\r\n\x1a\n"),
        "image/webp": len(data) >= 12 and data[:4] == b"RIFF" and data[8:12] == b"WEBP",
    }
    if not signatures.get(content_type, False):
        raise HTTPException(status_code=415, detail="Image content does not match its file type.")
    attachment_id = uuid.uuid4().hex
    suffix = ALLOWED_IMAGE_TYPES[content_type]
    UPLOAD_DIR.mkdir(parents=True, exist_ok=True)
    destination = UPLOAD_DIR / f"{attachment_id}{suffix}"
    destination.write_bytes(data)
    original_name = Path(file.filename or "image").name[:255]
    now = int(time.time())
    try:
        with connect() as con:
            con.execute(
                """INSERT INTO chat_attachments
                   (id, conversation_id, uploader_id, original_name, content_type, file_path, size_bytes, created_at)
                   VALUES (?, ?, ?, ?, ?, ?, ?, ?)""",
                (attachment_id, conversation_id, user.id, original_name, content_type,
                 str(destination), len(data), now),
            )
    except Exception:
        destination.unlink(missing_ok=True)
        raise
    return {"id": attachment_id, "conversation_id": conversation_id,
            "original_name": original_name, "content_type": content_type,
            "size_bytes": len(data), "created_at": now}


@router.get("/attachments/{attachment_id}")
def get_attachment(
    attachment_id: str,
    user: Annotated[UserPublic, Depends(current_user)],
):
    with connect() as con:
        row = con.execute(
            """SELECT a.file_path, a.content_type, a.original_name
               FROM chat_attachments a
               JOIN conversation_members m ON m.conversation_id = a.conversation_id
               WHERE a.id = ? AND m.user_id = ?""",
            (attachment_id, user.id),
        ).fetchone()
    if row is None:
        raise HTTPException(status_code=404, detail="Attachment not found.")
    path = Path(row["file_path"])
    if not path.is_file():
        raise HTTPException(status_code=404, detail="Attachment file is unavailable.")
    return FileResponse(path, media_type=row["content_type"],
                        filename=row["original_name"], content_disposition_type="inline")


@router.get("/conversations/{conversation_id}/messages")
def list_messages(
    conversation_id: int,
    user: Annotated[UserPublic, Depends(current_user)],
    limit: int = Query(default=50, ge=1, le=100),
    before_id: int | None = Query(default=None, gt=0),
):
    with connect() as con:
        require_member(con, conversation_id, user.id)
        if before_id is None:
            rows = con.execute("""
                SELECT id, conversation_id, sender_id, body, client_message_id, created_at, attachment_id
                FROM chat_messages WHERE conversation_id = ?
                ORDER BY id DESC LIMIT ?
            """, (conversation_id, limit)).fetchall()
        else:
            rows = con.execute("""
                SELECT id, conversation_id, sender_id, body, client_message_id, created_at, attachment_id
                FROM chat_messages WHERE conversation_id = ? AND id < ?
                ORDER BY id DESC LIMIT ?
            """, (conversation_id, before_id, limit)).fetchall()
    return {"items": [dict(row) for row in reversed(rows)]}


@router.post("/conversations/{conversation_id}/messages", status_code=201)
def send_message(
    conversation_id: int,
    data: MessageCreate,
    request: Request,
    user: Annotated[UserPublic, Depends(current_user)],
):
    enforce_rate_limit(request, "chat-send", 30, 60, identity=f"user:{user.id}")
    body = data.body.strip()
    if not body:
        raise HTTPException(status_code=422, detail="Message cannot be blank.")
    with connect() as con:
        require_member(con, conversation_id, user.id)
        if data.attachment_id:
            attachment = con.execute(
                "SELECT conversation_id FROM chat_attachments WHERE id = ?",
                (data.attachment_id,),
            ).fetchone()
            if attachment is None or attachment["conversation_id"] != conversation_id:
                raise HTTPException(status_code=404, detail="Attachment not found in this conversation.")
        if data.client_message_id:
            existing = con.execute("""
                SELECT id, conversation_id, sender_id, body, client_message_id, created_at, attachment_id
                FROM chat_messages WHERE sender_id = ? AND client_message_id = ?
            """, (user.id, data.client_message_id)).fetchone()
            if existing is not None:
                if existing["conversation_id"] != conversation_id or existing["body"] != body or existing["attachment_id"] != data.attachment_id:
                    raise HTTPException(status_code=409, detail="Client message ID was already used.")
                return dict(existing)
        now = int(time.time())
        cursor = con.execute("""
            INSERT INTO chat_messages(conversation_id, sender_id, body, client_message_id, created_at, attachment_id)
            VALUES (?, ?, ?, ?, ?, ?)
        """, (conversation_id, user.id, body, data.client_message_id, now, data.attachment_id))
        row = con.execute("""
            SELECT id, conversation_id, sender_id, body, client_message_id, created_at, attachment_id
            FROM chat_messages WHERE id = ?
        """, (cursor.lastrowid,)).fetchone()
    return dict(row)



@router.get("/users/search")
def search_users(
    user: Annotated[UserPublic, Depends(current_user)],
    q: str = Query(min_length=2, max_length=50),
    limit: int = Query(default=20, ge=1, le=50),
):
    """Find discoverable users by public display-name prefix.

    Email addresses are deliberately not returned or searched, to avoid
    exposing private account identifiers through the discovery endpoint.
    """
    query = q.strip().casefold()
    if len(query) < 2:
        raise HTTPException(status_code=422, detail="Search query must contain at least two characters.")
    with connect() as con:
        rows = con.execute(
            """
            SELECT id, display_name
            FROM users
            WHERE id != ?
              AND display_name IS NOT NULL
              AND length(trim(display_name)) > 0
              AND substr(lower(display_name), 1, length(?)) = lower(?)
            ORDER BY lower(display_name), id
            LIMIT ?
            """,
            (user.id, query, query, limit),
        ).fetchall()
    return {"items": [dict(row) for row in rows]}


@router.websocket("/ws/{conversation_id}")
async def conversation_socket(websocket: WebSocket, conversation_id: int):
    """Authenticated low-frequency WebSocket delivery for an open conversation.

    The bearer token is sent in the first WebSocket frame, never in the URL.
    A short database poll keeps this single-process implementation compatible
    with SQLite; clients retain REST refresh as a recovery path.
    """
    global _ACTIVE_WEBSOCKETS
    await websocket.accept()
    reserved_user_id: int | None = None
    try:
        auth_frame = await asyncio.wait_for(websocket.receive_json(), timeout=10)
        if not isinstance(auth_frame, dict) or auth_frame.get("type") != "auth":
            await websocket.close(code=4401)
            return
        token = auth_frame.get("token")
        if not isinstance(token, str) or not token:
            await websocket.close(code=4401)
            return
        try:
            user = user_from_token(token)
        except HTTPException:
            await websocket.close(code=4401)
            return
        with connect() as con:
            try:
                require_member(con, conversation_id, user.id)
            except HTTPException:
                await websocket.close(code=4404)
                return
            latest = con.execute(
                "SELECT COALESCE(MAX(id), 0) FROM chat_messages WHERE conversation_id = ?",
                (conversation_id,),
            ).fetchone()[0]
        async with _WEBSOCKET_LOCK:
            if _ACTIVE_WEBSOCKETS >= MAX_ACTIVE_WEBSOCKETS or _USER_WEBSOCKETS.get(user.id, 0) >= MAX_USER_WEBSOCKETS:
                await websocket.close(code=4429)
                return
            _ACTIVE_WEBSOCKETS += 1
            _USER_WEBSOCKETS[user.id] = _USER_WEBSOCKETS.get(user.id, 0) + 1
            reserved_user_id = user.id
        last_id = auth_frame.get("after_id", latest)
        if not isinstance(last_id, int) or last_id < 0:
            last_id = latest
        await websocket.send_json({"type": "ready", "last_message_id": last_id})
        while True:
            with connect() as con:
                rows = con.execute(
                    """SELECT id, conversation_id, sender_id, body, client_message_id, created_at, attachment_id
                       FROM chat_messages
                       WHERE conversation_id = ? AND id > ?
                       ORDER BY id ASC LIMIT 100""",
                    (conversation_id, last_id),
                ).fetchall()
            for row in rows:
                payload = dict(row)
                await websocket.send_json({"type": "message", "message": payload})
                last_id = payload["id"]
            await asyncio.sleep(2)
    except asyncio.TimeoutError:
        await websocket.close(code=4408)
    except WebSocketDisconnect:
        return
    finally:
        if reserved_user_id is not None:
            async with _WEBSOCKET_LOCK:
                _ACTIVE_WEBSOCKETS = max(0, _ACTIVE_WEBSOCKETS - 1)
                remaining = _USER_WEBSOCKETS.get(reserved_user_id, 1) - 1
                if remaining > 0:
                    _USER_WEBSOCKETS[reserved_user_id] = remaining
                else:
                    _USER_WEBSOCKETS.pop(reserved_user_id, None)
