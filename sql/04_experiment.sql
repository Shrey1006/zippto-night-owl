-- 04_experiment.sql
-- Purpose (M4): Intention-to-treat (ITT) tables for the free-delivery night experiment.
-- Unit of analysis: assigned user (all 42,000 users in experiment_assignment.csv,
-- including users with 0 orders).

-- Step 1: User-level table combining assignment, demographics, pre-launch baseline,
-- and post-launch outcomes (night & day).
CREATE OR REPLACE TABLE exp_user_metrics AS
WITH pre AS (
    SELECT
        customer_id,
        count(*) AS pre_day_orders,
        sum(gmv) AS pre_day_gmv,
        sum(contribution_margin) AS pre_day_cm
    FROM order_economics
    WHERE NOT since_launch
    GROUP BY 1
),
post_night AS (
    SELECT
        customer_id,
        count(*) AS post_night_orders,
        sum(gmv) AS post_night_gmv,
        sum(net_gmv) AS post_night_net_gmv,
        sum(net_revenue) AS post_night_net_rev,
        sum(contribution_margin) AS post_night_cm,
        sum(contribution_margin_opt_a) AS post_night_cm_opt_a,
        sum(contribution_margin_opt_c) AS post_night_cm_opt_c,
        sum(delivery_fee) AS post_night_delivery_fee,
        sum(discount) AS post_night_discount,
        sum(refund_amount) AS post_night_refunds,
        sum(CASE WHEN is_on_time THEN 1 ELSE 0 END) AS post_night_on_time_orders
    FROM order_economics
    WHERE since_launch AND is_night
    GROUP BY 1
),
post_day AS (
    SELECT
        customer_id,
        count(*) AS post_day_orders,
        sum(gmv) AS post_day_gmv,
        sum(contribution_margin) AS post_day_cm
    FROM order_economics
    WHERE since_launch AND NOT is_night
    GROUP BY 1
)
SELECT
    e.customer_id,
    e.experiment_group,
    e.assigned_at,
    c.city,
    c.signup_date,
    datediff('day', c.signup_date, DATE '2026-09-28') AS tenure_days_at_launch,
    -- Pre-launch baseline (weeks 1..8; all day orders)
    coalesce(pre.pre_day_orders, 0) AS pre_day_orders,
    (coalesce(pre.pre_day_orders, 0) > 0)::INTEGER AS pre_converted,
    coalesce(pre.pre_day_gmv, 0.0) AS pre_day_gmv,
    coalesce(pre.pre_day_cm, 0.0) AS pre_day_cm,
    -- Post-launch night outcomes (weeks 9..16)
    coalesce(pn.post_night_orders, 0) AS post_night_orders,
    (coalesce(pn.post_night_orders, 0) > 0)::INTEGER AS night_converted,
    (coalesce(pn.post_night_orders, 0) >= 2)::INTEGER AS night_repeat_flag,
    coalesce(pn.post_night_gmv, 0.0) AS post_night_gmv,
    coalesce(pn.post_night_net_gmv, 0.0) AS post_night_net_gmv,
    coalesce(pn.post_night_net_rev, 0.0) AS post_night_net_rev,
    coalesce(pn.post_night_cm, 0.0) AS post_night_cm,
    coalesce(pn.post_night_cm_opt_a, 0.0) AS post_night_cm_opt_a,
    coalesce(pn.post_night_cm_opt_c, 0.0) AS post_night_cm_opt_c,
    coalesce(pn.post_night_delivery_fee, 0.0) AS post_night_delivery_fee,
    coalesce(pn.post_night_discount, 0.0) AS post_night_discount,
    coalesce(pn.post_night_refunds, 0.0) AS post_night_refunds,
    coalesce(pn.post_night_on_time_orders, 0) AS post_night_on_time_orders,
    -- Post-launch day outcomes (weeks 9..16; used for spillover / halo check)
    coalesce(pd.post_day_orders, 0) AS post_day_orders,
    coalesce(pd.post_day_gmv, 0.0) AS post_day_gmv,
    coalesce(pd.post_day_cm, 0.0) AS post_day_cm
FROM raw_experiment_assignment e
JOIN raw_customers c ON e.customer_id = c.customer_id
LEFT JOIN pre ON e.customer_id = pre.customer_id
LEFT JOIN post_night pn ON e.customer_id = pn.customer_id
LEFT JOIN post_day pd ON e.customer_id = pd.customer_id;

-- Step 2: Fee waiver compliance check (post-launch delivered orders)
CREATE OR REPLACE VIEW exp_waiver_compliance AS
SELECT
    experiment_group,
    day_night,
    delivery_fee,
    count(*) AS orders
FROM order_economics
WHERE since_launch
GROUP BY 1, 2, 3
ORDER BY 2 DESC, 1, 3;

-- Step 3: Weekly experiment lift (weeks 9..16) to test for novelty effect
CREATE OR REPLACE VIEW exp_weekly_lift AS
WITH weeks AS (
    SELECT unnest(range(9, 17)) AS week_num
),
user_week AS (
    SELECT
        e.customer_id,
        e.experiment_group,
        w.week_num,
        count(o.order_id) AS night_orders,
        coalesce(sum(o.gmv), 0.0) AS night_gmv,
        coalesce(sum(o.contribution_margin), 0.0) AS night_cm
    FROM raw_experiment_assignment e
    CROSS JOIN weeks w
    LEFT JOIN order_economics o
        ON e.customer_id = o.customer_id
       AND o.week_num = w.week_num
       AND o.is_night
       AND o.since_launch
    GROUP BY 1, 2, 3
),
agg AS (
    SELECT
        week_num,
        experiment_group,
        count(*) AS assigned_users,
        sum(night_orders) AS total_orders,
        avg(night_orders) AS orders_per_user,
        avg((night_orders > 0)::DOUBLE) AS conversion_rate,
        avg(night_gmv) AS gmv_per_user,
        avg(night_cm) AS cm_per_user
    FROM user_week
    GROUP BY 1, 2
)
SELECT
    t.week_num,
    t.total_orders AS treat_orders,
    c.total_orders AS ctrl_orders,
    t.orders_per_user AS treat_orders_per_user,
    c.orders_per_user AS ctrl_orders_per_user,
    (t.orders_per_user - c.orders_per_user) AS abs_lift_orders_per_user,
    100.0 * (t.orders_per_user - c.orders_per_user) / nullif(c.orders_per_user, 0) AS pct_lift_orders_per_user,
    100.0 * t.conversion_rate AS treat_conv_pct,
    100.0 * c.conversion_rate AS ctrl_conv_pct,
    t.cm_per_user AS treat_cm_per_user,
    c.cm_per_user AS ctrl_cm_per_user
FROM agg t
JOIN agg c
    ON t.week_num = c.week_num
   AND t.experiment_group = 'free_delivery'
   AND c.experiment_group = 'control'
ORDER BY t.week_num;

-- Step 4: Pre-launch city balance check
CREATE OR REPLACE VIEW exp_city_balance AS
SELECT
    city,
    count(*) FILTER (WHERE experiment_group = 'free_delivery') AS free_delivery_users,
    count(*) FILTER (WHERE experiment_group = 'control') AS control_users,
    100.0 * count(*) FILTER (WHERE experiment_group = 'free_delivery') / count(*) AS treat_share_pct
FROM exp_user_metrics
GROUP BY 1
ORDER BY 1;
