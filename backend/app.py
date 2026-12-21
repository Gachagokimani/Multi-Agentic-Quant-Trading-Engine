

# QUANT_RUNTIME_TOKEN_V1
import os as _quant_os
import secrets as _quant_secrets
import tempfile as _quant_tempfile

def _quant_initialize_operator_token():
    if not _quant_os.environ.get("KUBERNETES_SERVICE_HOST"):
        return

    token = _quant_secrets.token_urlsafe(32)
    directory = "/tmp/quant-operator"

    _quant_os.makedirs(directory, mode=0o700, exist_ok=True)
    _quant_os.chmod(directory, 0o700)

    fd, temporary = _quant_tempfile.mkstemp(dir=directory)

    try:
        with _quant_os.fdopen(fd, "w") as stream:
            stream.write(token)
            stream.flush()
            _quant_os.fsync(stream.fileno())

        _quant_os.chmod(temporary, 0o600)
        _quant_os.replace(temporary, directory + "/token")
        _quant_os.environ["QUANT_TOKEN"] = token

    finally:
        if _quant_os.path.exists(temporary):
            _quant_os.unlink(temporary)

_quant_initialize_operator_token()
# END_QUANT_RUNTIME_TOKEN_V1


import os
import secrets

from decimal import InvalidOperation
from pathlib import Path
from fastapi import FastAPI, HTTPException, Header, Depends
from fastapi.responses import FileResponse
from pydantic import BaseModel
from typing import Literal

import engine

app = FastAPI(
    title="Multi-Agentic Quant Trading Engine - Paper Lab",
    docs_url=None,
    redoc_url=None,
    openapi_url=None
)

engine.init()


def auth(authorization: str = Header(default="")):
    token = os.environ.get("QUANT_TOKEN", "")

    if not token or not secrets.compare_digest(
        authorization, "Bearer " + token
    ):
        raise HTTPException(401, "Operator token required")


class Policy(BaseModel):
    mode: Literal["observation", "approval", "autonomous"]
    cap: str
    paused: bool


class Proposal(BaseModel):
    portfolio: str
    symbol: str
    qty: str
    scenario: Literal["normal", "stale"] = "normal"
    model: Literal["trend-v1", "challenger-v1"] = "trend-v1"
    key: str


class Decision(BaseModel):
    allow: bool


def safe(f, *args):
    try:
        return f(*args)
    except (ValueError, InvalidOperation) as e:
        raise HTTPException(400, str(e))


@app.get("/health")
def health():
    return {
        "status": "ok",
        "mode": "paper-only"
    }


@app.get("/")
def ui():
    return FileResponse(
        Path(os.environ.get("QUANT_UI", "/ui")) / "index.html"
    )


@app.get("/api/state", dependencies=[Depends(auth)])
def state():
    return engine.state()


@app.put("/api/policy/{pid}", dependencies=[Depends(auth)])
def configure(pid: str, p: Policy):
    return safe(
        engine.configure,
        pid, p.mode, p.cap, p.paused
    )


@app.post("/api/propose", dependencies=[Depends(auth)])
def propose(p: Proposal):

    if not 1 <= len(p.key) <= 128:
        raise HTTPException(400, "Invalid idempotency key")

    return safe(
        engine.propose,
        p.portfolio,
        p.symbol,
        p.qty,
        p.scenario,
        p.model,
        p.key
    )


@app.post("/api/decide/{key}", dependencies=[Depends(auth)])
def decide(key: str, p: Decision):
    return safe(engine.decide, key, p.allow)


from observatory import register as register_observatory
register_observatory(app, auth)
