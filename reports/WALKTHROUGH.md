# 20-Minute AI Walkthrough Guide (`WALKTHROUGH.md`)

Everything you need to explain and defend every line of this project — written plainly, with C++ analogies where helpful.

---

## 1. Architecture (One Source of Truth)
- **All cleaning and metrics live in numbered DuckDB SQL files (`sql/00` → `sql/05`).**
- **Python (`src/*.py`) is thin glue:** runs SQL, computes statistical tests/bootstraps, generates charts/PDFs, and runs an independent pandas cross-check.
- **Think of `sql/*.sql` as your core C++ library** and `dashboard/app.py` / `build_reports.py` as thin front-ends that call it — never hardcoding a number.

| File | What it builds |
|---|---|
| `sql/00_load_raw.sql` | Loads `orders.csv` strictly as text (`all_varchar=true`), loads dimensions & cost files, counts **Q11 raw UTC rows (`102,224`)**. |
| `sql/01_clean_orders.sql` | Converts UTC → IST, normalises 9 dirty city spellings, drops `917` test rows, dedups `orders` and `refunds` *separately* (`3,685` non-test dupes removed), produces **`clean_orders` (`316,981` delivered orders)** and **`clean_refunds` (`10,005`)**. |
| `sql/02_unit_economics.sql` | Pre-aggregates refunds by `base_order_id`, builds the `896` `store × night` calendar (`₹2,060,800` total fixed cost), computes Option B margin (+ Option A & C variants), hourly/city breakdowns, and waterfall. |
| `sql/03_questions.sql` | Unified **`answer_table`** answering all 12 business questions directly from views. |
| `sql/04_experiment.sql` | User-level ITT table (**42,000** assigned users incl. zero-order users), waiver compliance, weekly lift (novelty check), city balance. |
| `sql/05_bonus.sql` | Day-order halo views (observational + causal ITT) and daily/weekly night demand series for forecasting. |

---

## 2. Why Every Cleaning Decision Matters (Q&A Prep)

**Q: Why load `orders.csv` with `all_varchar=true` first?**
If DuckDB auto-guesses types, mixed UTC (`...Z`) and naive IST timestamps can get silently shifted or mis-parsed before you inspect them. Loading as text lets us count UTC rows accurately on raw data (`ends_with(created_at, 'Z')` = `102,224`, 100% matching `source_system='legacy_pos'`).

**Q: Why normalise timezones and cities *before* deduplicating?**
Because `2,558` out of `3,685` non-test duplicates were *disguised* — e.g. one row says `Hyd` and the copy says `Hyderabad`, or one row is `legacy_pos` UTC (`2026-11-12T18:31:11Z`) and the copy is `app` IST (`2026-11-13 00:01:11`). Normalising first catches every disguised duplicate (and checking inside pairs confirmed **0 value conflicts**!).

**Q: Why deduplicate `REFUNDED` rows separately instead of treating them as duplicates of their base order?**
Refund rows use `order_id` ending in `-R` and negative `gmv`. Treating them as base-order duplicates would lose refunds or corrupt order counts. Deduplicating them separately removed **123 duplicate refund rows** — which completely eliminated all **79** apparent `refund > original GMV` errors!

**Q: Why attribute refunds to the original order's timestamp and city?**
All `10,005` refund rows carry the *refund* timestamp, not the order timestamp (`1,473` land in pre-launch night hours before night delivery even existed!). Joining aggregated `clean_refunds` onto `clean_orders` via `base_order_id` places every refund back in the order's actual time and city.

---

## 3. How Contribution Margin Was Computed

From `data/cost_sheet.json`:
- **Option B (primary):** `Net Revenue = 0.22 × (GMV − discount − refund) + delivery_fee`
- `CM = Net Revenue − rider_cost − packaging_cost − store_cost_allocated`
- **Variable night CM** (before fixed store cost) is **POSITIVE: +₹45.87/order** (`₹110.87 − ₹58.00 − ₹7.00`).
- **Fixed night store cost** = `₹2,300 × 16 night-enabled stores × 56 nights = ₹2,060,800` (`₹70.23/order` overall).
- **Per-order allocation rule:** `store_cost_allocated = 2300 / delivered_night_orders_in_that_store_night`. Summing across hours or cities reconciles identically to `₹2,060,800`.
- **Total Night CM:** **−₹7,14,893.05** (`−₹24.36/order` Option B; `−₹34.44/order` Option A if Zippto eats 100% of refunded GMV; `−₹21.52/order` Option C gross before refunds).
- **Why Hyderabad (`−₹54.67`) & Gurugram (`−₹53.49`) hurt most:** They pay the *exact same* `₹5,15,200` fixed store cost per city as Bengaluru & Mumbai, spread across ~half the orders (`5,061` and `5,239` vs `10,070` and `8,973`).

---

## 4. Could the Experiment Result Be Wrong?

1. **Huge Novelty Decay:** Overall lift is **+14.85%** (`0.7467` vs `0.6501` night orders/user, `p = 1.66e-10`), **but** weekly lift plunged from **+36.57% in Week 9 to −0.03% in Week 16** (slope `−4.26 pp/wk`, `p = 0.00215`). Average lift overstates steady-state lift!
2. **Conversion vs Repeat:** Night conversion (`any order`) was **not statistically significant** (`+1.67%`, `p = 0.377`) — remember *not significant ≠ no effect*, just insufficient evidence. Free delivery primarily increased frequency among existing night buyers while sacrificing ₹25/order in fee revenue (`−₹19.43` CM/assigned user, `p = 5.1e-166`).
3. **Minor pre-period imbalances:** SRM passed (`p = 0.339`), city mix passed (`p = 0.493`), `pre_day_orders` passed (`p = 0.826`), `pre_day_gmv` passed (`p = 0.534`), **but** `pre_converted` (`+1.05 pp`, `p = 0.0017`) and `tenure` (`−2.95 days`, `p = 0.0088`) showed small differences detectable at `N = 42,000`.
4. **SUTVA / Interference:** Treatment and control share the same 16 stores and 240 riders; extra treatment demand could slightly slow down control orders.
5. **Why bootstrap by *user* for ratios?** One user can place multiple orders, so orders aren't independent. Resampling *users* with replacement preserves within-user correlation (like cluster-bootstrap in C++: sample user structs, never individual order records).
