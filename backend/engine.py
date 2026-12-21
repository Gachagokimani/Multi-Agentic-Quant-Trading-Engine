"""Deterministic fixture-driven paper engine.

No external broker or LLM connectivity.
"""

import json
import sqlite3
import uuid
import threading
import os

from decimal import Decimal as D
from datetime import datetime, timezone
from contextlib import contextmanager
from pathlib import Path


DB = os.environ.get("QUANT_DB", "/data/quant.db")
LOCK = threading.RLock()

FIXTURES = {
    "DEMO:EQ": {
        "asset": "equity",
        "underlying": "DEMO_EQ",
        "prices": ["99", "100", "101", "102", "103"],
        "unit": "share"
    },
    "DEMO:FX": {
        "asset": "fx",
        "underlying": "DEMO_FX",
        "prices": ["1.11", "1.10", "1.09", "1.08", "1.07"],
        "unit": "base_currency_unit"
    }
}

MODELS = {
    "trend-v1": True,
    "challenger-v1": False
}


def now():
    return datetime.now(timezone.utc).isoformat()


def uid():
    return str(uuid.uuid4())


def dec(x):
    return D(str(x))


@contextmanager
def tx():
    with LOCK:

        Path(DB).parent.mkdir(parents=True, exist_ok=True)

        c = sqlite3.connect(DB)
        c.row_factory = sqlite3.Row

        try:
            c.execute("BEGIN IMMEDIATE")
            yield c
            c.commit()
        except Exception:
            c.rollback()
            raise
        finally:
            c.close()


def init():

    with tx() as c:

        c.execute("""
            CREATE TABLE IF NOT EXISTS portfolios(
                id TEXT PRIMARY KEY,
                cash TEXT,
                mode TEXT,
                cap TEXT,
                revision INTEGER,
                paused INTEGER
            )
        """)

        c.execute("""
            CREATE TABLE IF NOT EXISTS positions(
                portfolio TEXT,
                symbol TEXT,
                qty TEXT,
                PRIMARY KEY(portfolio, symbol)
            )
        """)

        c.execute("""
            CREATE TABLE IF NOT EXISTS intents(
                id TEXT PRIMARY KEY,
                body TEXT,
                status TEXT
            )
        """)

        c.execute("""
            CREATE TABLE IF NOT EXISTS audit(
                seq INTEGER PRIMARY KEY AUTOINCREMENT,
                trace TEXT,
                at TEXT,
                stage TEXT,
                body TEXT
            )
        """)

        for name in ("alpha", "beta"):

            c.execute(
                "INSERT OR IGNORE INTO portfolios VALUES(?,?,?,?,?,?)",
                (name, "10000", "approval", "10", 1, 0)
            )


def event(c, trace, stage, body):

    c.execute(
        "INSERT INTO audit(trace,at,stage,body) VALUES(?,?,?,?)",
        (trace, now(), stage, json.dumps(body))
    )


def policy(c, pid):

    p = c.execute(
        "SELECT * FROM portfolios WHERE id=?",
        (pid,)
    ).fetchone()

    if not p:
        raise ValueError("Unknown portfolio")

    return dict(p)


def configure(pid, mode, cap, paused):

    if mode not in ("observation", "approval", "autonomous"):
        raise ValueError("Invalid mode")

    if type(paused) is not bool:
        raise ValueError("Paused must be boolean")

    q = dec(cap)

    if (
        not q.is_finite()
        or q != q.to_integral_value()
        or not 1 <= q <= 100
    ):
        raise ValueError("Cap must be whole units 1..100")

    with tx() as c:

        p = policy(c, pid)
        r = p["revision"] + 1

        c.execute(
            """UPDATE portfolios
               SET mode=?,cap=?,revision=?,paused=?
               WHERE id=?""",
            (mode, str(q), r, int(paused), pid)
        )

        event(c, uid(), "policy", {
            "portfolio": pid,
            "revision": r,
            "mode": mode,
            "cap": str(q),
            "paused": paused
        })

        return policy(c, pid)


def risk(c, i, approved=False):

    p = policy(c, i["portfolio"])
    q = dec(i["qty"])
    price = dec(i["price"])

    if p["paused"] or p["mode"] == "observation":
        return "Portfolio paused or observation-only"

    if p["revision"] != i["revision"]:
        return "Policy revision changed"

    if not (
        (p["mode"] == "approval" and approved)
        or p["mode"] == "autonomous"
    ):
        return "Approval required"

    if i["scenario"] == "stale":
        return "Stale fixture"

    if not MODELS.get(i["model"], False):
        return "Model not QA-approved"

    if i["signal"] != "BUY":
        return "No eligible long signal"

    if (
        q <= 0
        or q != q.to_integral_value()
        or q > dec(p["cap"])
    ):
        return "Quantity outside configured cap"

    row = c.execute(
        """SELECT qty FROM positions
           WHERE portfolio=? AND symbol=?""",
        (i["portfolio"], i["symbol"])
    ).fetchone()

    if q + (dec(row[0]) if row else D(0)) > dec(p["cap"]):
        return "Portfolio position cap"

    total = sum(
        (
            dec(r[0])
            for r in c.execute(
                "SELECT qty FROM positions WHERE symbol=?",
                (i["symbol"],)
            )
        ),
        D(0)
    )

    if total + q > D(100):
        return "Aggregate instrument cap"

    if q * price + D("0.01") > dec(p["cash"]):
        return "Insufficient virtual cash"

    return None


def finish(c, i, approved):

    err = risk(c, i, approved)

    event(c, i["id"], "risk", {
        "approved": not err,
        "reason": err or "Passed",
        "policy_revision": i["revision"]
    })

    status = "vetoed" if err else "filled"

    if not err:

        p = policy(c, i["portfolio"])
        q = dec(i["qty"])
        cost = q * dec(i["price"]) + D("0.01")

        c.execute(
            "UPDATE portfolios SET cash=? WHERE id=?",
            (str(dec(p["cash"]) - cost), i["portfolio"])
        )

        old = c.execute(
            """SELECT qty FROM positions
               WHERE portfolio=? AND symbol=?""",
            (i["portfolio"], i["symbol"])
        ).fetchone()

        c.execute(
            "INSERT OR REPLACE INTO positions VALUES(?,?,?)",
            (
                i["portfolio"],
                i["symbol"],
                str(q + (dec(old[0]) if old else D(0)))
            )
        )

        event(c, i["id"], "execution", {
            "status": "filled",
            "venue": "internal-paper-only",
            "quantity": i["qty"],
            "price": i["price"],
            "fee": "0.01",
            "currency": "USD"
        })

    c.execute(
        "UPDATE intents SET status=? WHERE id=?",
        (status, i["id"])
    )

    return {
        "id": i["id"],
        "status": status,
        "reason": err
    }


def propose(pid, symbol, qty, scenario, model, key):

    if (
        symbol not in FIXTURES
        or scenario not in ("normal", "stale")
        or model not in MODELS
    ):
        raise ValueError("Unknown fixture, scenario or model")

    q = dec(qty)

    if not q.is_finite() or q <= 0 or q > 10000:
        raise ValueError("Invalid units")

    with tx() as c:

        old = c.execute(
            "SELECT body,status FROM intents WHERE id=?",
            (key,)
        ).fetchone()

        if old:

            saved = json.loads(old[0])

            if (
                saved["portfolio"],
                saved["symbol"],
                saved["qty"],
                saved["scenario"],
                saved["model"]
            ) != (pid, symbol, str(q), scenario, model):
                raise ValueError("Idempotency key conflict")

            return {
                "id": key,
                "status": old[1],
                "duplicate": True
            }

        p = policy(c, pid)
        f = FIXTURES[symbol]
        prices = list(map(dec, f["prices"]))

        trend = (
            "bullish"
            if prices[-1] > prices[0]
            else "bearish"
        )

        signal = "BUY" if trend == "bullish" else "HOLD"

        i = {
            "id": key,
            "portfolio": pid,
            "symbol": symbol,
            "qty": str(q),
            "scenario": scenario,
            "model": model,
            "revision": p["revision"],
            "signal": signal,
            "price": str(prices[-1]),
            "unit": f["unit"]
        }

        event(c, key, "ingestion", {
            "source": "deterministic fixture",
            "symbol": symbol,
            "asset": f["asset"],
            "prices": f["prices"],
            "quality": "stale" if scenario == "stale" else "replay",
            "as_of": now()
        })

        event(c, key, "market_intelligence", {
            "regime": trend,
            "confidence": None,
            "context": "fixture only"
        })

        event(c, key, "quant", {
            "agents": [
                {
                    "name": "trend",
                    "signal": signal
                },
                {
                    "name": "defensive",
                    "signal": "HOLD"
                }
            ],
            "model": model,
            "horizon": "next replay step",
            "probability": None
        })

        event(c, key, "portfolio", i)

        event(c, key, "qa", {
            "eligible": MODELS[model],
            "model": model,
            "scope": "fixture demonstration; not statistical validation"
        })

        c.execute(
            "INSERT INTO intents VALUES(?,?,?)",
            (key, json.dumps(i), "pending")
        )

        if p["mode"] == "approval" and not p["paused"]:

            err = risk(c, i, True)

            if err:
                return finish(c, i, True)

            event(c, key, "approval", {
                "status": "pending"
            })

            return {
                "id": key,
                "status": "pending"
            }

        return finish(c, i, False)


def decide(key, allow):

    with tx() as c:

        row = c.execute(
            "SELECT * FROM intents WHERE id=?",
            (key,)
        ).fetchone()

        if not row:
            raise ValueError("Unknown intent")

        if row["status"] != "pending":
            return {
                "id": key,
                "status": row["status"],
                "duplicate": True
            }

        i = json.loads(row["body"])

        event(c, key, "operator", {
            "approved": allow
        })

        if not allow:

            c.execute(
                "UPDATE intents SET status='rejected' WHERE id=?",
                (key,)
            )

            return {
                "id": key,
                "status": "rejected"
            }

        return finish(c, i, True)


def state():

    with tx() as c:

        return {
            "portfolios": [
                dict(x)
                for x in c.execute(
                    "SELECT * FROM portfolios ORDER BY id"
                )
            ],
            "positions": [
                dict(x)
                for x in c.execute(
                    "SELECT * FROM positions"
                )
            ],
            "intents": [
                {
                    "id": x["id"],
                    "status": x["status"],
                    **json.loads(x["body"])
                }
                for x in c.execute(
                    """SELECT * FROM intents
                       ORDER BY rowid DESC LIMIT 30"""
                )
            ],
            "audit": [
                {
                    "seq": x["seq"],
                    "trace": x["trace"],
                    "at": x["at"],
                    "stage": x["stage"],
                    "body": json.loads(x["body"])
                }
                for x in c.execute(
                    """SELECT * FROM audit
                       ORDER BY seq DESC LIMIT 100"""
                )
            ]
        }
