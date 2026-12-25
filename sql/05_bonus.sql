-- 05_bonus.sql
-- Purpose (Phase 8 Bonus):
--   1. Day-order halo check: do night users also order more in the day (vs pre-launch)?
--      Includes BOTH observational comparison (with selection bias warning) and
--      causal ITT experiment check (free_delivery vs control on day orders).
--   2. Daily and weekly night demand time series for 4-week forecasting & backtest.

CREATE OR REPLACE VIEW bonus_day_halo_observational AS
SELECT
    CASE WHEN post_night_orders > 0 THEN 'Night buyer (post-launch)' ELSE 'Day-only / non-night user' END AS cohort,
    count(*) AS users,
    avg(pre_day_orders) AS avg_pre_day_orders,
    avg(post_day_orders) AS avg_post_day_orders,
    avg(post_day_orders - pre_day_orders) AS avg_change_day_orders,
    100.0 * (avg(post_day_orders) - avg(pre_day_orders)) / nullif(avg(pre_day_orders), 0) AS pct_change_vs_pre,
    avg(pre_day_gmv) AS avg_pre_day_gmv,
    avg(post_day_gmv) AS avg_post_day_gmv
FROM exp_user_metrics
GROUP BY 1
ORDER BY 1 DESC;

CREATE OR REPLACE VIEW bonus_day_halo_itt AS
SELECT
    experiment_group,
    count(*) AS users,
    avg(pre_day_orders) AS avg_pre_day_orders,
    avg(post_day_orders) AS avg_post_day_orders,
    avg(post_day_orders - pre_day_orders) AS avg_diff_day_orders,
    avg(post_day_gmv) AS avg_post_day_gmv,
    avg(post_day_cm) AS avg_post_day_cm
FROM exp_user_metrics
GROUP BY 1
ORDER BY 1 DESC;

CREATE OR REPLACE VIEW bonus_daily_night_demand AS
WITH dates AS (
    SELECT CAST(d AS DATE) AS order_date_ist
    FROM generate_series(DATE '2026-09-28', DATE '2026-11-22', INTERVAL 1 DAY) AS t(d)
),
daily AS (
    SELECT
        order_date_ist,
        count(*) AS night_orders,
        sum(gmv) AS night_gmv,
        sum(contribution_margin) AS night_cm
    FROM order_economics
    WHERE since_launch AND is_night
    GROUP BY 1
)
SELECT
    d.order_date_ist,
    CAST(floor(datediff('day', DATE '2026-09-28', d.order_date_ist) / 7) + 9 AS INTEGER) AS week_num,
    dayofweek(d.order_date_ist) AS dow_num,
    dayname(d.order_date_ist) AS dow_name,
    coalesce(x.night_orders, 0) AS night_orders,
    coalesce(x.night_gmv, 0.0) AS night_gmv,
    coalesce(x.night_cm, 0.0) AS night_cm
FROM dates d
LEFT JOIN daily x USING (order_date_ist)
ORDER BY d.order_date_ist;

CREATE OR REPLACE VIEW bonus_weekly_night_demand AS
SELECT
    week_num,
    min(order_date_ist) AS week_start,
    max(order_date_ist) AS week_end,
    sum(night_orders) AS night_orders,
    sum(night_gmv) AS night_gmv,
    sum(night_cm) AS night_cm
FROM bonus_daily_night_demand
GROUP BY 1
ORDER BY 1;
