-- 00_load_raw.sql
-- Purpose: Load all raw CSV files WITHOUT modifying raw files.
-- Critical rule (M1): orders.csv is loaded with all_varchar=true so DuckDB
-- does NOT auto-coerce timestamps, booleans, or numbers before we audit them.

CREATE OR REPLACE VIEW raw_orders AS
SELECT *
FROM read_csv_auto('data/orders.csv', all_varchar = true);

CREATE OR REPLACE VIEW raw_customers AS
SELECT
    customer_id,
    city,
    TRY_CAST(signup_date AS DATE) AS signup_date
FROM read_csv_auto('data/customers.csv');

CREATE OR REPLACE VIEW raw_stores AS
SELECT
    store_id,
    city,
    CAST(night_enabled AS BOOLEAN) AS night_enabled
FROM read_csv_auto('data/stores.csv');

CREATE OR REPLACE VIEW raw_riders AS
SELECT
    rider_id,
    city
FROM read_csv_auto('data/riders.csv');

CREATE OR REPLACE VIEW raw_experiment_assignment AS
SELECT
    customer_id,
    experiment_group,
    TRY_CAST(assigned_at AS DATE) AS assigned_at
FROM read_csv_auto('data/experiment_assignment.csv');

CREATE OR REPLACE VIEW cost_rider_by_hour AS
SELECT
    CAST(hour AS INTEGER) AS hour,
    CAST(rider_cost_per_order AS DOUBLE) AS rider_cost_per_order
FROM read_csv_auto('data/cost_rider_by_hour.csv');

CREATE OR REPLACE VIEW cost_sheet AS
SELECT
    CAST(gross_margin_on_goods AS DOUBLE) AS gross_margin_on_goods,
    CAST(packaging_cost_per_order AS DOUBLE) AS packaging_cost_per_order,
    CAST(night_store_cost_per_store_per_night_inr AS DOUBLE) AS night_store_cost_per_store_per_night_inr,
    notes
FROM read_json_auto('data/cost_sheet.json');

-- Q11: Count UTC-stamped rows on RAW data before ANY normalisation or deduplication.
-- Rule: created_at ends with 'Z' (ISO-8601 UTC marker). Cross-checked against source_system = 'legacy_pos'.
CREATE OR REPLACE VIEW dq_utc_audit AS
SELECT
    count(*) AS total_raw_rows,
    count(*) FILTER (WHERE ends_with(created_at, 'Z')) AS utc_rows_by_suffix_z,
    count(*) FILTER (WHERE source_system = 'legacy_pos') AS utc_rows_by_source_system,
    count(*) FILTER (WHERE ends_with(created_at, 'Z') != (source_system = 'legacy_pos')) AS rule_disagreements
FROM raw_orders;
