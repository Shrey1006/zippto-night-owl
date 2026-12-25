-- 01_clean_orders.sql
-- Purpose (M1): Normalise timestamps (UTC -> IST) and city spellings, flag test orders,
-- and deduplicate orders and refunds SEPARATELY (refund rows are never duplicates of base orders).
--
-- Pipeline order:
--   1. stg_orders_normed   : all 340,249 raw rows with parsed types, IST timestamps, canonical city
--   2. dq_city_mapping     : full raw -> normalised city mapping
--   3. dq_dup_breakdown    : exact vs near/disguised duplicate breakdown (by status & test flag)
--   4. clean_orders_all    : non-test, deduplicated base orders (DELIVERED + CANCELLED)
--   5. clean_orders        : non-test, deduplicated DELIVERED orders (source of truth for metrics)
--   6. clean_refunds       : non-test, deduplicated REFUNDED rows with base_order_id and positive refund_amount
--   7. dq_audit_summary    : structured data quality table for reports

-- Step 1: Parse and normalise EVERY raw row (no rows dropped yet).
CREATE OR REPLACE TABLE stg_orders_normed AS
SELECT
    trim(order_id) AS order_id,
    trim(customer_id) AS customer_id,
    trim(store_id) AS store_id,
    trim(rider_id) AS rider_id,
    city AS raw_city,
    CASE lower(trim(city))
        WHEN 'bengaluru' THEN 'Bengaluru'
        WHEN 'bangalore' THEN 'Bengaluru'
        WHEN 'blr'       THEN 'Bengaluru'
        WHEN 'mumbai'    THEN 'Mumbai'
        WHEN 'bombay'    THEN 'Mumbai'
        WHEN 'gurugram'  THEN 'Gurugram'
        WHEN 'gurgaon'   THEN 'Gurugram'
        WHEN 'hyderabad' THEN 'Hyderabad'
        WHEN 'hyd'       THEN 'Hyderabad'
        ELSE trim(city)
    END AS city,
    created_at AS raw_created_at,
    ends_with(created_at, 'Z') AS is_utc,
    -- Convert ISO-8601 UTC strings (...Z) to naive IST TIMESTAMP;
    -- non-Z strings from 'app' are already IST wall-clock time.
    CASE
        WHEN ends_with(created_at, 'Z')
            THEN (TRY_CAST(created_at AS TIMESTAMPTZ) AT TIME ZONE 'Asia/Kolkata')::TIMESTAMP
        ELSE TRY_CAST(created_at AS TIMESTAMP)
    END AS created_at_ist,
    trim(source_system) AS source_system,
    upper(trim(status)) AS status,
    TRY_CAST(gmv AS DOUBLE) AS gmv,
    TRY_CAST(discount AS DOUBLE) AS discount,
    TRY_CAST(delivery_fee AS DOUBLE) AS delivery_fee,
    nullif(trim(promo_code), '') AS promo_code,
    TRY_CAST(promised_minutes AS INTEGER) AS promised_minutes,
    TRY_CAST(delivered_minutes AS DOUBLE) AS delivered_minutes,
    (lower(trim(is_test)) = 'true') AS is_test
FROM raw_orders;

-- Step 2: Full city spelling normalisation mapping
CREATE OR REPLACE VIEW dq_city_mapping AS
SELECT
    raw_city,
    city AS normalized_city,
    count(*) AS raw_rows,
    (raw_city != city) AS was_changed
FROM stg_orders_normed
GROUP BY 1, 2
ORDER BY 2, 3 DESC;

-- Step 3: Exact vs near/disguised duplicate breakdown (after IST & city normalisation).
-- Exact raw duplicate   = identical across all original columns including raw_city, raw_created_at, source_system.
-- Near/disguised dup    = same order_id, masked by city spelling and/or UTC-vs-IST format / source_system.
-- True value conflict   = same order_id with differing numeric/FK/IST-timestamp/status values (should be 0).
CREATE OR REPLACE VIEW dq_duplicate_breakdown AS
WITH grouped AS (
    SELECT
        is_test,
        status,
        order_id,
        count(*) AS n_rows,
        count(DISTINCT (
            order_id, customer_id, store_id, rider_id,
            raw_city, raw_created_at, source_system, status,
            gmv, discount, delivery_fee, promo_code,
            promised_minutes, delivered_minutes
        )) AS n_raw_distinct,
        count(DISTINCT (
            order_id, customer_id, store_id, rider_id,
            city, created_at_ist, status,
            gmv, discount, delivery_fee, promo_code,
            promised_minutes, delivered_minutes
        )) AS n_norm_distinct
    FROM stg_orders_normed
    GROUP BY 1, 2, 3
    HAVING count(*) > 1
)
SELECT
    is_test,
    status,
    count(*) AS affected_order_ids,
    sum(n_rows - 1) AS total_duplicate_rows,
    sum(n_rows - n_raw_distinct) AS exact_raw_duplicates,
    sum(n_raw_distinct - 1) AS near_disguised_duplicates,
    sum(n_norm_distinct - 1) AS value_conflicts
FROM grouped
GROUP BY 1, 2
ORDER BY 1, 2;

-- Step 4: Deduplicated non-test base orders (DELIVERED + CANCELLED).
-- Tie-breaker: prefer source_system = 'app' over 'legacy_pos', then canonical raw_city spelling.
CREATE OR REPLACE TABLE clean_orders_all AS
WITH ranked AS (
    SELECT
        *,
        row_number() OVER (
            PARTITION BY order_id
            ORDER BY
                CASE WHEN source_system = 'app' THEN 0 ELSE 1 END,
                CASE WHEN raw_city = city THEN 0 ELSE 1 END,
                raw_created_at
        ) AS rn
    FROM stg_orders_normed
    WHERE NOT is_test
      AND status IN ('DELIVERED', 'CANCELLED')
)
SELECT
    order_id,
    customer_id,
    store_id,
    rider_id,
    city,
    created_at_ist,
    CAST(created_at_ist AS DATE) AS order_date_ist,
    CAST(extract(hour FROM created_at_ist) AS INTEGER) AS order_hour_ist,
    (extract(hour FROM created_at_ist) < 4) AS is_night,
    CASE WHEN extract(hour FROM created_at_ist) < 4 THEN 'night' ELSE 'day' END AS day_night,
    (created_at_ist >= TIMESTAMP '2026-09-28 00:00:00') AS since_launch,
    -- Week 1 starts Monday 2026-08-03 IST; Week 9 starts Monday 2026-09-28 IST (launch).
    CAST(floor(datediff('day', DATE '2026-08-03', CAST(created_at_ist AS DATE)) / 7) + 1 AS INTEGER) AS week_num,
    source_system,
    is_utc AS originally_utc,
    status,
    gmv,
    discount,
    delivery_fee,
    promo_code,
    promised_minutes,
    delivered_minutes,
    CASE
        WHEN status = 'DELIVERED' AND delivered_minutes IS NOT NULL
            THEN (delivered_minutes <= promised_minutes)
        ELSE NULL
    END AS is_on_time
FROM ranked
WHERE rn = 1;

-- Step 5: Final cleaned DELIVERED orders table (single source of truth for business metrics).
CREATE OR REPLACE VIEW clean_orders AS
SELECT *
FROM clean_orders_all
WHERE status = 'DELIVERED';

-- Step 6: Deduplicated non-test REFUNDED rows.
-- Refund rows have order_id like 'O0306630-R' and negative gmv.
-- They carry the REFUND timestamp, NOT the original order's timestamp.
-- Later (Phase 2), we aggregate refunds by base_order_id and attribute them to the original order.
CREATE OR REPLACE TABLE clean_refunds AS
WITH ranked AS (
    SELECT
        *,
        regexp_replace(order_id, '-R$', '') AS base_order_id,
        row_number() OVER (
            PARTITION BY order_id
            ORDER BY
                CASE WHEN source_system = 'app' THEN 0 ELSE 1 END,
                CASE WHEN raw_city = city THEN 0 ELSE 1 END,
                raw_created_at
        ) AS rn
    FROM stg_orders_normed
    WHERE NOT is_test
      AND status = 'REFUNDED'
)
SELECT
    order_id AS refund_order_id,
    base_order_id,
    customer_id,
    store_id,
    rider_id,
    city AS refund_city,
    created_at_ist AS refunded_at_ist,
    abs(gmv) AS refund_amount,
    gmv AS refund_gmv_signed,
    source_system,
    is_utc AS originally_utc
FROM ranked
WHERE rn = 1;

-- Step 7: Refund integrity checks (before and after deduplication)
CREATE OR REPLACE VIEW dq_refund_checks AS
WITH raw_ref_agg AS (
    SELECT
        regexp_replace(order_id, '-R$', '') AS base_order_id,
        count(*) AS raw_refund_rows,
        sum(abs(gmv)) AS raw_refund_sum
    FROM stg_orders_normed
    WHERE status = 'REFUNDED'
    GROUP BY 1
),
clean_ref_agg AS (
    SELECT
        base_order_id,
        count(*) AS clean_refund_rows,
        sum(refund_amount) AS clean_refund_sum
    FROM clean_refunds
    GROUP BY 1
)
SELECT
    (SELECT count(*) FROM stg_orders_normed WHERE status = 'REFUNDED') AS raw_refund_rows,
    (SELECT count(*) FROM clean_refunds) AS clean_refund_rows,
    (SELECT count(*) FROM raw_ref_agg r LEFT JOIN clean_orders o ON r.base_order_id = o.order_id WHERE o.order_id IS NULL) AS orphan_refunds_vs_clean_delivered,
    (SELECT count(*) FROM raw_ref_agg WHERE raw_refund_rows > 1) AS orders_with_multiple_raw_refunds,
    (SELECT count(*) FROM clean_ref_agg WHERE clean_refund_rows > 1) AS orders_with_multiple_clean_refunds,
    (SELECT count(*) FROM raw_ref_agg r JOIN clean_orders o ON r.base_order_id = o.order_id WHERE r.raw_refund_sum > o.gmv + 0.01) AS raw_refund_gt_gmv,
    (SELECT count(*) FROM clean_ref_agg r JOIN clean_orders o ON r.base_order_id = o.order_id WHERE r.clean_refund_sum > o.gmv + 0.01) AS clean_refund_gt_gmv,
    (SELECT count(*) FROM clean_refunds r JOIN clean_orders o ON r.base_order_id = o.order_id WHERE r.refunded_at_ist != o.created_at_ist) AS refund_timestamp_differs_from_order;

-- Step 8: Anomaly & referential integrity checks (non-test & raw)
CREATE OR REPLACE VIEW dq_anomaly_checks AS
SELECT
    (SELECT count(*) FROM stg_orders_normed WHERE created_at_ist IS NULL) AS bad_timestamps,
    (SELECT count(*) FROM stg_orders_normed WHERE gmv IS NULL OR discount IS NULL OR delivery_fee IS NULL) AS null_money_fields,
    (SELECT count(*) FROM stg_orders_normed WHERE status = 'DELIVERED' AND delivered_minutes IS NULL) AS delivered_null_minutes,
    (SELECT count(*) FROM stg_orders_normed WHERE status = 'DELIVERED' AND NOT is_test AND gmv <= 0) AS nonpos_gmv_clean_candidates,
    (SELECT count(*) FROM stg_orders_normed WHERE status = 'DELIVERED' AND NOT is_test AND discount > gmv) AS discount_gt_gmv_non_test,
    (SELECT count(*) FROM stg_orders_normed WHERE status = 'DELIVERED' AND is_test AND discount > gmv) AS discount_gt_gmv_test_only,
    (SELECT count(*) FROM stg_orders_normed WHERE status = 'DELIVERED' AND NOT is_test AND (delivered_minutes <= 0 OR delivered_minutes > 60)) AS impossible_delivery_time,
    (SELECT count(*) FROM stg_orders_normed WHERE status = 'DELIVERED' AND NOT is_test AND gmv > 3000) AS high_gmv_gt_3000_raw,
    (SELECT count(*) FROM clean_orders WHERE gmv > 3000) AS high_gmv_gt_3000_clean,
    (SELECT count(*) FROM clean_orders WHERE created_at_ist < TIMESTAMP '2026-09-28 00:00:00' AND is_night) AS prelaunch_night_delivered,
    (SELECT count(*) FROM stg_orders_normed WHERE NOT is_test AND status = 'REFUNDED' AND created_at_ist < TIMESTAMP '2026-09-28 00:00:00' AND extract(hour FROM created_at_ist) < 4) AS prelaunch_night_refund_ts,
    (SELECT count(*) FROM clean_orders o JOIN raw_stores s USING (store_id) WHERE o.is_night AND NOT s.night_enabled) AS night_order_non_night_store,
    (SELECT count(*) FROM clean_orders o JOIN raw_stores s USING (store_id) WHERE o.city != s.city) AS city_mismatch_vs_store,
    (SELECT count(*) FROM clean_orders o JOIN raw_riders r USING (rider_id) WHERE o.city != r.city) AS city_mismatch_vs_rider,
    (SELECT count(*) FROM clean_orders o JOIN raw_customers c USING (customer_id) WHERE o.city != c.city) AS city_mismatch_vs_customer,
    (SELECT count(*) FROM (SELECT customer_id FROM raw_experiment_assignment GROUP BY 1 HAVING count(DISTINCT experiment_group) > 1)) AS users_in_both_exp_groups,
    (SELECT count(*) FROM raw_customers c LEFT JOIN raw_experiment_assignment e USING (customer_id) WHERE e.customer_id IS NULL) AS customers_missing_assignment;

-- Step 9: Audit summary table (row count progression from raw to clean_orders)
CREATE OR REPLACE VIEW dq_audit_summary AS
SELECT 1 AS step_order, 'UTC timestamps (audit only, raw)' AS issue,
       'ends_with(created_at, ''Z'') (matches source_system=''legacy_pos'')' AS detection_rule,
       (SELECT utc_rows_by_suffix_z FROM dq_utc_audit) AS rows_affected,
       'Convert UTC -> IST (+05:30); keep rows (Q11)' AS fix,
       (SELECT count(*) FROM raw_orders) AS rows_before,
       (SELECT count(*) FROM raw_orders) AS rows_after
UNION ALL
SELECT 2, 'Inconsistent city spellings',
       'raw_city != canonical name (e.g. BLR, Bangalore, Bombay, Gurgaon, Hyd, whitespace/case)',
       (SELECT sum(raw_rows) FROM dq_city_mapping WHERE was_changed),
       'Trim, lowercase lookup to 4 canonical names',
       (SELECT count(*) FROM stg_orders_normed),
       (SELECT count(*) FROM stg_orders_normed)
UNION ALL
SELECT 3, 'Test orders removed',
       'is_test = ''True'' (all customer_id = C_TEST_QA, gmv = 1.0, incl. 17 dup rows)',
       (SELECT count(*) FROM stg_orders_normed WHERE is_test),
       'Exclude all test rows',
       (SELECT count(*) FROM stg_orders_normed),
       (SELECT count(*) FROM stg_orders_normed WHERE NOT is_test)
UNION ALL
SELECT 4, 'Duplicate REFUNDED rows removed',
       'Same order_id (-R suffix) after IST & city normalisation (not treated as base-order dups)',
       (SELECT total_duplicate_rows FROM dq_duplicate_breakdown WHERE NOT is_test AND status = 'REFUNDED'),
       'Keep 1 row per refund order_id (prefer app, canonical city)',
       (SELECT count(*) FROM stg_orders_normed WHERE NOT is_test),
       (SELECT count(*) FROM stg_orders_normed WHERE NOT is_test AND status != 'REFUNDED') + (SELECT count(*) FROM clean_refunds)
UNION ALL
SELECT 5, 'Duplicate CANCELLED rows removed',
       'Same order_id after IST & city normalisation',
       (SELECT total_duplicate_rows FROM dq_duplicate_breakdown WHERE NOT is_test AND status = 'CANCELLED'),
       'Keep 1 row per order_id (prefer app, canonical city)',
       (SELECT count(*) FROM stg_orders_normed WHERE NOT is_test AND status != 'REFUNDED') + (SELECT count(*) FROM clean_refunds),
       (SELECT count(*) FROM stg_orders_normed WHERE NOT is_test AND status = 'DELIVERED') + (SELECT count(*) FROM clean_orders_all WHERE status = 'CANCELLED') + (SELECT count(*) FROM clean_refunds)
UNION ALL
SELECT 6, 'Duplicate DELIVERED rows removed',
       'Same order_id after IST & city normalisation (exact + disguised by city/UTC)',
       (SELECT total_duplicate_rows FROM dq_duplicate_breakdown WHERE NOT is_test AND status = 'DELIVERED'),
       'Keep 1 row per order_id (prefer app, canonical city)',
       (SELECT count(*) FROM stg_orders_normed WHERE NOT is_test AND status = 'DELIVERED') + (SELECT count(*) FROM clean_orders_all WHERE status = 'CANCELLED') + (SELECT count(*) FROM clean_refunds),
       (SELECT count(*) FROM clean_orders_all) + (SELECT count(*) FROM clean_refunds)
UNION ALL
SELECT 7, 'Refund rows separated to clean_refunds',
       'status = ''REFUNDED'' (negative gmv, -R order_id suffix)',
       (SELECT count(*) FROM clean_refunds),
       'Move to clean_refunds; aggregate by base_order_id before joining',
       (SELECT count(*) FROM clean_orders_all) + (SELECT count(*) FROM clean_refunds),
       (SELECT count(*) FROM clean_orders_all)
UNION ALL
SELECT 8, 'Cancelled orders excluded from metrics',
       'status = ''CANCELLED'' (no delivered_minutes)',
       (SELECT count(*) FROM clean_orders_all WHERE status = 'CANCELLED'),
       'Filter to status = ''DELIVERED'' in clean_orders view',
       (SELECT count(*) FROM clean_orders_all),
       (SELECT count(*) FROM clean_orders)
ORDER BY step_order;
