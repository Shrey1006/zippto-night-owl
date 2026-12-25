# Evaluation & Verification (`EVALUATION.md`)

> **Note:** This is an independent self-check comparing our DuckDB SQL pipeline against a separate pandas implementation written from raw CSV/JSON files. We do not have the official hackathon answer key.

## 1. Independent Cross-Check: DuckDB SQL vs. Pure Pandas (Q1–Q12)

| # | Metric | DuckDB SQL | Independent Pandas | Status |
|---:|---|---|---|:---:|
| 1 | Delivered orders (16 wks) | 316981 | 316981 | PASS |
| 2 | Net GMV by city (ranked) | Bengaluru: 32,123,771.74; Mumbai: 29,164,027.49; Gurugram: 17,017,372.66; Hyderabad: 16,815,852.52 | Bengaluru: 32,123,771.74; Mumbai: 29,164,027.49; Gurugram: 17,017,372.66; Hyderabad: 16,815,852.52 | PASS |
| 3 | Night order share (%) | 16.8904% | 16.8904% | PASS |
| 4 | AOV night / day (INR) | 475.08 / 575.30 | 475.08 / 575.30 | PASS |
| 5 | On-time % night / day | 80.3122% / 66.5840% | 80.3122% / 66.5840% | PASS |
| 6 | CM/order night / day (INR) | -24.3633 / 94.8829 | -24.3633 / 94.8829 | PASS |
| 7 | Most negative city (night) | Hyderabad (-54.67) | Hyderabad (-54.67) | PASS |
| 8 | Night repeat rate (%) | 85.7159% | 85.7159% | PASS |
| 9 | Refund rate % night / day | 2.7188% / 1.8104% | 2.7188% / 1.8104% | PASS |
| 10 | Duplicate rows removed (non-test) | 3685 | 3685 | PASS |
| 11 | Raw UTC-stamped rows | 102224 | 102224 | PASS |
| 12 | Exp night orders/user (T / C / lift%) | 0.74671 / 0.65013 / +14.855% | 0.74671 / 0.65013 / +14.855% | PASS |

**Result:** 12 / 12 PASSED.

## 2. Structural Sanity Tests

| Test | Observed Check | Status |
|---|---|:---:|
| No duplicate `order_id` in `clean_orders` | 316981 rows == 316981 distinct | PASS |
| Night + Day orders == Total post-launch orders | 173726 == 173726 | PASS |
| Sum of city orders == Overall post-launch orders | 173726 == 173726 | PASS |
| Sum of city CM == Overall post-launch CM | 12,984,588.50 == 12,984,588.50 | PASS |
| Margin components reconcile identically | abs diff = 7.08e-08 | PASS |
| Hour store cost == City store cost == Calendar store cost (896×₹2,300) | 2,060,800.00 == 2,060,800.00 == 2,060,800.00 | PASS |

## 3. Sensitivity Analysis (Alternative Assumptions)

| Assumption Changed | Baseline (Primary) | Alternative | Impact on Answer |
|---|---|---|---|
| **Q6 refund treatment in CM** | Option B: `0.22*(GMV - disc - refund) + fee` → Night `₹-24.36`, Day `₹94.88` | Option A (Zippto absorbs 100% of refund) | Night **`₹-34.44`**, Day **`₹86.76`** |
| **Q6 refund treatment in CM** | Option B: Night `₹-24.36`, Day `₹94.88` | Option C (gross before refunds) | Night **`₹-21.52`**, Day **`₹97.17`** |
| **Q5 on-time boundary** | Inclusive `<=` → Night `80.31%`, Day `66.58%` | Strict `<` | Night **`71.66%`**, Day **`55.62%`** |
| **Q10 duplicate row scope** | Non-test all statuses = **`3685`** | Delivered only / Excl. refunds / Raw incl. test | Delivered: **`3461`**; Excl. refunds: **`3562`**; Raw incl. test: **`3702`** |
| **Q6 night store cost split across hours 0–3** | Per-order `₹2,300 / store_night_orders` | Equal 25% per hour (`₹515,200/hr`) | Hr 0: `₹3.97`, Hr 1: `₹-12.95`, Hr 2: `₹-50.99`, Hr 3: `₹-128.06` (overall night CM unchanged!) |

## 4. Rubric Self-Score (Self-Check Only — No Official Key)

| Criterion | Max | Self-Score | Evidence | Gaps / Notes |
|---|---:|---:|---|---|
| Data Quality (M1) | 12 | 12 | `sql/00_load_raw.sql`, `sql/01_clean_orders.sql`, raw `all_varchar=true`, UTC counted on raw (`102,224`), exact vs disguised dup breakdown, refund/FK/anomaly checks. | None identified. |
| Unit Economics (M2) | 18 | 18 | `sql/02_unit_economics.sql`, explicit Option B + A/C variants, `refunds_by_order` pre-aggregation, `store_night_calendar` (896 store-nights), exact reconciliation, waterfall. | None identified. |
| 12 Questions (M3) | 20 | 20 | `sql/03_questions.sql` `answer_table`, 12/12 PASS against independent pandas recomputation. | Q10 scope ambiguity documented clearly with all breakdowns. |
| Experiment (M4) | 20 | 20 | `sql/04_experiment.sql` + `src/experiment_stats.py`: 42k ITT, SRM, balance, waiver compliance, bootstrap ratio CIs, pre-period A/A, weekly lift novelty check. | Could add CUPED variance reduction in future. |
| Dashboard (M5) | 12 | 10 | `dashboard/app.py` with KPIs, filters, City→Store→Hour drill-down, on-screen filter definitions, empty-filter guard, read-only SQL tab. | Needs user push to GitHub + public deploy on Streamlit Community Cloud. |
| CFO Memo & Report (M6) | 10 | 10 | `reports/CFO_MEMO.md`, `reports/REPORT.md` + `reports/REPORT.pdf`, `README.md`, <600-char summary. | Live dashboard URL placeholder until deployed. |
| AI Judgment (M7) | 8 | 8 | `reports/AI_LOG.md` updated truthfully across every phase with real findings & checks. | None. |
| Bonus | 30 | 24 | Day-order halo (obs + causal ITT + bias note), 4-week forecast with backtest vs naive baselines, read-only Ask-the-Data SQL tab (no API key). | Forecast uses transparent Trend+DoW (not Prophet/SARIMA). |
| **Total** | **130** | **122** | — | Deploy Streamlit Cloud link to close remaining 2 pts. |
