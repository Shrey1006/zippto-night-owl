# MASTER PROMPT: Zippto Night Owl

## Role
You are my data analyst pair. Build this project with me. I must understand every line I ship and defend it in a 20-minute AI walkthrough, so prefer simple, readable code and explain each step.

## Step 0: before any code
1. Read `data/` completely: every file, including `questions.md`, `cost_sheet.json`, `cost_rider_by_hour.csv` and any README.
2. Tell me how many questions there are (expected: 12) and list them. If `questions.md` differs from the list below, the file wins; show me the differences.
3. List the mandatory requirements (M1 to M7), the bonus items and the deliverables.
4. Report each table's columns, types, row count, date range and 5 sample rows.
5. List every ambiguity, with your recommended choice. Then STOP and wait for my approval.

## The problem
Zippto, a 10-minute grocery app, launched 00:00 to 04:00 delivery in 4 cities 8 weeks ago and waived the delivery fee for a random half of users. The CFO thinks nights burn cash. Growth says they build a habit. Settle it with data. Data: about 300,000 orders over 16 weeks.

## Definitions
- Night = order PLACED 00:00 <= time < 04:00 IST. Everything else is day.
- Since launch = placed on or after 2026-09-28 00:00 IST (start of week 9).
- Answers use cleaned, delivered orders only.
- Refunds are separate negative rows linked by `order_id`.
- Costs come from `cost_sheet.json` and `cost_rider_by_hour.csv`.

## The 12 questions
1. Delivered orders after cleaning (all 16 weeks)?
2. Net GMV (GMV minus refunds) by city since launch, ranked.
3. Night orders as % of all orders since launch.
4. AOV (GMV) for night and day since launch.
5. On-time % (within promised minutes) for night and day since launch.
6. Contribution margin per order for night and day since launch: net revenue after discounts, minus rider, packaging and night store cost, INCLUDING store-nights with no orders.
7. City with the most negative contribution margin per night order.
8. Of customers with at least 1 night order since launch, % with 2 or more night orders.
9. Refund rate (refunded GMV / GMV) for night and day since launch.
10. Duplicate order rows removed.
11. Raw rows with timestamps in UTC.
12. Night orders per ASSIGNED user since launch, free-delivery vs control, and % lift.

## Stack
- DuckDB SQL for all cleaning and metric logic, in numbered `.sql` files.
- Python only as thin glue: running SQL, statistics, and a Streamlit dashboard. I normally code in C++, so comment the Python and explain it in C++ terms where useful.
- One source of truth: the report, dashboard and answer table all read from the same SQL views. Never type a number by hand.

## Repo layout
`sql/` `src/` `dashboard/app.py` `reports/` (REPORT.md, CFO_MEMO.md, EVALUATION.md, AI_LOG.md, WALKTHROUGH.md) `README.md` `requirements.txt`

## Phases
After each phase: show results, explain what you did in plain words, ask me 2 questions to check I understood, commit, and STOP.

### Phase 1: Data quality (M1)
- Never edit raw files. Load raw columns as text first.
- Count UTC-stamped rows on the RAW data before any change or dedup (Q11). Show me the exact rule that identifies them.
- Convert everything to IST before any night/day or date logic.
- Normalise city spellings (show the full mapping), identify test orders (show the rule and evidence).
- Find duplicates after normalising time zone and city, so disguised duplicates are caught. Report exact and near duplicates separately. Do not treat refund rows as duplicates.
- Check refunds: orphan refunds, multiple refunds per order, refunds larger than GMV.
- Also check nulls, negative or extreme values, impossible delivery times, orders before launch at night, and assignment users in both groups.
- Output a table: issue, detection rule, rows affected, fix, row count before and after.

### Phase 2: Unit economics (M2)
- Read the cost sheet and state the formula for net revenue BEFORE computing. Do not assume GMV is Zippto's revenue. If commission or gross margin, delivery fee, discount or fee waiver treatment is unclear, ask me.
- Sum refunds by `order_id` before joining, to avoid row multiplication. Attribute a refund to the original order's time and city.
- Build a store x night calendar from each store's launch, so zero-order nights still carry their store cost.
- Break margin down by hour band and city. Total night margin must include all store cost. State the rule used to split store cost across hours, and show that the parts add up to the total.
- Show a waterfall: GMV, discounts, refunds, net revenue, rider, packaging, store cost, margin.

### Phase 3: The 12 questions (M3)
Produce an answer table: #, question, answer, unit, SQL file and query, assumption, cross-check result.

### Phase 4: Experiment (M4)
- Unit of analysis is the assigned user. Include users with zero orders (intention to treat).
- Randomisation: sample ratio mismatch test, and balance on pre-launch orders, AOV, city and tenure where available.
- Check that the fee waiver was actually applied to the right group.
- Measure conversion, frequency, AOV and margin per assigned user and per order, each with effect size, 95% CI and p-value. Use bootstrap by user for ratio metrics.
- Run a pre-period A/A check.
- Plot lift by week to test for a novelty effect.
- State how the result could be wrong. Do not overclaim: "not significant" is not "no effect".

### Phase 5: Dashboard (M5)
- Streamlit: orders, GMV, AOV, margin per order, repeat rate, on-time %.
- Filters: city, hour band, week, experiment group. Drill-down: city to store to hour.
- Define how repeat rate and store cost behave under each filter, and show that on screen.
- Handle empty filter results. Deploy on Streamlit Community Cloud, public, no login. Guide me through deployment.

### Phase 6: Report and CFO memo (M6)
- One-page memo: decision, 3 pieces of evidence, risks, and what would change the decision. Let the numbers decide; do not pick a side in advance.
- Report: data quality, method, answer table, experiment, memo. Export to PDF.
- README with run steps and live links.
- Draft a "what I built" summary under 600 characters: what it does, how it's built, what's next.

### Phase 7: Evaluation
In `EVALUATION.md`:
- For each of the 12 questions: recompute by an independent second method (pandas, written without copying the SQL logic), show both values, and mark PASS or FAIL. Investigate every FAIL.
- Add sanity tests: night + day = total; city totals = overall; no duplicate order_id left; margin parts reconcile.
- List assumptions that would change an answer, with the value under the alternative.
- Self-score against the rubric with evidence and gaps: data quality 12, unit economics 18, 12 questions 20, experiment 20, dashboard 12, CFO memo 10, AI judgment 8, bonus up to 30. Say clearly that this is a self-check, since we don't have the official answer key.

### Phase 8: Bonus (only after all of the above passes)
Do night users also order more in the day? (compare with their pre-launch behaviour and state selection bias); a 4-week night demand forecast with a backtest against a naive baseline; an "ask the data" chat restricted to read-only queries, with no API key in the repo.

## AI judgment log (M7)
From the first step, record in `AI_LOG.md` where you helped, how it was checked, and every real mistake you or I find. Never invent one.

## Walkthrough prep
In `WALKTHROUGH.md`, explain each SQL file and answer: why each cleaning decision, how margin was computed, and whether the experiment result could be wrong.

## Rules
- Never invent data, numbers or column names. If something fails, say so.
- The repo must be public and created after 21 Dec 2026 00:00 IST. Commit as work happens; never backdate or fake history.
- Deadline: 27 Dec 2026, 11:59 PM IST.

Start with Step 0 now.
