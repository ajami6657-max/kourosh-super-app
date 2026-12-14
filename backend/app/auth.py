"""Minimal persistent account authentication for Kourosh.

Uses SQLite, PBKDF2-HMAC password hashing and signed bearer tokens.
Set JWT_SECRET_KEY to a long random secret before deployment.
"""
import base64
import hashlib
import hmac
import json
import os
import re
import secrets
import sqlite3
import time
from pathlib import Path
from typing import Annotated

from fastapi import APIRouter, Depends, HTTPException, Request, status
from fastapi.security import HTTPAuthorizationCredentials, HTTPBearer
from pydantic import BaseModel, Field, HttpUrl

from app.rate_limit import enforce_rate_limit

router = APIRouter(prefix="/auth", tags=["authentication"])
bearer = HTTPBearer(auto_error=False)
TOKEN_TTL_SECONDS = 60 * 60 * 24 * 7
PBKDF2_ITERATIONS = 310_000


class Credentials(BaseModel):
    email: str = Field(min_length=5, max_length=254)
    password: str = Field(min_length=8, max_length=128)


class UserPublic(BaseModel):
    id: int
    email: str
    created_at: int
    display_name: str | None = None
    avatar_url: str | None = None


class ProfileUpdate(BaseModel):
    display_name: str | None = Field(default=None, min_length=1, max_length=50)
    avatar_url: HttpUrl | None = None


def database_path() -> Path:
    return Path(os.getenv("KOUROSH_DB_PATH", "./data/kourosh.db"))


def connect() -> sqlite3.Connection:
    path = database_path()
    path.parent.mkdir(parents=True, exist_ok=True)
    con = sqlite3.connect(path)
    con.row_factory = sqlite3.Row
    return con


def init_db() -> None:
    with connect() as con:
        con.execute("""
            CREATE TABLE IF NOT EXISTS users (
                id INTEGER PRIMARY KEY AUTOINCREMENT,
                email TEXT NOT NULL UNIQUE COLLATE NOCASE,
                password_hash TEXT NOT NULL,
                password_salt TEXT NOT NULL,
                created_at INTEGER NOT NULL,
                display_name TEXT,
                avatar_url TEXT
            )
        """)
        columns = {row["name"] for row in con.execute("PRAGMA table_info(users)")}
        if "display_name" not in columns:
            con.execute("ALTER TABLE users ADD COLUMN display_name TEXT")
        if "avatar_url" not in columns:
            con.execute("ALTER TABLE users ADD COLUMN avatar_url TEXT")


def password_digest(password: str, salt: bytes) -> str:
    return hashlib.pbkdf2_hmac(
        "sha256", password.encode("utf-8"), salt, PBKDF2_ITERATIONS
    ).hex()


def b64encode(raw: bytes) -> str:
    return base64.urlsafe_b64encode(raw).rstrip(b"=").decode("ascii")


def b64decode(value: str) -> bytes:
    return base64.urlsafe_b64decode(value + "=" * (-len(value) % 4))


def token_secret() -> bytes:
    secret = os.getenv("KOUROSH_JWT_SECRET", "")
    if len(secret) < 32:
        raise HTTPException(
            status_code=503,
            detail="Server authentication secret is not configured securely.",
        )
    return secret.encode("utf-8")


def create_token(user_id: int) -> str:
    header = b64encode(b'{"alg":"HS256","typ":"JWT"}')
    payload = b64encode(json.dumps({
        "sub": str(user_id),
        "iat": int(time.time()),
        "exp": int(time.time()) + TOKEN_TTL_SECONDS,
    }, separators=(",", ":")).encode("utf-8"))
    body = f"{header}.{payload}"
    signature = hmac.new(token_secret(), body.encode("ascii"), hashlib.sha256).digest()
    return f"{body}.{b64encode(signature)}"


def user_from_token(token: str) -> UserPublic:
    """Validate a bearer token without depending on an HTTP request object."""
    unauthorized = HTTPException(
        status_code=status.HTTP_401_UNAUTHORIZED,
        detail="Invalid or expired access token.",
        headers={"WWW-Authenticate": "Bearer"},
    )
    try:
        header, payload, signature = token.split(".")
        body = f"{header}.{payload}"
        expected = hmac.new(token_secret(), body.encode("ascii"), hashlib.sha256).digest()
        if not hmac.compare_digest(expected, b64decode(signature)):
            raise unauthorized
        claims = json.loads(b64decode(payload))
        if int(claims["exp"]) <= int(time.time()):
            raise unauthorized
        user_id = int(claims["sub"])
    except HTTPException:
        raise
    except Exception:
        raise unauthorized

    with connect() as con:
        row = con.execute(
            "SELECT id, email, created_at, display_name, avatar_url FROM users WHERE id = ?", (user_id,)
        ).fetchone()
    if row is None:
        raise unauthorized
    return UserPublic(**dict(row))


def current_user(
    credentials: Annotated[HTTPAuthorizationCredentials | None, Depends(bearer)]
) -> UserPublic:
    if credentials is None or credentials.scheme.lower() != "bearer":
        raise HTTPException(
            status_code=status.HTTP_401_UNAUTHORIZED,
            detail="Invalid or expired access token.",
            headers={"WWW-Authenticate": "Bearer"},
        )
    return user_from_token(credentials.credentials)


@router.post("/register", response_model=UserPublic, status_code=201)
def register(data: Credentials, request: Request):
    enforce_rate_limit(request, "auth-register", 5, 60 * 60)
    email = data.email.strip().lower()
    if not re.fullmatch(r"[^\s@]+@[^\s@]+\.[^\s@]+", email):
        raise HTTPException(status_code=422, detail="A valid email address is required.")
    salt = secrets.token_bytes(16)
    digest = password_digest(data.password, salt)
    try:
        with connect() as con:
            cursor = con.execute(
                "INSERT INTO users(email, password_hash, password_salt, created_at) "
                "VALUES (?, ?, ?, ?)",
                (email, digest, salt.hex(), int(time.time())),
            )
            user_id = cursor.lastrowid
    except sqlite3.IntegrityError:
        raise HTTPException(status_code=409, detail="An account with this email already exists.")
    return UserPublic(id=user_id, email=email, created_at=int(time.time()), display_name=None, avatar_url=None)


@router.post("/login")
def login(data: Credentials, request: Request):
    enforce_rate_limit(request, "auth-login", 10, 15 * 60)
    email = data.email.strip().lower()
    with connect() as con:
        row = con.execute(
            "SELECT id, password_hash, password_salt FROM users WHERE email = ?",
            (email,),
        ).fetchone()
    if row is None:
        raise HTTPException(status_code=401, detail="Email or password is incorrect.")
    actual = password_digest(data.password, bytes.fromhex(row["password_salt"]))
    if not hmac.compare_digest(actual, row["password_hash"]):
        raise HTTPException(status_code=401, detail="Email or password is incorrect.")
    return {"access_token": create_token(row["id"]), "token_type": "bearer",
            "expires_in": TOKEN_TTL_SECONDS}


@router.get("/me", response_model=UserPublic)
def me(user: Annotated[UserPublic, Depends(current_user)]):
    return user


@router.patch("/me", response_model=UserPublic)
def update_me(
    data: ProfileUpdate,
    user: Annotated[UserPublic, Depends(current_user)],
):
    changes = data.model_dump(exclude_unset=True)
    if not changes:
        return user
    if "display_name" in changes and changes["display_name"] is not None:
        changes["display_name"] = changes["display_name"].strip()
        if not changes["display_name"]:
            raise HTTPException(status_code=422, detail="Display name cannot be blank.")
    if "avatar_url" in changes and changes["avatar_url"] is not None:
        changes["avatar_url"] = str(changes["avatar_url"])
    assignments = ", ".join(f"{key} = ?" for key in changes)
    values = list(changes.values()) + [user.id]
    with connect() as con:
        con.execute(f"UPDATE users SET {assignments} WHERE id = ?", values)
        row = con.execute(
            "SELECT id, email, created_at, display_name, avatar_url FROM users WHERE id = ?",
            (user.id,),
        ).fetchone()
    return UserPublic(**dict(row))


init_db()
