# Agentic Quant Command Centre

Architecture baseline v1.1.

The command centre exposes seven logical workspaces.

- L1: Human governance and portfolio configuration.
- L2: Market fixture observatory.
- L3: Directional market regimes.
- L4: Model registry, operator research and local LLM.
- L5: Portfolio exposure, QA and deterministic vetoes.
- L6: Paper execution and individual decision tracing.
- L7: SQLite audit and Kubernetes observability.

The local LLM uses Qwen2.5-0.5B-Instruct Q4_K_M via llama.cpp.

Verified data is retrieved from authenticated application endpoints.
Generated commentary has no execution authority.

bootstrap.sh handles application restart, SQLite backup,
conditional PVC provisioning and readiness verification.

Session-local backups do not survive Killercoda expiry.

Remaining milestones include live data ingestion, embedding-based
RAG, historical model training, production access control,
external persistence and demo broker connectivity.
