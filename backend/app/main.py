from fastapi import FastAPI
from fastapi.middleware.cors import CORSMiddleware

app = FastAPI(
    title="KOUROSH API",
    description="Backend API for the Kourosh super app.",
    version="0.1.0",
)

# Development-friendly CORS. Restrict allowed origins before production deployment.
app.add_middleware(
    CORSMiddleware,
    allow_origins=["*"],
    allow_credentials=False,
    allow_methods=["GET", "POST", "PUT", "PATCH", "DELETE", "OPTIONS"],
    allow_headers=["*"],
)


@app.get("/", tags=["system"])
async def root():
    return {"name": "KOUROSH API", "version": "0.1.0", "status": "running"}


@app.get("/health", tags=["system"])
async def health():
    return {"status": "ok"}
