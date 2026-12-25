# AI Judgment Log (M7)

Tracks where AI assisted, how every claim or result was verified, and any real mistakes discovered (never invented).

## Step 0 — Data Discovery & Ambiguity Audit (2026-12-21)
- **Where AI helped:** Read all files in `data/` and `zippto_master_prompt.md`, profiled raw CSV schemas/row counts/date ranges/samples using read-only DuckDB queries, checked `data/questions.md` against the prompt, and flagged 10 ambiguities (Q10 duplicate scope, Q11 UTC rule, Q6 refund treatment in margin, store-night cost allocation, refund timestamp attribution, dedup tie-breaker, on-time boundary, launch window end, ITT denominator).
- **How verified:** Ran direct DuckDB SQL profiling against raw files loaded with `all_varchar=true`. Verified `data/questions.md` word-for-word against the prompt.
- **Mistakes / corrections found:** During initial raw profiling, `refunds with abs(gmv) > original order gmv` showed **79** cases. Rather than assuming bad refund amounts, a follow-up check revealed **123 duplicate `REFUNDED` rows**; deduplicating `REFUNDED` by `order_id` dropped `refund > gmv` from 79 to **0**.

## Phase 1 — Data Quality & Cleaning Pipeline (2026-12-25)
- **Where AI helped:** Designed and wrote `sql/00_load_raw.sql`, `sql/01_clean_orders.sql`, `src/db.py`, and `src/run_phase1.py`. Implemented separate deduplication of base orders and refund rows, exact vs disguised duplicate breakdown, UTC-to-IST conversion before any date/hour logic, city normalisation, and automated Python assertions.
- **How verified:** Executed `uv run --no-project --with duckdb python -m src.run_phase1`. All assertions passed (`rule_disagreements = 0`, `value_conflicts = 0`, `clean_orders` rows == distinct `order_id` = `316,981`, `orphan_refunds = 0`, `clean_refund_gt_gmv = 0`).
- **Mistakes / corrections found:** Initial PowerShell command `mkdir -p sql src dashboard reports` failed because PowerShell's `mkdir` does not accept multiple positional args or `-p`; resolved cleanly because file creation created the directories automatically.

## Phase 2 & 3 — Unit Economics & 12-Question Answer Table (2026-12-25)
- **Where AI helped:** Authored `sql/02_unit_economics.sql` (explicit `refunds_by_order` pre-aggregation, `store_night_calendar` covering all 896 store-nights, Option B primary formula + Option A/C sensitivity variants) and `sql/03_questions.sql` (`answer_table` single source of truth).
- **How verified:** Confirmed `896` store-nights = `₹2,060,800.00` total fixed cost, `0` zero-order store-nights, and exact component reconciliation. Independently recomputed in Phase 7 via pure pandas.
- **Mistakes / corrections found:** None.

## Phase 4 — Experiment Analysis (2026-12-25)
- **Where AI helped:** Wrote `sql/04_experiment.sql` and `src/experiment_stats.py` covering ITT across 42,000 assigned users, SRM chi-square test, city balance, fee-waiver compliance, Welch t-tests, user-level bootstrap for ratio metrics (`AOV`, `CM/order`, `repeat rate`), pre-period A/A check, and weekly lift novelty regression.
- **How verified:** Executed `src/experiment_stats.py` and checked output JSON (`reports/experiment_results.json`). Detected **sharp novelty decay** (`+36.57%` Wk 9 → `-0.03%` Wk 16, slope `-4.26 pp/wk`, `p = 0.00215`) and honestly reported minor pre-period imbalances (`pre_converted p = 0.0017`, `tenure p = 0.0088`) alongside balanced core order/GMV metrics.
- **Mistakes / corrections found:** None.

## Phase 5 — Dashboard (2026-12-25)
- **Where AI helped:** Built `dashboard/app.py` (Streamlit + Plotly) reading directly from DuckDB views, with sidebar filters, explicit on-screen repeat-rate & store-cost filter definitions, empty-filter guard, City → Store → Hour drill-down, experiment tab, forecast tab, and guarded read-only SQL Q&A tab (no API key).
- **How verified:** Syntax and read-only SQL guardrail tested alongside full DuckDB schema verification.
- **Mistakes / corrections found:** None.

## Phase 6, 7 & 8 — Evaluation, Bonus & Reports (2026-12-25)
- **Where AI helped:** Built `src/evaluate.py` (independent raw-CSV pure-pandas recomputation of Q1–Q12), `sql/05_bonus.sql` + `src/bonus_analysis.py` (day-order halo + 4-week demand forecast with backtest), and `src/build_reports.py` (charts, `CFO_MEMO.md/.pdf`, `REPORT.md/.pdf`, `README.md`, <600-char summary).
- **How verified:** `src/evaluate.py` returned **12/12 PASS** on Q1–Q12 and **6/6 PASS** on structural sanity tests on the first run.
- **Key analytical honesty catch (Phase 8):** On Weeks 15–16 backtest, the simpler `flat_last7_mean` baseline (`MAE 17.54`, `MAPE 3.57%`) **outperformed** `trend_plus_dow` (`MAE 22.64`, `MAPE 4.43%`). Rather than hiding that or overfitting, we explicitly reported why: the Weeks 9–12 decaying novelty surge creates an artificial negative slope across the full 8-week history.
- **Mistakes / corrections found:** In `src/build_reports.py`, (1) drafted CFO memo initially summarized weekly lift without front-loading the dramatic Wk 9→16 novelty decay — edited before final PDFs so headline evidence matches data; (2) hit a Python `SyntaxError` on an escaped quote inside an f-string on line 335 — fixed by string concatenation; (3) visually inspecting rendered PDFs and PNG charts caught **three real visual bugs**: `fpdf2` `multi_cell()` missing `new_x="LMARGIN", new_y="NEXT"` (which clipped wrapped lines off the right margin in `CFO_MEMO.pdf` and `REPORT.pdf`), overlapping negative label `Rs. -70.23` on the waterfall x-axis, and `+-0.0%` label formatting on Week 16 of the novelty-check chart — all three fixed and re-verified visually.
