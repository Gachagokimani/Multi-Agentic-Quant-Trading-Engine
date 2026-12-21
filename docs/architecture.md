# Multi-Agentic Quant Trading Engine

## Solution architecture v1.1

| Layer | Implemented in Phase 1 |
|---|---|
| L1 | Browser command centre, session token, paper policy and approval |
| L2 | Two typed deterministic fixtures and replay provenance |
| L3 | Bullish and bearish regime detection |
| L4 | Trend and defensive proposals; model eligibility fixture |
| L5 | Portfolio, QA and risk functions; cash, size, pause and revision gates |
| L6 | Internal paper fills; atomic idempotency |
| L7 | SQLite transaction ledger, audit, positions and policy |

## Scope boundary

This is the first functional vertical slice, not the complete production solution.

React/TypeScript, PostgreSQL, real market ingestion, ML/RAG,
statistical backtesting, production RBAC, notifier integrations
and demo broker adapters remain future milestones.

SQLite and static HTML/JavaScript are deliberate laboratory
simplifications for Killercoda.

No real prices, real accounts, external order endpoints,
short selling, leverage or statistical predictive claims.
