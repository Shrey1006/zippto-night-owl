# Zippto Night Owl — Full Analysis Report

Generated directly from DuckDB SQL views (`sql/00`–`05`) and verified by independent pandas recomputation (`12/12 PASS`, `6/6` sanity checks).

---

## 1. Executive Summary & CFO Memo

**To:** CFO & Growth Lead | **From:** Data Analytics | **Period:** Weeks 9–16 (28 Sep – 22 Nov 2026 IST)

## Decision: **FIX & FOCUS — Keep Bengaluru & Mumbai, Right-Size Hyderabad & Gurugram, Do Not Run Unconditional Free Delivery**

Night delivery is **not fundamentally broken** on variable economics (+₹45.87/order before fixed store cost), but after **₹2,060,800** in fixed night-store costs it loses **₹714,893** (**₹-24.36/order** under Option B; **₹-34.44/order** if Zippto absorbs 100% of refunds). Rather than a blanket shutdown (which destroys high-repeat demand) or blanket expansion, keep 4-store night coverage in **Bengaluru & Mumbai** while consolidating night stores in **Hyderabad & Gurugram** (from 4 to 2 stores per city, cutting fixed cost by half until volume clears breakeven), and replace unconditional free delivery with a **minimum-order-value (MOV) waiver**.

## Three Pieces of Evidence

1. **Fixed store cost — not variable unit economics — causes the loss.** Every night order earns **+₹45.87** after goods margin (22%), discounts, refunds, delivery fee, rider (₹58), and packaging (₹7). At `₹2,300/store-night`, breakeven is **50.1 orders/store-night**. Overall night averages **32.7** (Bengaluru: **45.0**, CM **₹-4.69/order**; Hyderabad: **22.6**, CM **₹-54.67/order**). Day delivery generates **₹1.37 Cr** (**+₹94.88/order**).
2. **Demand is genuinely sticky and operationally fast.** Night accounts for **16.89%** of post-launch orders (**29,343**), with an **85.72% repeat rate** (**7,687 / 8,968** users placed 2+ night orders) and **80.31% on-time** delivery (vs. **66.58%** day). Night refund rate is higher (**2.72%** vs. **1.81%** day).
3. **Free delivery burns cash and suffers a sharp novelty decay.** Across 42,000 assigned users (SRM p=0.339, 100% waiver compliance), free delivery lifted night orders/user by **+14.85%** (0.7467 vs 0.6501, p=1.66e-10, 95% CI [+0.0670, +0.1262]) — **but the weekly lift decayed from +36.6% in Week 9 to -0.03% in Week 16** (slope **-4.26 pp/week**, p=0.002). Conversion lift was not significant (+1.67%, p=0.377). Waiving the ₹25 fee reduced **CM/order** by **₹24.57** (-35.74 vs -11.17, p=0.0005), worsening **CM/assigned user** by **₹-19.43** (p=5.1e-166).

## Risks & Limitations
- **Refund liability sensitivity:** Under Option A (if Zippto absorbs 100% of refunded GMV rather than clawing back only 22% margin), night CM worsens by **₹10.07/order** to **₹-34.44/order**.
- **Store-consolidation trade-off:** Halving night stores in Hyderabad/Gurugram raises delivery radius and could degrade the **80.31%** on-time SLA.
- **External validity / experiment horizon:** 8 weeks of data may not capture holiday spikes or long-run habit formation; day-order ITT spillover was **not** guaranteed to explain total retention.

## What Would Change This Decision
- **Expand back to 4 stores in Hyderabad/Gurugram** if sustained volume crosses **~50 orders/store-night** (or night store fixed cost drops below **~₹1,200/store-night**).
- **Shut down night delivery entirely** if accounting confirms Zippto bears **100% COGS of refunds** *and* night refund rates stay **>3%** without improving, *or* if consolidated stores cannot maintain **≥75% on-time**.
- **Re-run pricing test** comparing ₹0 unconditional vs **free delivery above ₹500–₹600 basket** to recover the ₹25 fee while preserving frequency lift.

---

## 2. Data Quality Pipeline (M1)

Raw `orders.csv` (340,249 rows) was loaded strictly as text (`all_varchar=true`). UTC timestamps (**102,224 rows**, 100% matched to `source_system='legacy_pos'`) were counted before any cleaning and converted to IST (`+05:30`). City spellings were normalised across 9 variants (`102,359` rows). Orders and refunds (`-R` suffix) were deduplicated separately after normalisation, catching **2,558 disguised non-test duplicates** alongside **1,127 exact raw duplicates** (`0` value conflicts inside duplicate pairs).

| Step | Issue | Rows Affected | Before | After | Fix |
|---:|---|---:|---:|---:|---|
| 1 | UTC timestamps (audit only, raw) | 102,224 | 340,249 | 340,249 | Convert UTC -> IST (+05:30); keep rows (Q11) |
| 2 | Inconsistent city spellings | 102,359 | 340,249 | 340,249 | Trim, lowercase lookup to 4 canonical names |
| 3 | Test orders removed | 917 | 340,249 | 339,332 | Exclude all test rows |
| 4 | Duplicate REFUNDED rows removed | 123 | 339,332 | 339,209 | Keep 1 row per refund order_id (prefer app, canonical city) |
| 5 | Duplicate CANCELLED rows removed | 101 | 339,209 | 339,108 | Keep 1 row per order_id (prefer app, canonical city) |
| 6 | Duplicate DELIVERED rows removed | 3,461 | 339,108 | 335,647 | Keep 1 row per order_id (prefer app, canonical city) |
| 7 | Refund rows separated to clean_refunds | 10,005 | 335,647 | 325,642 | Move to clean_refunds; aggregate by base_order_id before joining |
| 8 | Cancelled orders excluded from metrics | 8,661 | 325,642 | 316,981 | Filter to status = 'DELIVERED' in clean_orders view |

---

## 3. Unit Economics & Waterfall (M2)

**Formula (Option B, approved primary):** `Net Revenue = 0.22 × (GMV − discount − refund) + delivery_fee`; `Contribution Margin = Net Revenue − rider_cost − packaging_cost − store_cost_allocated`. All `896` store-nights (`16 night-enabled stores × 56 nights`) are modelled explicitly in `store_night_calendar` (`₹2,060,800` total fixed cost, allocated per delivered night order per store-night).

### Night Waterfall (Since Launch — 29,343 Delivered Orders)
| Line Item | Total (INR) | Per Order (INR) |
|---|---:|---:|
| GMV | ₹13,940,154.26 | ₹475.08 |
| Discounts | ₹-318,078.94 | ₹-10.84 |
| Refunds (GMV) | ₹-378,998.28 | ₹-12.92 |
| Net GMV (GMV - Refunds) | ₹13,561,155.98 | ₹462.16 |
| Delivery Fee | ₹339,725.00 | ₹11.58 |
| Net Revenue (22% of net goods + fee) | ₹3,253,201.95 | ₹110.87 |
| Rider Cost | ₹-1,701,894.00 | ₹-58.00 |
| Packaging Cost | ₹-205,401.00 | ₹-7.00 |
| Night Store Cost | ₹-2,060,800.00 | ₹-70.23 |
| Contribution Margin | ₹-714,893.05 | ₹-24.36 |

### Day Waterfall (Since Launch — 144,383 Delivered Orders)
| Line Item | Total (INR) | Per Order (INR) |
|---|---:|---:|
| GMV | ₹83,063,651.18 | ₹575.30 |
| Discounts | ₹-1,693,106.82 | ₹-11.73 |
| Refunds (GMV) | ₹-1,503,782.75 | ₹-10.42 |
| Net GMV (GMV - Refunds) | ₹81,559,868.43 | ₹564.89 |
| Delivery Fee | ₹2,165,745.00 | ₹15.00 |
| Net Revenue (22% of net goods + fee) | ₹19,736,432.55 | ₹136.69 |
| Rider Cost | ₹-5,026,270.00 | ₹-34.81 |
| Packaging Cost | ₹-1,010,681.00 | ₹-7.00 |
| Night Store Cost | ₹-0.00 | ₹-0.00 |
| Contribution Margin | ₹13,699,481.55 | ₹94.88 |

### Night Performance by City
| City | Orders | Net GMV | Store Cost | CM/Ord (Opt B) | CM/Ord (Opt A) | On-Time % | Refund % |
|---|---:|---:|---:|---:|---:|---:|---:|
| Hyderabad | 5,061 | ₹2,362,027.70 | ₹515,200 | ₹-54.67 | ₹-63.64 | 80.08% | 2.40% |
| Gurugram | 5,239 | ₹2,402,155.15 | ₹515,200 | ₹-53.49 | ₹-63.53 | 79.92% | 2.73% |
| Mumbai | 8,973 | ₹4,124,152.04 | ₹515,200 | ₹-12.34 | ₹-22.73 | 80.73% | 2.82% |
| Bengaluru | 10,070 | ₹4,672,821.09 | ₹515,200 | ₹-4.69 | ₹-15.06 | 80.26% | 2.78% |

---

## 4. The 12 Business Questions (M3)

| # | Question | Answer | Unit | SQL Source |
|---:|---|---|---|---|
| 1 | Delivered orders after cleaning (all 16 weeks) | 316981 | orders | `sql/01_clean_orders.sql: SELECT count(*) FROM clean_orders` |
| 2 | Net GMV (GMV minus refunds) by city since launch, ranked | 1. Bengaluru: Rs. 32,123,771.74; 2. Mumbai: Rs. 29,164,027.49; 3. Gurugram: Rs. 17,017,372.66; 4. Hyderabad: Rs. 16,815,852.52 | INR | `sql/03_questions.sql: SELECT * FROM q02_net_gmv_by_city` |
| 3 | Night orders as % of all orders since launch | 16.89% | % | `sql/02_unit_economics.sql: order_economics WHERE since_launch` |
| 4 | Average order value (GMV) for night and day since launch | Night: Rs. 475.08; Day: Rs. 575.30 | INR/order | `sql/02_unit_economics.sql: SELECT day_night, aov FROM ue_summary_day_night` |
| 5 | On-time % (within promised minutes) for night and day since launch | Night: 80.31%; Day: 66.58% | % | `sql/02_unit_economics.sql: SELECT day_night, on_time_pct FROM ue_summary_day_night` |
| 6 | Contribution margin per order for night and day since launch | Night: Rs. -24.36; Day: Rs. 94.88 | INR/order | `sql/02_unit_economics.sql: SELECT day_night, cm_per_order FROM ue_summary_day_night` |
| 7 | City with the most negative contribution margin per night order | Hyderabad (Rs. -54.67/order) | city (INR/order) | `sql/02_unit_economics.sql: ue_by_city_day_night WHERE day_night='night' ORDER BY cm_per_order ASC LIMIT 1` |
| 8 | Night repeat rate (% of night customers with 2+ night orders since launch) | 85.72% (7687 / 8968) | % | `sql/03_questions.sql: SELECT * FROM q08_night_repeat_rate` |
| 9 | Refund rate (refunded GMV / GMV) for night and day since launch | Night: 2.72%; Day: 1.81% | % | `sql/02_unit_economics.sql: SELECT day_night, refund_rate_pct FROM ue_summary_day_night` |
| 10 | Duplicate order rows removed | 3685 non-test (3461 delivered, 101 cancelled, 123 refunded; 3702 incl. 17 test dupes) | rows | `sql/01_clean_orders.sql: SELECT * FROM dq_duplicate_breakdown` |
| 11 | Raw rows with timestamps stamped in UTC | 102224 | rows | `sql/00_load_raw.sql: SELECT * FROM dq_utc_audit` |
| 12 | Experiment: night orders per assigned user (free delivery vs control) & % lift | Free delivery: 0.7467; Control: 0.6501; Lift: +14.85% | orders/user (%) | `sql/03_questions.sql: SELECT * FROM q12_experiment_night_orders_per_user` |

---

## 5. Free-Delivery Experiment (M4)

- **Sample:** 42,000 assigned users (ITT: 21,098 `free_delivery`, 20,902 `control`).
- **SRM check:** treatment share = 50.23%, chi² = 0.9147, p = **0.3389** (no SRM detected at α=0.05).
- **City balance:** chi² = 2.4062, p = **0.4925**.
- **Fee waiver compliance:** **100%** (0 bad night fees in treatment, 0 non-₹25 night fees in control, 0 non-₹15 day fees).

### Pre-Period A/A & Balance Checks (Weeks 1–8)
| Metric | Treatment | Control | Diff | 95% CI | p-value |
|---|---:|---:|---:|---|---:|
| Pre-launch orders / user | 3.4076 | 3.4141 | -0.0065 | [-0.0648, +0.0517] | 0.8257 |
| Pre-launch conversion rate | 0.8682 | 0.8577 | +0.0105 | [+0.0039, +0.0171] | 0.001728 |
| Pre-launch GMV / user (INR) | 1961.7794 | 1972.9106 | -11.1312 | [-46.1883, +23.9259] | 0.5337 |
| Pre-launch CM / user (INR) | 323.3703 | 325.9711 | -2.6008 | [-8.5735, +3.3720] | 0.3934 |
| Pre-launch AOV (INR/order) | 575.7114 | 577.8675 | -2.1560 | [-4.9780, +0.7024] | 0.1173 |
| Tenure at launch (days) | 253.6172 | 256.5688 | -2.9516 | [-5.1614, -0.7419] | 0.008847 |

### Post-Launch Night ITT Results (Weeks 9–16)
| Metric | Method | Treatment | Control | Diff | % Lift | 95% CI | p-value |
|---|---|---:|---:|---:|---:|---|---:|
| Night conversion rate (any order) | Welch t-test (user-level) | 0.2153 | 0.2118 | +0.0035 | +1.67% | [-0.0043, +0.0114] | 0.3773 |
| Night orders / assigned user (Q12) | Welch t-test (user-level) | 0.7467 | 0.6501 | +0.0966 | +14.85% | [+0.0670, +0.1262] | 1.661e-10 |
| Night GMV / assigned user (INR) | Welch t-test (user-level) | 355.0855 | 308.5141 | +46.5714 | +15.10% | [+32.0306, +61.1122] | 3.473e-10 |
| Night CM / assigned user (INR, Opt B) | Welch t-test (user-level) | -26.6898 | -7.2620 | -19.4278 | +267.53% | [-20.8073, -18.0483] | 5.102e-166 |
| Night AOV (INR/order) | User-level bootstrap (2000 reps) | 475.5359 | 474.5427 | +0.9932 | +0.21% | [-4.3869, +6.4084] | 0.7191 |
| Night CM / order (INR, Opt B) | User-level bootstrap (2000 reps) | -35.7434 | -11.1702 | -24.5733 | +219.99% | [-26.1418, -23.0469] | 0.0004998 |
| Night CM / order (INR, Opt A) | User-level bootstrap (1500 reps) | -45.7762 | -21.2932 | -24.4829 | +114.98% | [-26.6919, -22.3480] | 0.0006662 |
| Night repeat rate (2+ | 1+ orders) | User-level bootstrap (2000 reps) | 0.8811 | 0.8326 | +0.0485 | +5.83% | [+0.0328, +0.0628] | 0.0004998 |

**Novelty check:** Weekly lift decayed sharply from **+36.57%** (Wk 9) to **-0.03%** (Wk 16); linear slope = **-4.26 pp/week** (p=0.002).

**Pre-period balance note:** While `pre_day_orders`, `pre_day_gmv`, `pre_day_cm`, `pre_aov`, city mix, and SRM all balanced cleanly (p > 0.11), two covariates showed small but statistically significant differences at N=42,000: `pre_converted` (+1.05 pp, p=0.0017) and `tenure_days_at_launch` (−2.95 days, p=0.0088). Because overall pre-launch orders/user (−0.0065, p=0.83) and GMV/user (−₹11.13, p=0.53) are nearly identical, this does not overturn the experiment findings, though CUPED or stratified re-randomisation is recommended for future tests.

**How the result could be wrong:** Remember *not statistically significant* is **not** proof of *zero effect*. Residual risks include unmeasured store-capacity spillover (treatment and control share the same 16 stores & riders — SUTVA violation), 8-week horizon missing long-run habit decay, and possible refund-liability mis-specification (Option A vs B).

---

## 6. Bonus Analyses (Phase 8)

### 6.1 Do Night Users Also Order More in the Day?
Observational comparison suffers from selection bias: users who choose to order at night tend to be heavier Zippto users overall (higher baseline pre-launch day orders too). The randomized ITT comparison (free_delivery vs control) removes selection bias.
- Observational DiD p-value (night buyers vs non-night): `0.0889`
- **Causal ITT DiD p-value** (`free_delivery` vs `control` on `post_day - pre_day` orders): **`0.1252`**
- Day spillover post-launch ITT: T=3.4539 vs C=3.4213 (+0.95%, p=0.2752).

### 6.2 4-Week Night Demand Forecast & Backtest (Weeks 15–16)
| Model | MAE (orders/day) | RMSE (orders/day) | MAPE (%) |
|---|---:|---:|---:|
| Trend + Day-of-Week | 22.64 | 25.81 | 4.43% |
| Seasonal Naive (lag 7) | 19.36 | 27.33 | 3.91% |
| Flat Last-7-Day Mean | 17.54 | 24.71 | 3.57% |

> **Backtest takeaway:** `flat_last7_mean` outperformed `trend_plus_dow` on Weeks 15–16 (lower MAE, RMSE, MAPE). Because Weeks 9–12 contain the decaying novelty surge from free delivery, extrapolating a linear downward trend across all 8 weeks slightly under-predicts steady-state demand — a strong argument for rolling post-novelty baselines in operations planning.

| Forecast Week | Predicted Night Orders | 95% PI (sum of daily) |
|---|---:|---|
| Week 17 (2026-11-23 to 2026-11-29) | 3,438.9 | [3,160.2, 3,717.5] |
| Week 18 (2026-11-30 to 2026-12-06) | 3,387.8 | [3,109.2, 3,666.6] |
| Week 19 (2026-12-07 to 2026-12-13) | 3,337.0 | [3,058.4, 3,615.8] |
| Week 20 (2026-12-14 to 2026-12-20) | 3,286.2 | [3,007.6, 3,564.8] |

### 6.3 Read-Only Ask-the-Data Interface
Built into Tab 5 of `dashboard/app.py` with preset SQL queries and a strict read-only validator (only single `SELECT` / `WITH` statements allowed; zero API keys required).

---

## 7. Verification Status
- Independent pandas cross-check: **12 / 12 PASS**
- Structural sanity checks: **6 / 6 PASS**
- See `reports/EVALUATION.md` for full table, sensitivity analysis, and rubric self-score.
