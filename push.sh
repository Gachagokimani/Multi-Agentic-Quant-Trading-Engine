#!/usr/bin/env bash
set +x
set -Eeuo pipefail

cd "$(git rev-parse --show-toplevel)"

git config --local user.name Gachagokimani
git config --local user.email gachagokimani@gmail.com

expected=https://github.com/Gachagokimani/Multi-Agentic-Quant-Trading-Engine

remote=$(git remote get-url origin)

[[ "${remote%.git}" == "$expected" ]] || {
  echo "ERROR: Unexpected Git origin"
  exit 1
}

if [[ -z "${QUANT_GIT_PAT:-}" ]]; then

  read -rsp "GitHub PAT: " QUANT_GIT_PAT </dev/tty
  echo

fi

[[ -n "$QUANT_GIT_PAT" ]] || {
  echo "ERROR: Empty PAT"
  exit 1
}

export QUANT_GIT_PAT

ask=$(mktemp)
chmod 700 "$ask"

trap 'rm -f "$ask"; unset QUANT_GIT_PAT' EXIT

cat > "$ask" <<'ASK'
#!/bin/sh
case "$1" in
  *Username*) printf '%s\n' Gachagokimani;;
  *) printf '%s\n' "$QUANT_GIT_PAT";;
esac
ASK

export GIT_ASKPASS="$ask"
export GIT_TERMINAL_PROMPT=0

echo "===== STAGING PROJECT SOURCE ====="

git add -- \
  docs \
  frontend \
  backend \
  models \
  tests \
  infrastructure \
  .github/workflows/ci.yml \
  bootstrap.sh \
  push.sh \
  README.md \
  .gitignore

if ! git diff --cached --quiet; then

  git commit -m "Quant engine update $(date -u +%Y-%m-%dT%H:%M:%SZ)"

fi

echo "===== PUSHING TO GITHUB ====="

git -c credential.helper= push -u origin HEAD

echo "PASS: GitHub push completed."
