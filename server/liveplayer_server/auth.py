"""Minimal API key authentication via the X-Api-Key header."""

from __future__ import annotations

import secrets

from fastapi import HTTPException, Request, Security, status
from fastapi.security import APIKeyHeader

_api_key_header = APIKeyHeader(name="X-Api-Key", auto_error=False)


def require_api_key(
    request: Request, api_key: str | None = Security(_api_key_header)
) -> None:
    expected: str = request.app.state.settings.api_key
    if not api_key or not secrets.compare_digest(
        api_key.encode("utf-8"), expected.encode("utf-8")
    ):
        raise HTTPException(
            status_code=status.HTTP_401_UNAUTHORIZED,
            detail="Invalid or missing X-Api-Key",
        )
