# Multi-Agentic Quant Trading Engine

A human-governed, multi-asset quantitative research and paper-trading system.

First milestone: fixture-driven, human-governed multi-portfolio paper trading lab. Never routes real orders.

See docs/architecture.md.

## Deployment

Run ./bootstrap.sh from a Kubernetes playground.

Open Traffic port 30882 and enter the printed operator token privately.

Run ./push.sh to preserve source. The GitHub PAT is prompted without echo.

Killercoda resets; a PVC is not an external backup.

## Testing

python3 -m unittest discover -s tests -v
