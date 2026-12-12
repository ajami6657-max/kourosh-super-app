"""Persistent, authenticated one-to-one and group messaging for Kourosh.

This first slice stores text messages only. Media, realtime delivery and E2E
encryption are deliberately not advertised as implemented yet.
"""
import time
from typing import Annotated

from fastapi import APIRouter, Depends, HTTPException, Query
from pydantic import BaseModel, Field

from app.auth import UserPublic, connect, current_user

router = APIRouter(prefix="/chat", tags=["messaging"])


class ConversationCreate(BaseModel):
    participant_ids: list[int] = Field(min_length=1, max_length=99)
    name: str | None = Field(default=None, max_length=80)


class ConversationRename(BaseModel):
    name: str = Field(min_length=1, max_length=80)


class MessageCreate(BaseModel):
    body: str = Field(min_length=1, max_length=10000)
    client_message_id: str | None = Field(default=None, max_length=80)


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
                SELECT id, conversation_id, sender_id, body, created_at
                FROM chat_messages WHERE conversation_id = ?
                ORDER BY id DESC LIMIT ?
            """, (conversation_id, limit)).fetchall()
        else:
            rows = con.execute("""
                SELECT id, conversation_id, sender_id, body, created_at
                FROM chat_messages WHERE conversation_id = ? AND id < ?
                ORDER BY id DESC LIMIT ?
            """, (conversation_id, before_id, limit)).fetchall()
    return {"items": [dict(row) for row in reversed(rows)]}


@router.post("/conversations/{conversation_id}/messages", status_code=201)
def send_message(
    conversation_id: int,
    data: MessageCreate,
    user: Annotated[UserPublic, Depends(current_user)],
):
    body = data.body.strip()
    if not body:
        raise HTTPException(status_code=422, detail="Message cannot be blank.")
    with connect() as con:
        require_member(con, conversation_id, user.id)
        if data.client_message_id:
            existing = con.execute("""
                SELECT id, conversation_id, sender_id, body, created_at
                FROM chat_messages WHERE sender_id = ? AND client_message_id = ?
            """, (user.id, data.client_message_id)).fetchone()
            if existing is not None:
                if existing["conversation_id"] != conversation_id or existing["body"] != body:
                    raise HTTPException(status_code=409, detail="Client message ID was already used.")
                return dict(existing)
        now = int(time.time())
        cursor = con.execute("""
            INSERT INTO chat_messages(conversation_id, sender_id, body, client_message_id, created_at)
            VALUES (?, ?, ?, ?, ?)
        """, (conversation_id, user.id, body, data.client_message_id, now))
        row = con.execute("""
            SELECT id, conversation_id, sender_id, body, created_at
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
