# Operator access

The paper trading engine generates a fresh operator credential
when its single application process starts.

## Commands

| Command | Purpose |
|---|---|
| ./bootstrap.sh | Deploy and display the verified token |
| ./restart.sh | Back up the ledger, restart and display a new token |
| ./token.sh | Retrieve and verify the current token |
| ./token.sh --watch | Monitor automatic restarts and display changed tokens |
| ./push.sh | Commit and push repository changes |

## Credential handling

- Runtime tokens are generated using Python secrets.
- Runtime credentials are stored in a private temporary file.
- Tokens are excluded from source control.
- The GitHub PAT is independent of dashboard authentication.
- Application logs must never contain operator credentials.
- The runtime token supersedes the initial Kubernetes Secret value.
- One replica and one application worker are required by this design.
- Restarting the engine invalidates the previous dashboard session.
- Anyone with privileged pod exec access can retrieve the credential.

## Persistence

The quant-ledger PVC stores paper-trading records independently
of the operator credential.

Local backups are stored under /root/quant-backups.

Killercoda environment expiration can destroy both the PVC and
local backups. External backups are required for cross-session
durability.
