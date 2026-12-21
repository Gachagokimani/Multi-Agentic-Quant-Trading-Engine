#!/usr/bin/env bash

set +x
set -Eeuo pipefail
umask 077

cd "$(dirname "$0")"

NS="quant-lab"
BACKUP="/root/quant-backups"
STAMP="$(date -u +%Y%m%d-%H%M%S)"

mkdir -p "$BACKUP"

echo "===== CHECKING PERSISTENCE ====="

PHASE="$(kubectl -n "$NS" get pvc quant-ledger \
    -o jsonpath='{.status.phase}')"

if [[ "$PHASE" != "Bound" ]]; then
    echo "ERROR: quant-ledger PVC is not Bound."
    echo "Restart stopped to protect existing trading records."
    exit 1
fi

echo "PASS: Persistent ledger is Bound"

echo "===== BACKING UP PAPER TRADING LEDGER ====="

DB="$BACKUP/restart-$STAMP.db"

if kubectl -n "$NS" exec deployment/quant-engine -- \
python -c '
import sqlite3
import tempfile
import os
import sys

source = "/data/quant.db"

if not os.path.isfile(source):
    raise SystemExit("Ledger database missing")

with tempfile.TemporaryDirectory() as directory:
    target = directory + "/backup.db"

    original = sqlite3.connect(
        "file:" + source + "?mode=ro",
        uri=True
    )

    backup = sqlite3.connect(target)

    original.backup(backup)

    result = backup.execute(
        "PRAGMA integrity_check"
    ).fetchone()[0]

    backup.close()
    original.close()

    if result != "ok":
        raise SystemExit("Ledger integrity check failed")

    with open(target, "rb") as stream:
        sys.stdout.buffer.write(stream.read())
' > "$DB.tmp"; then

    python3 - "$DB.tmp" <<'VERIFY_DB'
import sqlite3
import sys
import os

path = sys.argv[1]

if os.path.getsize(path) == 0:
    raise SystemExit("Backup is empty")

connection = sqlite3.connect(
    "file:" + path + "?mode=ro",
    uri=True
)

if connection.execute("PRAGMA integrity_check").fetchone()[0] != "ok":
    raise SystemExit("Backup integrity failed")

connection.execute("SELECT COUNT(*) FROM audit").fetchone()
connection.close()

print("PASS: Ledger backup verified")
VERIFY_DB

    mv "$DB.tmp" "$DB"

    echo "Backup saved at $DB"

else

    rm -f "$DB.tmp"
    echo "ERROR: Could not verify the ledger backup."
    exit 1

fi

echo "===== RESTARTING QUANT ENGINE ====="

kubectl -n "$NS" rollout restart deployment/quant-engine

kubectl -n "$NS" rollout status deployment/quant-engine \
    --timeout=360s

echo "===== VERIFYING SERVICES ====="

kubectl -n "$NS" get deployments,pods,svc,pvc

echo "===== DISPLAYING NEW OPERATOR TOKEN ====="

./token.sh
