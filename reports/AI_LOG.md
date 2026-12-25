# AI Judgment Log (M7)

Tracks where AI assisted, how every claim or result was verified, and any real mistakes discovered (never invented).

## Step 0 — Data Discovery & Ambiguity Audit (2026-12-21)
- **Where AI helped:** Read all files in `data/` and `zippto_master_prompt.md`, profiled raw CSV schemas/row counts/date ranges/samples using read-only DuckDB queries, checked `data/questions.md` against the prompt, and flagged 10 ambiguities (Q10 duplicate scope, Q11 UTC rule, Q6 refund treatment in margin, store-night cost allocation, refund timestamp attribution, dedup tie-breaker, on-time boundary, launch window end, ITT denominator).
- **How verified:** Ran direct DuckDB SQL profiling against raw files loaded with `all_varchar=true`. Verified `data/questions.md` word-for-word against the prompt.
- **Mistakes / corrections found:** During initial raw profiling, `refunds with abs(gmv) > original order gmv` showed **79** cases. Rather than assuming bad refund amounts, a follow-up check revealed **123 duplicate `REFUNDED` rows**; deduplicating `REFUNDED` by `order_id` dropped `refund > gmv` from 79 to **0**.

## Phase 1 — Data Quality & Cleaning Pipeline (2026-12-25)
- **Where AI helped:** Designed and wrote `sql/00_load_raw.sql`, `sql/01_clean_orders.sql`, `src/db.py`, and `src/run_phase1.py`. Implemented separate deduplication of base orders and refund rows, exact vs disguised duplicate breakdown, UTC-to-IST conversion before any date/hour logic, city normalisation, and automated Python assertions.
- **How verified:** Executed `uv run --no-project --with duckdb python -m src.run_phase1`. All assertions passed (`rule_disagreements = 0`, `value_conflicts = 0`, `clean_orders` rows == distinct `order_id` = `316,981`, `orphan_refunds = 0`, `clean_refund_gt_gmv = 0`). Row counts reconcile step-by-step from `340,249` raw rows down to `316,981` delivered orders.
- **Mistakes / corrections found:** Initial PowerShell command `mkdir -p sql src dashboard reports` failed because PowerShell's `mkdir` does not accept multiple positional args or `-p`; resolved cleanly because file creation created the directories automatically. No data or SQL logic errors encountered in Phase 1.
