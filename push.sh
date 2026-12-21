#!/usr/bin/env bash
set +x
set -Eeuo pipefail

cd "$(dirname "$0")"

REPO="https://github.com/Gachagokimani/Multi-Agentic-Quant-Trading-Engine"

REMOTE=$(git remote get-url origin)

[[ "${REMOTE%.git}" == "$REPO" ]] || exit 1
[[ "$(git branch --show-current)" == main ]] || exit 1

git config --local user.name Gachagokimani
git config --local user.email gachagokimani@gmail.com

python3 -m unittest discover -s tests -v

# QUANT_OPERATOR_FILES_V1
git add -- token.sh restart.sh docs/operator-access.md
git add -- \
  backend \
  frontend \
  infrastructure \
  docs \
  models \
  tests \
  bootstrap.sh \
  push.sh \
  README.md \
  .gitignore

if ! git diff --cached --quiet; then
  git commit -m \
    "Quant command centre update $(date -u +%Y-%m-%dT%H:%M:%SZ)"
fi

if [[ -z "${QUANT_GIT_PAT:-}" ]]; then
  read -rsp "GitHub PAT (hidden): " QUANT_GIT_PAT </dev/tty
  echo
fi

[[ -n "$QUANT_GIT_PAT" ]] || exit 1

ASK=$(mktemp)
chmod 700 "$ASK"

trap 'rm -f "$ASK"; unset QUANT_GIT_PAT' EXIT

cat > "$ASK" <<'AUTH'
#!/bin/sh
case "$1" in
  *Username*) printf '%s\n' Gachagokimani ;;
  *) printf '%s\n' "$QUANT_GIT_PAT" ;;
esac
AUTH

QUANT_GIT_PAT="$QUANT_GIT_PAT" \
GIT_ASKPASS="$ASK" \
GIT_TERMINAL_PROMPT=0 \
git -c credential.helper= push -u origin main

echo "PASS: GitHub push completed."
git log -1 --oneline
