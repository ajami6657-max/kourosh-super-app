# Kourosh Backend

FastAPI backend with persistent account registration and login.

## Run locally

```bash
cd backend
python -m venv .venv
source .venv/bin/activate
pip install -r requirements.txt
export KOUROSH_JWT_SECRET="$(python -c 'import secrets; print(secrets.token_urlsafe(48))')"
# Optional: comma-separated exact browser origins, e.g. https://app.example.com
export KOUROSH_CORS_ORIGINS="https://app.example.com"
uvicorn app.main:app --reload
```

- API root: http://127.0.0.1:8000/
- Health: http://127.0.0.1:8000/health
- OpenAPI docs: http://127.0.0.1:8000/docs
- Register: POST /auth/register
- Login: POST /auth/login
- Current account: GET /auth/me (Bearer token)
- Update profile: PATCH /auth/me (Bearer token; `display_name` and optional HTTPS/HTTP `avatar_url`)
- Conversations: GET/POST /chat/conversations (Bearer token)
- Message history and sending: GET/POST /chat/conversations/{id}/messages (Bearer token)
- Realtime conversation stream: WS /chat/ws/{id}; after connecting, send a JSON
  frame containing `{"type":"auth","token":"<access-token>","after_id":0}`.
  The server validates the token and conversation membership before sending
  `ready` and `message` events. The token is sent in the first frame, not the URL.

SQLite data is stored at `./data/kourosh.db` by default. Set
`KOUROSH_DB_PATH` to change it. For Docker Compose, persistent storage is
provided by the `kourosh_data` volume.

## Security notes

- Passwords are stored as PBKDF2-HMAC-SHA256 hashes with random per-user salts.
- Access tokens are HMAC-SHA256 signed and expire after seven days.
- Set `KOUROSH_JWT_SECRET` to a unique random value of at least 32 characters.
- Browser origins are denied by default. Set `KOUROSH_CORS_ORIGINS` to a comma-separated
  allowlist of exact trusted origins when a browser frontend is deployed. Native Android
  clients do not require browser CORS.
- Basic in-process rate limits currently protect registration (5/hour per client IP),
  login (10/15 minutes per client IP), and message sending (30/minute per account).
  These counters reset on restart and are not shared across workers; enforce equivalent
  limits at the production gateway or with a shared store such as Redis.
- Configure HTTPS, email verification, password reset and production database backups
  before public launch.
- WebSocket delivery currently checks SQLite for new messages every two seconds per open
  connection. It is an initial single-process implementation, not a distributed push
  service; use a shared event broker and connection limits before horizontal scaling.
- This is an initial account foundation, not a production security audit.
