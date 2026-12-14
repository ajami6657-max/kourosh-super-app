"""Small per-process rate limiter for sensitive API actions.

This is a defense-in-depth guard for a single application process. Production
multi-worker deployments should enforce equivalent limits at the gateway or
with a shared store such as Redis.
"""
import threading
import time

from fastapi import HTTPException, Request

_BUCKETS: dict[tuple[str, str], list[float]] = {}
_LOCK = threading.Lock()


def enforce_rate_limit(
    request: Request,
    bucket: str,
    limit: int,
    window_seconds: int,
    *,
    identity: str | None = None,
) -> None:
    """Reject requests exceeding a sliding-window limit with HTTP 429."""
    if limit < 1 or window_seconds < 1:
        raise ValueError("Rate-limit values must be positive.")
    host = request.client.host if request.client else "unknown"
    key = (bucket, identity or host)
    now = time.monotonic()
    cutoff = now - window_seconds
    with _LOCK:
        recent = [stamp for stamp in _BUCKETS.get(key, []) if stamp > cutoff]
        if len(recent) >= limit:
            retry_after = max(1, int(recent[0] + window_seconds - now + 0.999))
            _BUCKETS[key] = recent
            raise HTTPException(
                status_code=429,
                detail="Too many requests. Please try again later.",
                headers={"Retry-After": str(retry_after)},
            )
        recent.append(now)
        _BUCKETS[key] = recent
        if len(_BUCKETS) > 10_000:
            _BUCKETS.update({
                item_key: [stamp for stamp in stamps if stamp > cutoff]
                for item_key, stamps in list(_BUCKETS.items())
                if any(stamp > cutoff for stamp in stamps)
            })
