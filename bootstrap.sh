#!/usr/bin/env bash
set -Eeuo pipefail

cd "$(dirname "$0")"

NS=quant-lab
APP=quant-engine
DIR="$HOME/quant-backups"
DBBACKUP=""

mkdir -p "$DIR"
chmod 700 "$DIR"

echo "===== CLUSTER CHECK ====="

kubectl get nodes

python3 -m compileall -q backend tests
python3 -m unittest discover -s tests -v

kubectl create namespace "$NS" \
  --dry-run=client -o yaml |
  kubectl apply -f -

existing=$(kubectl -n "$NS" get deployment "$APP" \
  --ignore-not-found -o name)

if [[ -n "$existing" ]]; then

  echo "===== BACKING UP CURRENT LEDGER ====="

  kubectl -n "$NS" rollout status \
    deployment/"$APP" --timeout=90s

  DBBACKUP="$DIR/ledger-$(date -u +%Y%m%dT%H%M%SZ).db"

  umask 077

  kubectl -n "$NS" exec deployment/"$APP" -- python -c '
import sqlite3,tempfile,os,sys

src=sqlite3.connect("file:/data/quant.db?mode=ro",uri=True)
f=tempfile.NamedTemporaryFile(delete=False)
f.close()

dst=sqlite3.connect(f.name)
src.backup(dst)

assert dst.execute("PRAGMA integrity_check").fetchone()[0]=="ok"

dst.close()
src.close()

with open(f.name,"rb") as db:
    sys.stdout.buffer.write(db.read())

os.unlink(f.name)
' > "$DBBACKUP"

  python3 - "$DBBACKUP" <<'CHECK'
import sqlite3,sys

db=sqlite3.connect(sys.argv[1])

assert db.execute(
    "PRAGMA integrity_check"
).fetchone()[0]=="ok"

print("PASS: Ledger integrity verified")
print("Audit records:",db.execute(
    "SELECT count(*) FROM audit"
).fetchone()[0])

db.close()
CHECK

  echo "Backup: $DBBACKUP"
fi

kubectl apply -f infrastructure/observability.yaml

if ! kubectl -n "$NS" get secret quant-operator \
  >/dev/null 2>&1; then

  TOKENFILE=$(mktemp)

  python3 -c \
    'import secrets;print(secrets.token_urlsafe(32),end="")' \
    > "$TOKENFILE"

  kubectl -n "$NS" create secret generic quant-operator \
    --from-file=token="$TOKENFILE"

  rm -f "$TOKENFILE"
fi

echo "===== UPDATING APPLICATION CONFIGMAPS ====="

kubectl -n "$NS" create configmap quant-backend \
  --from-file=backend/app.py \
  --from-file=backend/engine.py \
  --from-file=backend/observatory.py \
  --from-file=backend/requirements.txt \
  --dry-run=client -o yaml |
  kubectl apply -f -

kubectl -n "$NS" create configmap quant-frontend \
  --from-file=frontend/index.html \
  --dry-run=client -o yaml |
  kubectl apply -f -

if kubectl -n "$NS" get pvc quant-ledger >/dev/null 2>&1; then

  STORAGE=pvc

elif kubectl get storageclass -o json |
  python3 -c '
import json,sys
d=json.load(sys.stdin)
sys.exit(not any(
x["metadata"].get("annotations",{}).get(
"storageclass.kubernetes.io/is-default-class"
)=="true" for x in d["items"]
))
'; then

  kubectl -n "$NS" apply -f - <<'PVC'
apiVersion: v1
kind: PersistentVolumeClaim
metadata:
  name: quant-ledger
spec:
  accessModes:
    - ReadWriteOnce
  resources:
    requests:
      storage: 256Mi
PVC

  STORAGE=pvc

else

  STORAGE=temporary

  echo "WARNING: No default StorageClass."
  echo "Using temporary storage and restart backups."

fi

echo "===== DEPLOYING APPLICATION ====="

if [[ "$STORAGE" == pvc ]]; then

  sed 's/emptyDir: {}/persistentVolumeClaim: {claimName: quant-ledger}/' \
    infrastructure/deployment.yaml |
    kubectl apply -f -

else

  kubectl apply -f infrastructure/deployment.yaml

fi

echo "===== RESTARTING RUNTIME ====="

kubectl -n "$NS" rollout restart deployment/"$APP"

if ! kubectl -n "$NS" rollout status \
  deployment/"$APP" --timeout=360s; then

  kubectl -n "$NS" get pods,pvc,events
  kubectl -n "$NS" logs deployment/"$APP" --tail=80 || true
  exit 1

fi

if [[ -n "$DBBACKUP" ]]; then

  echo "===== VERIFYING LEDGER RECOVERY ====="

  kubectl -n "$NS" exec -i deployment/"$APP" -- python -c '
import sqlite3,tempfile,sys,os

f=tempfile.NamedTemporaryFile(delete=False)
f.write(sys.stdin.buffer.read())
f.close()

src=sqlite3.connect(f.name)
dst=sqlite3.connect("/data/quant.db")

old=src.execute("SELECT count(*) FROM audit").fetchone()[0]
new=dst.execute("SELECT count(*) FROM audit").fetchone()[0]

if new==0 and old>0:
    src.backup(dst)
    print("PASS: Ledger restored")
elif new<old:
    raise RuntimeError("Ledger mismatch; backup preserved")
else:
    print("PASS: Ledger retained")

assert dst.execute("PRAGMA integrity_check").fetchone()[0]=="ok"

print("Current audit records:",dst.execute(
    "SELECT count(*) FROM audit"
).fetchone()[0])

src.close()
dst.close()
os.unlink(f.name)
' < "$DBBACKUP"

fi

echo "===== VERIFYING COMMAND CENTRE ====="

kubectl -n "$NS" exec deployment/"$APP" -- python -c '
import urllib.request,json,os

base="http://127.0.0.1:8080"

headers={
    "Authorization":"Bearer "+open("/tmp/quant-operator/token").read().strip(),
    "Content-Type":"application/json"
}

def get(path):
    req=urllib.request.Request(base+path,headers=headers)
    return json.load(urllib.request.urlopen(req,timeout=20))

assert get("/health")["mode"]=="paper-only"

print("PASS: Application health")

s=get("/api/observatory")

assert len(s["layers"])==7

print("PASS: All seven architecture layers")
print("PASS: Portfolios:",len(s["portfolios"]))
print("PASS: Audit events:",s["audit_total"])

req=urllib.request.Request(
    base+"/api/chat",
    headers=headers,
    data=json.dumps({
        "question":"Show portfolio balances",
        "use_llm":False
    }).encode()
)

reply=json.load(urllib.request.urlopen(req,timeout=20))

assert reply["sources"]

print("PASS: Contextual intelligence chat")

ops=get("/api/ops")

print("Kubernetes access:",ops["available"])
print("Metrics availability:",ops["metrics_available"])

assert ops["available"],"RBAC verification failed"

print("PASS: Kubernetes observability")
'

echo "===== DEPLOYING LOCAL INFERENCE ====="

if kubectl apply -f infrastructure/llm.yaml; then

  if kubectl -n "$NS" rollout status \
    deployment/quant-llm --timeout=240s; then

    echo "PASS: Qwen inference runtime ready."

  else

    echo "WARNING: LLM unavailable or still downloading."
    echo "Evidence-based chat remains accessible."

    kubectl -n "$NS" get pods

    kubectl -n "$NS" logs deployment/quant-llm \
      -c model-download --tail=20 || true

  fi
fi

echo "===== FINAL RUNTIME STATUS ====="

kubectl -n "$NS" get deployments,pods,svc,pvc

echo
echo "=============================================="
echo " COMMAND CENTRE READY"
echo "=============================================="
echo
echo "Traffic port: 30882"
echo "Storage mode: $STORAGE"
echo

kubectl -n "$NS" get secret quant-operator \
  -o jsonpath='{.data.token}' | base64 -d

echo
echo
echo "Runtime backup directory: $DIR"

# QUANT_TOKEN_BOOTSTRAP_V1
echo
echo "===== RETRIEVING VERIFIED OPERATOR TOKEN ====="
"$(cd "$(dirname "$0")" && pwd)/token.sh"
