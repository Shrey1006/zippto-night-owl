-- 03_questions.sql
-- Purpose (M3): Single source of truth answering all 12 business questions from data/questions.md.
-- Every report, dashboard card, and evaluation check reads directly from these SQL views.

-- Individual helper views for ranked / multi-row questions
CREATE OR REPLACE VIEW q02_net_gmv_by_city AS
SELECT
    row_number() OVER (ORDER BY sum(net_gmv) DESC) AS city_rank,
    city,
    count(*) AS orders,
    sum(gmv) AS gmv,
    sum(refund_amount) AS refunds,
    sum(net_gmv) AS net_gmv
FROM order_economics
WHERE since_launch
GROUP BY 1 + 0, city
ORDER BY net_gmv DESC;

CREATE OR REPLACE VIEW q08_night_repeat_rate AS
WITH per_user AS (
    SELECT customer_id, count(*) AS night_orders
    FROM order_economics
    WHERE since_launch AND is_night
    GROUP BY 1
)
SELECT
    count(*) AS users_with_1plus_night_order,
    count(*) FILTER (WHERE night_orders >= 2) AS users_with_2plus_night_orders,
    100.0 * count(*) FILTER (WHERE night_orders >= 2) / count(*) AS night_repeat_rate_pct
FROM per_user;

CREATE OR REPLACE VIEW q12_experiment_night_orders_per_user AS
WITH per_user AS (
    SELECT
        e.customer_id,
        e.experiment_group,
        count(o.order_id) AS night_orders
    FROM raw_experiment_assignment e
    LEFT JOIN order_economics o
        ON e.customer_id = o.customer_id
       AND o.since_launch
       AND o.is_night
    GROUP BY 1, 2
),
grp AS (
    SELECT
        experiment_group,
        count(*) AS assigned_users,
        sum(night_orders) AS total_night_orders,
        avg(night_orders) AS night_orders_per_user
    FROM per_user
    GROUP BY 1
)
SELECT
    t.assigned_users AS free_delivery_users,
    c.assigned_users AS control_users,
    t.total_night_orders AS free_delivery_orders,
    c.total_night_orders AS control_orders,
    t.night_orders_per_user AS free_delivery_orders_per_user,
    c.night_orders_per_user AS control_orders_per_user,
    (t.night_orders_per_user - c.night_orders_per_user) AS abs_lift,
    100.0 * (t.night_orders_per_user - c.night_orders_per_user) / c.night_orders_per_user AS pct_lift
FROM grp t
CROSS JOIN grp c
WHERE t.experiment_group = 'free_delivery'
  AND c.experiment_group = 'control';

-- Unified 12-question answer table (single source of truth)
CREATE OR REPLACE VIEW answer_table AS
SELECT 1 AS q_num,
       'Delivered orders after cleaning (all 16 weeks)' AS question,
       CAST(count(*) AS VARCHAR) AS answer,
       'orders' AS unit,
       'sql/01_clean_orders.sql: SELECT count(*) FROM clean_orders' AS sql_source,
       'Non-test, deduplicated, DELIVERED status only; refund rows kept separately in clean_refunds.' AS assumption
FROM clean_orders

UNION ALL
SELECT 2,
       'Net GMV (GMV minus refunds) by city since launch, ranked',
       (SELECT string_agg(city_rank || '. ' || city || ': Rs. ' || format('{:,.2f}', net_gmv), '; ' ORDER BY city_rank) FROM q02_net_gmv_by_city),
       'INR',
       'sql/03_questions.sql: SELECT * FROM q02_net_gmv_by_city',
       'Refunds attributed to original order timestamp and city via base_order_id; delivered orders >= 2026-09-28 00:00 IST.'

UNION ALL
SELECT 3,
       'Night orders as % of all orders since launch',
       format('{:.2f}', 100.0 * count(*) FILTER (WHERE is_night) / count(*)) || '%',
       '%',
       'sql/02_unit_economics.sql: order_economics WHERE since_launch',
       'Night = 00:00 <= IST hour < 04:00; delivered orders >= 2026-09-28 00:00 IST.'
FROM order_economics WHERE since_launch

UNION ALL
SELECT 4,
       'Average order value (GMV) for night and day since launch',
       'Night: Rs. ' || format('{:,.2f}', max(aov) FILTER (WHERE day_night = 'night'))
           || '; Day: Rs. ' || format('{:,.2f}', max(aov) FILTER (WHERE day_night = 'day')),
       'INR/order',
       'sql/02_unit_economics.sql: SELECT day_night, aov FROM ue_summary_day_night',
       'Gross GMV before discounts/refunds on cleaned delivered orders >= 2026-09-28 00:00 IST.'
FROM ue_summary_day_night

UNION ALL
SELECT 5,
       'On-time % (within promised minutes) for night and day since launch',
       'Night: ' || format('{:.2f}', max(on_time_pct) FILTER (WHERE day_night = 'night'))
           || '%; Day: ' || format('{:.2f}', max(on_time_pct) FILTER (WHERE day_night = 'day')) || '%',
       '%',
       'sql/02_unit_economics.sql: SELECT day_night, on_time_pct FROM ue_summary_day_night',
       'Inclusive boundary: delivered_minutes <= promised_minutes.'
FROM ue_summary_day_night

UNION ALL
SELECT 6,
       'Contribution margin per order for night and day since launch',
       'Night: Rs. ' || format('{:,.2f}', max(cm_per_order) FILTER (WHERE day_night = 'night'))
           || '; Day: Rs. ' || format('{:,.2f}', max(cm_per_order) FILTER (WHERE day_night = 'day')),
       'INR/order',
       'sql/02_unit_economics.sql: SELECT day_night, cm_per_order FROM ue_summary_day_night',
       'Option B: Net rev = 0.22*(GMV - discount - refund) + delivery_fee; night store cost Rs.2,300/store-night across all 896 store-nights.'
FROM ue_summary_day_night

UNION ALL
SELECT 7,
       'City with the most negative contribution margin per night order',
       (SELECT city || ' (Rs. ' || format('{:,.2f}', cm_per_order) || '/order)'
        FROM ue_by_city_day_night WHERE day_night = 'night' ORDER BY cm_per_order ASC LIMIT 1),
       'city (INR/order)',
       'sql/02_unit_economics.sql: ue_by_city_day_night WHERE day_night=''night'' ORDER BY cm_per_order ASC LIMIT 1',
       'Option B margin including city night store-night fixed costs (4 stores x 56 nights x Rs.2,300 per city).'

UNION ALL
SELECT 8,
       'Night repeat rate (% of night customers with 2+ night orders since launch)',
       format('{:.2f}', night_repeat_rate_pct) || '% (' || users_with_2plus_night_orders || ' / ' || users_with_1plus_night_order || ')',
       '%',
       'sql/03_questions.sql: SELECT * FROM q08_night_repeat_rate',
       'Denominator = unique customers with >=1 cleaned delivered night order since 2026-09-28 IST.'
FROM q08_night_repeat_rate

UNION ALL
SELECT 9,
       'Refund rate (refunded GMV / GMV) for night and day since launch',
       'Night: ' || format('{:.2f}', max(refund_rate_pct) FILTER (WHERE day_night = 'night'))
           || '%; Day: ' || format('{:.2f}', max(refund_rate_pct) FILTER (WHERE day_night = 'day')) || '%',
       '%',
       'sql/02_unit_economics.sql: SELECT day_night, refund_rate_pct FROM ue_summary_day_night',
       'Deduplicated refunds attributed to original order time; ratio of sum(refund_amount) / sum(gmv).'
FROM ue_summary_day_night

UNION ALL
SELECT 10,
       'Duplicate order rows removed',
       (SELECT sum(total_duplicate_rows) FILTER (WHERE NOT is_test) || ' non-test ('
               || sum(total_duplicate_rows) FILTER (WHERE NOT is_test AND status = 'DELIVERED') || ' delivered, '
               || sum(total_duplicate_rows) FILTER (WHERE NOT is_test AND status = 'CANCELLED') || ' cancelled, '
               || sum(total_duplicate_rows) FILTER (WHERE NOT is_test AND status = 'REFUNDED') || ' refunded; '
               || sum(total_duplicate_rows) || ' incl. 17 test dupes)'
        FROM dq_duplicate_breakdown),
       'rows',
       'sql/01_clean_orders.sql: SELECT * FROM dq_duplicate_breakdown',
       'After UTC->IST & city normalisation; refund rows deduped separately from base orders (not counted as base-order dups).'

UNION ALL
SELECT 11,
       'Raw rows with timestamps stamped in UTC',
       CAST(utc_rows_by_suffix_z AS VARCHAR),
       'rows',
       'sql/00_load_raw.sql: SELECT * FROM dq_utc_audit',
       'Raw orders.csv before cleaning/dedup; ends_with(created_at,''Z''), 100% match with source_system=''legacy_pos''.'
FROM dq_utc_audit

UNION ALL
SELECT 12,
       'Experiment: night orders per assigned user (free delivery vs control) & % lift',
       'Free delivery: ' || format('{:.4f}', free_delivery_orders_per_user)
           || '; Control: ' || format('{:.4f}', control_orders_per_user)
           || '; Lift: +' || format('{:.2f}', pct_lift) || '%',
       'orders/user (%)',
       'sql/03_questions.sql: SELECT * FROM q12_experiment_night_orders_per_user',
       'ITT across all 42,000 assigned users (21,098 treatment, 20,902 control), including zero-order users.'
FROM q12_experiment_night_orders_per_user

ORDER BY q_num;
