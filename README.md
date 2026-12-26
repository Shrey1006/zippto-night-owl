# Zippto Night Owl — Data Analyst Build

End-to-end analytics pipeline, unit economics model, free-delivery A/B experiment analysis, Streamlit dashboard, and executive memo for Zippto's 00:00–04:00 IST delivery launch.

## What I Built (<600 chars)
> Zippto Night Owl evaluates 10-min grocery night delivery (00:00-04:00 IST) across ~340K raw orders. It cleans mixed UTC/IST timestamps, dirty cities, test rows, and disguised duplicates in numbered DuckDB SQL views, builds an 896 store-night cost calendar, verifies all 12 answers against independent pandas code (12/12 PASS), analyzes the 42K-user free-delivery RCT with bootstrap CIs, and ships an interactive Streamlit dashboard with drill-downs, demand forecast, and read-only SQL Q&A. Next: deploy on Streamlit Cloud and test MOV-gated free delivery.
> *(Length: 555 characters)*

## Live Links
- **Streamlit Dashboard:** [https://zippto-night-owl-s.streamlit.app/#zippto-night-owl-unit-economics-and-experiment-dashboard]
- **Full PDF Report:** [reports/REPORT.pdf](reports/REPORT.pdf)
- **1-Page CFO Memo:** [reports/CFO_MEMO.pdf](reports/CFO_MEMO.pdf) | [reports/CFO_MEMO.md](reports/CFO_MEMO.md)

## Repository Structure
```text
data/                       # Raw dataset (never modified)
sql/                        # Single source of truth (DuckDB SQL)
  00_load_raw.sql           # Raw text load + Q11 UTC audit
  01_clean_orders.sql       # IST conversion, city normalisation, dedup, DQ views
  02_unit_economics.sql     # Refunds pre-agg, store x night calendar, waterfall
  03_questions.sql          # Unified 12-question answer_table
  04_experiment.sql         # 42k ITT metrics, compliance, weekly lift
  05_bonus.sql              # Day-order halo & daily/weekly demand series
src/                        # Thin Python glue
  db.py                     # DuckDB SQL runner
  run_phase1.py             # Phase 1 audit runner + assertions
  experiment_stats.py       # SRM, balance, Welch tests, user-level bootstrap
  bonus_analysis.py         # Halo check + 4-week forecast & backtest
  evaluate.py               # Independent pandas cross-check (12/12 PASS)
  build_reports.py          # Generates charts, CFO_MEMO, REPORT, PDFs, README
dashboard/app.py            # Streamlit app + City->Store->Hour + Read-Only SQL tab
reports/                    # REPORT.md/.pdf, CFO_MEMO.md/.pdf, EVALUATION.md, AI_LOG.md, WALKTHROUGH.md
```

## Quickstart (Run Locally)
```bash
pip install -r requirements.txt
python -m src.run_phase1          # Data quality audit + assertions
python -m src.experiment_stats    # Phase 4 experiment statistics -> JSON
python -m src.bonus_analysis      # Phase 8 halo + forecast -> JSON
python -m src.evaluate            # Phase 7 pandas cross-check -> EVALUATION.md
python -m src.build_reports       # Phase 6 charts, CFO memo, report & PDFs
streamlit run dashboard/app.py    # Phase 5 interactive dashboard
```

## Deploy on Streamlit Community Cloud (Free, Public, No Login)
1. Create a public GitHub repo (created after 21 Dec 2026) and push this local Git repository.
2. Go to [share.streamlit.io](https://share.streamlit.io) → **New app**.
3. Select your repo, branch `master` (or `main`), and main file path **`dashboard/app.py`**.
4. Click **Deploy** (no secrets/API keys required). Paste the public URL above.
