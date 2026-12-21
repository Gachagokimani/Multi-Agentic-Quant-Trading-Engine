#!/usr/bin/env bash
set -Eeuo pipefail

cd "$(dirname "$0")"

command -v kubectl >/dev/null || {
  echo "ERROR: kubectl required"
  exit 1
}

echo "===== CLUSTER VERIFICATION ====="

kubectl get nodes

echo "===== RUNNING UNIT TESTS ====="

python3 -m unittest discover -s tests -v

echo "===== PREPARING NAMESPACE ====="

kubectl create namespace quant-lab \
  --dry-run=client -o yaml | kubectl apply -f -

if ! kubectl -n quant-lab get secret quant-operator \
  >/dev/null 2>&1; then

  python3 -c \
    'import secrets; print(secrets.token_urlsafe(32),end="")' |
    kubectl -n quant-lab create secret generic quant-operator \
    --from-file=token=/dev/stdin
fi

echo "===== PREPARING APPLICATION CONFIGMAPS ====="

kubectl -n quant-lab create configmap quant-backend \
  --from-file=backend/app.py \
  --from-file=backend/engine.py \
  --from-file=backend/requirements.txt \
  --dry-run=client -o yaml |
  kubectl apply -f -

kubectl -n quant-lab create configmap quant-frontend \
  --from-file=frontend/index.html \
  --dry-run=client -o yaml |
  kubectl apply -f -

echo "===== CONFIGURING STORAGE ====="

if kubectl -n quant-lab get pvc quant-ledger \
  >/dev/null 2>&1; then

  storage=pvc

elif kubectl get storageclass -o json |
  python3 -c 'import json,sys; sys.exit(not any(x["metadata"].get("annotations",{}).get("storageclass.kubernetes.io/is-default-class")=="true" for x in json.load(sys.stdin)["items"]))'; then

  kubectl -n quant-lab apply -f - <<'YAML'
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
YAML

  storage=pvc

else

  storage=temporary

fi

echo "===== DEPLOYING QUANT ENGINE ====="

if [[ "$storage" == pvc ]]; then

  sed 's/emptyDir: {}/persistentVolumeClaim: {claimName: quant-ledger}/' \
    infrastructure/deployment.yaml | kubectl apply -f -

else

  echo "WARNING: No default StorageClass."
  echo "The ledger is temporary and will be lost on pod replacement."

  kubectl apply -f infrastructure/deployment.yaml

fi

source_hash=$(
  cat backend/app.py backend/engine.py \
      backend/requirements.txt frontend/index.html |
    sha256sum | cut -d " " -f1
)

kubectl -n quant-lab set env deployment/quant-engine \
  QUANT_SOURCE_HASH="$source_hash"

echo "===== WAITING FOR APPLICATION ====="

if ! kubectl -n quant-lab rollout status \
  deployment/quant-engine --timeout=360s; then

  kubectl -n quant-lab get pods,pvc,events

  kubectl -n quant-lab logs \
    deployment/quant-engine --tail=60 || true

  exit 1

fi

echo "===== VERIFYING API ====="

kubectl -n quant-lab exec deployment/quant-engine -- python -c '
import urllib.request
import json
import os

base = "http://127.0.0.1:8080"

assert json.load(
    urllib.request.urlopen(base + "/health")
)["mode"] == "paper-only"

req = urllib.request.Request(
    base + "/api/state",
    headers={
        "Authorization": "Bearer " + os.environ["QUANT_TOKEN"]
    }
)

assert len(json.load(urllib.request.urlopen(req))["portfolios"]) == 2

print("PASS: Application health and authenticated portfolio state")
'

echo "===== DEPLOYMENT STATUS ====="

kubectl -n quant-lab get deployments,pods,svc,pvc

echo
echo "=============================================="
echo " QUANT ENGINE DEPLOYMENT SUCCESSFUL"
echo "=============================================="
echo
echo "Open Killercoda Traffic port 30882"
echo
echo "Operator token (keep private):"

kubectl -n quant-lab get secret quant-operator \
  -o jsonpath='{.data.token}' | base64 -d

echo
echo
echo "Paper trading only. Session storage is not an external backup."
