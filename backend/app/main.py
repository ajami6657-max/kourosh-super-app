import os

from fastapi import FastAPI
from fastapi.middleware.cors import CORSMiddleware

from app.auth import router as auth_router
from app.chat import router as chat_router


def configured_cors_origins() -> list[str]:
    """Read an explicit comma-separated allowlist; empty means no browser origins."""
    raw = os.getenv("KOUROSH_CORS_ORIGINS", "")
    return sorted({origin.strip().rstrip("/") for origin in raw.split(",") if origin.strip()})


app = FastAPI(
    title="KOUROSH API",
    description="Backend API for the Kourosh super app.",
    version="0.3.0",
)

# Native Android clients are not governed by browser CORS. Browser clients must
# be explicitly allowlisted through KOUROSH_CORS_ORIGINS.
app.add_middleware(
    CORSMiddleware,
    allow_origins=configured_cors_origins(),
    allow_credentials=False,
    allow_methods=["GET", "POST", "PUT", "PATCH", "DELETE", "OPTIONS"],
    allow_headers=["Authorization", "Content-Type"],
)

app.include_router(auth_router)
app.include_router(chat_router)


@app.get("/", tags=["system"])
async def root():
    return {"name": "KOUROSH API", "version": "0.3.0", "status": "running"}


@app.get("/health", tags=["system"])
async def health():
    return {"status": "ok"}
