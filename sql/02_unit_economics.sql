-- 02_unit_economics.sql
-- Purpose (M2): Unit economics on cleaned DELIVERED orders.
--
-- Explicit formula from data/cost_sheet.json (approved Option B for refunds):
--   Net Revenue (Option B) = 0.22 * (gmv - discount - refund_amount) + delivery_fee
--   Contribution Margin    = Net Revenue - rider_cost - packaging_cost - night_store_cost
--
-- Sensitivity variants also exposed on every order for EVALUATION.md:
--   Option A (Zippto absorbs 100% of refunded GMV):
--     net_rev_opt_a = 0.22 * (gmv - discount) + delivery_fee - refund_amount
--   Option C (gross before refunds):
--     net_rev_opt_c = 0.22 * (gmv - discount) + delivery_fee
--
-- Critical safeguards:
--   1. Refunds are aggregated by base_order_id BEFORE joining (prevents row multiplication).
--   2. Refunds inherit the ORIGINAL order's timestamp, hour, week, and city.
--   3. Store x night calendar covers every night-enabled store for every night since launch
--      (2026-09-28 to 2026-11-22 = 56 nights x 16 stores = 896 store-nights = Rs. 2,060,800),
--      so zero-order store-nights still carry their Rs. 2,300 fixed cost.
--   4. Store cost allocation rule across hours (per cost_sheet.json):
--        per_order_store_cost = 2300.0 / delivered_night_orders_in_that_store_night
--      Rolling up by hour or city sums those order-level shares, reconciling EXACTLY to total.

-- Step 1: Aggregate refunds to 1 row per base_order_id BEFORE any join.
CREATE OR REPLACE VIEW refunds_by_order AS
SELECT
    base_order_id AS order_id,
    count(*) AS refund_count,
    sum(refund_amount) AS refund_amount
FROM clean_refunds
GROUP BY 1;

-- Step 2: Build explicit store x night calendar from launch (2026-09-28) through last night (2026-11-22).
-- Even if a store-night had 0 orders, it remains in this table with night_store_cost = 2300.0.
CREATE OR REPLACE TABLE store_night_calendar AS
WITH night_dates AS (
    SELECT CAST(d AS DATE) AS order_date_ist
    FROM generate_series(DATE '2026-09-28', DATE '2026-11-22', INTERVAL 1 DAY) AS t(d)
),
night_stores AS (
    SELECT store_id, city
    FROM raw_stores
    WHERE night_enabled = true
),
store_night_orders AS (
    SELECT
        store_id,
        order_date_ist,
        count(*) AS night_orders
    FROM clean_orders
    WHERE is_night AND since_launch
    GROUP BY 1, 2
)
SELECT
    s.store_id,
    s.city,
    d.order_date_ist,
    coalesce(o.night_orders, 0) AS night_orders,
    (SELECT night_store_cost_per_store_per_night_inr FROM cost_sheet) AS night_store_cost,
    CASE
        WHEN coalesce(o.night_orders, 0) > 0
            THEN (SELECT night_store_cost_per_store_per_night_inr FROM cost_sheet) / o.night_orders
        ELSE NULL
    END AS store_cost_per_order,
    CASE
        WHEN coalesce(o.night_orders, 0) = 0
            THEN (SELECT night_store_cost_per_store_per_night_inr FROM cost_sheet)
        ELSE 0.0
    END AS zero_order_store_cost
FROM night_stores s
CROSS JOIN night_dates d
LEFT JOIN store_night_orders o
    ON s.store_id = o.store_id
   AND d.order_date_ist = o.order_date_ist;

-- Step 3: Enrich every clean DELIVERED order with refunds, experiment group, and unit economics.
CREATE OR REPLACE TABLE order_economics AS
SELECT
    o.order_id,
    o.customer_id,
    o.store_id,
    o.rider_id,
    o.city,
    o.created_at_ist,
    o.order_date_ist,
    o.order_hour_ist,
    o.is_night,
    o.day_night,
    o.since_launch,
    o.week_num,
    o.source_system,
    o.originally_utc,
    o.gmv,
    o.discount,
    o.delivery_fee,
    o.promo_code,
    o.promised_minutes,
    o.delivered_minutes,
    o.is_on_time,
    e.experiment_group,
    coalesce(r.refund_amount, 0.0) AS refund_amount,
    (coalesce(r.refund_amount, 0.0) > 0) AS is_refunded,
    (o.gmv - coalesce(r.refund_amount, 0.0)) AS net_gmv,
    -- Unit revenue formulas
    (cs.gross_margin_on_goods * (o.gmv - o.discount - coalesce(r.refund_amount, 0.0)) + o.delivery_fee) AS net_revenue,
    (cs.gross_margin_on_goods * (o.gmv - o.discount) + o.delivery_fee - coalesce(r.refund_amount, 0.0)) AS net_revenue_opt_a,
    (cs.gross_margin_on_goods * (o.gmv - o.discount) + o.delivery_fee) AS net_revenue_opt_c,
    -- Variable & allocated fixed costs
    rc.rider_cost_per_order AS rider_cost,
    cs.packaging_cost_per_order AS packaging_cost,
    CASE
        WHEN o.is_night AND o.since_launch THEN coalesce(snc.store_cost_per_order, 0.0)
        ELSE 0.0
    END AS store_cost_allocated,
    -- Contribution margin (Option B = primary; Options A & C = sensitivity)
    (cs.gross_margin_on_goods * (o.gmv - o.discount - coalesce(r.refund_amount, 0.0)) + o.delivery_fee)
        - rc.rider_cost_per_order
        - cs.packaging_cost_per_order
        - CASE WHEN o.is_night AND o.since_launch THEN coalesce(snc.store_cost_per_order, 0.0) ELSE 0.0 END
        AS contribution_margin,
    (cs.gross_margin_on_goods * (o.gmv - o.discount) + o.delivery_fee - coalesce(r.refund_amount, 0.0))
        - rc.rider_cost_per_order
        - cs.packaging_cost_per_order
        - CASE WHEN o.is_night AND o.since_launch THEN coalesce(snc.store_cost_per_order, 0.0) ELSE 0.0 END
        AS contribution_margin_opt_a,
    (cs.gross_margin_on_goods * (o.gmv - o.discount) + o.delivery_fee)
        - rc.rider_cost_per_order
        - cs.packaging_cost_per_order
        - CASE WHEN o.is_night AND o.since_launch THEN coalesce(snc.store_cost_per_order, 0.0) ELSE 0.0 END
        AS contribution_margin_opt_c
FROM clean_orders o
CROSS JOIN cost_sheet cs
LEFT JOIN refunds_by_order r ON o.order_id = r.order_id
LEFT JOIN cost_rider_by_hour rc ON o.order_hour_ist = rc.hour
LEFT JOIN raw_experiment_assignment e ON o.customer_id = e.customer_id
LEFT JOIN store_night_calendar snc
    ON o.store_id = snc.store_id
   AND o.order_date_ist = snc.order_date_ist
   AND o.is_night
   AND o.since_launch;

-- Step 4: Summary by day vs night (since launch), including any zero-order store-night costs.
CREATE OR REPLACE VIEW ue_summary_day_night AS
WITH zero_cost AS (
    SELECT coalesce(sum(zero_order_store_cost), 0.0) AS total_zero_order_store_cost
    FROM store_night_calendar
)
SELECT
    o.day_night,
    count(*) AS orders,
    sum(o.gmv) AS gmv,
    sum(o.discount) AS discount,
    sum(o.refund_amount) AS refunds,
    sum(o.net_gmv) AS net_gmv,
    sum(o.delivery_fee) AS delivery_fee,
    sum(o.net_revenue) AS net_revenue,
    sum(o.rider_cost) AS rider_cost,
    sum(o.packaging_cost) AS packaging_cost,
    sum(o.store_cost_allocated) + CASE WHEN o.day_night = 'night' THEN max(zc.total_zero_order_store_cost) ELSE 0.0 END AS store_cost,
    sum(o.contribution_margin) - CASE WHEN o.day_night = 'night' THEN max(zc.total_zero_order_store_cost) ELSE 0.0 END AS total_cm,
    (sum(o.contribution_margin) - CASE WHEN o.day_night = 'night' THEN max(zc.total_zero_order_store_cost) ELSE 0.0 END) / count(*) AS cm_per_order,
    sum(o.contribution_margin_opt_a) / count(*) AS cm_per_order_opt_a,
    sum(o.contribution_margin_opt_c) / count(*) AS cm_per_order_opt_c,
    avg(o.gmv) AS aov,
    100.0 * sum(CASE WHEN o.is_on_time THEN 1 ELSE 0 END) / count(*) AS on_time_pct,
    100.0 * sum(o.refund_amount) / sum(o.gmv) AS refund_rate_pct
FROM order_economics o
CROSS JOIN zero_cost zc
WHERE o.since_launch
GROUP BY 1
ORDER BY 1 DESC;

-- Step 5: Breakdown by city and day/night (since launch), including any zero-order store-night costs by city.
CREATE OR REPLACE VIEW ue_by_city_day_night AS
WITH zero_by_city AS (
    SELECT city, sum(zero_order_store_cost) AS zero_cost
    FROM store_night_calendar
    GROUP BY 1
)
SELECT
    o.city,
    o.day_night,
    count(*) AS orders,
    sum(o.gmv) AS gmv,
    sum(o.refund_amount) AS refunds,
    sum(o.net_gmv) AS net_gmv,
    sum(o.discount) AS discount,
    sum(o.delivery_fee) AS delivery_fee,
    sum(o.net_revenue) AS net_revenue,
    sum(o.rider_cost) AS rider_cost,
    sum(o.packaging_cost) AS packaging_cost,
    sum(o.store_cost_allocated) + CASE WHEN o.day_night = 'night' THEN max(coalesce(zc.zero_cost, 0.0)) ELSE 0.0 END AS store_cost,
    sum(o.contribution_margin) - CASE WHEN o.day_night = 'night' THEN max(coalesce(zc.zero_cost, 0.0)) ELSE 0.0 END AS total_cm,
    (sum(o.contribution_margin) - CASE WHEN o.day_night = 'night' THEN max(coalesce(zc.zero_cost, 0.0)) ELSE 0.0 END) / count(*) AS cm_per_order,
    sum(o.contribution_margin_opt_a) / count(*) AS cm_per_order_opt_a,
    sum(o.contribution_margin_opt_c) / count(*) AS cm_per_order_opt_c,
    avg(o.gmv) AS aov,
    100.0 * sum(CASE WHEN o.is_on_time THEN 1 ELSE 0 END) / count(*) AS on_time_pct,
    100.0 * sum(o.refund_amount) / sum(o.gmv) AS refund_rate_pct
FROM order_economics o
LEFT JOIN zero_by_city zc ON o.city = zc.city
WHERE o.since_launch
GROUP BY 1, 2
ORDER BY 2 DESC, cm_per_order ASC;

-- Step 6: Breakdown by hour band and city (since launch)
CREATE OR REPLACE VIEW ue_by_hour_city AS
SELECT
    city,
    order_hour_ist,
    CASE
        WHEN order_hour_ist BETWEEN 0 AND 3   THEN '00-03 (Night)'
        WHEN order_hour_ist BETWEEN 4 AND 5   THEN '04-05 (Early Morning)'
        WHEN order_hour_ist BETWEEN 6 AND 11  THEN '06-11 (Morning)'
        WHEN order_hour_ist BETWEEN 12 AND 17 THEN '12-17 (Afternoon)'
        WHEN order_hour_ist BETWEEN 18 AND 21 THEN '18-21 (Evening)'
        ELSE '22-23 (Late Evening)'
    END AS hour_band,
    day_night,
    count(*) AS orders,
    sum(gmv) AS gmv,
    sum(net_revenue) AS net_revenue,
    sum(rider_cost) AS rider_cost,
    sum(packaging_cost) AS packaging_cost,
    sum(store_cost_allocated) AS store_cost,
    sum(contribution_margin) AS total_cm,
    avg(contribution_margin) AS cm_per_order
FROM order_economics
WHERE since_launch
GROUP BY 1, 2, 3, 4
ORDER BY 2, 1;

-- Step 7: Margin Waterfall (since launch, night vs day)
CREATE OR REPLACE VIEW ue_waterfall AS
SELECT
    day_night,
    1 AS line_order, 'GMV' AS line_item, sum(gmv) AS total_inr, avg(gmv) AS per_order_inr
FROM order_economics WHERE since_launch GROUP BY 1
UNION ALL
SELECT day_night, 2, 'Discounts', -sum(discount), -avg(discount) FROM order_economics WHERE since_launch GROUP BY 1
UNION ALL
SELECT day_night, 3, 'Refunds (GMV)', -sum(refund_amount), -avg(refund_amount) FROM order_economics WHERE since_launch GROUP BY 1
UNION ALL
SELECT day_night, 4, 'Net GMV (GMV - Refunds)', sum(net_gmv), avg(net_gmv) FROM order_economics WHERE since_launch GROUP BY 1
UNION ALL
SELECT day_night, 5, 'Delivery Fee', sum(delivery_fee), avg(delivery_fee) FROM order_economics WHERE since_launch GROUP BY 1
UNION ALL
SELECT day_night, 6, 'Net Revenue (22% of net goods + fee)', sum(net_revenue), avg(net_revenue) FROM order_economics WHERE since_launch GROUP BY 1
UNION ALL
SELECT day_night, 7, 'Rider Cost', -sum(rider_cost), -avg(rider_cost) FROM order_economics WHERE since_launch GROUP BY 1
UNION ALL
SELECT day_night, 8, 'Packaging Cost', -sum(packaging_cost), -avg(packaging_cost) FROM order_economics WHERE since_launch GROUP BY 1
UNION ALL
SELECT day_night, 9, 'Night Store Cost', -sum(store_cost_allocated), -avg(store_cost_allocated) FROM order_economics WHERE since_launch GROUP BY 1
UNION ALL
SELECT day_night, 10, 'Contribution Margin', sum(contribution_margin), avg(contribution_margin) FROM order_economics WHERE since_launch GROUP BY 1
ORDER BY day_night DESC, line_order;
