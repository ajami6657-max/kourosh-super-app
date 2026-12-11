# Kourosh Backend

Initial FastAPI service.

## Run locally

```bash
cd backend
python -m venv .venv
source .venv/bin/activate
pip install -r requirements.txt
uvicorn app.main:app --reload
```

- API root: http://127.0.0.1:8000/
- Health: http://127.0.0.1:8000/health
- OpenAPI docs: http://127.0.0.1:8000/docs

CORS is permissive for development only. Configure explicit trusted origins before production.
