"""Phase 1 runner: executes sql/00_load_raw.sql and sql/01_clean_orders.sql
and prints all data quality audit tables.
"""

from src.db import build_db


def print_query(con, title: str, query: str) -> None:
    """Run a SELECT query and print it as a simple readable table (like stdout logging in C++)."""
    print(f"\n=== {title} ===")
    rel = con.execute(query)
    cols = [d[0] for d in rel.description]
    rows = rel.fetchall()
    print(" | ".join(cols))
    print("-" * max(40, len(" | ".join(cols))))
    for row in rows:
        print(" | ".join(str(v) for v in row))


def main() -> None:
    con = build_db(max_sql_prefix="01")

    print_query(con, "Q11: UTC Timestamp Audit (RAW data before dedup/cleaning)",
                "SELECT * FROM dq_utc_audit")
    print_query(con, "City Normalisation Mapping",
                "SELECT * FROM dq_city_mapping")
    print_query(con, "Duplicate Breakdown (exact raw vs near/disguised vs conflicts)",
                "SELECT * FROM dq_duplicate_breakdown")
    print_query(con, "Total Duplicate Summary (Q10 candidate scopes)",
                """
                SELECT
                    sum(total_duplicate_rows) FILTER (WHERE NOT is_test) AS non_test_all_dups,
                    sum(total_duplicate_rows) FILTER (WHERE NOT is_test AND status = 'DELIVERED') AS non_test_delivered_dups,
                    sum(total_duplicate_rows) FILTER (WHERE NOT is_test AND status IN ('DELIVERED','CANCELLED')) AS non_test_order_dups_excl_refunds,
                    sum(total_duplicate_rows) AS all_raw_dups_incl_test
                FROM dq_duplicate_breakdown
                """)
    print_query(con, "Refund Integrity Checks",
                "SELECT * FROM dq_refund_checks")
    print_query(con, "Anomaly & Referential Integrity Checks",
                "SELECT * FROM dq_anomaly_checks")
    print_query(con, "Phase 1 Audit Summary Table",
                "SELECT * FROM dq_audit_summary")
    print_query(con, "Final Clean Counts (sanity check)",
                """
                SELECT
                    (SELECT count(*) FROM clean_orders) AS clean_delivered_orders,
                    (SELECT count(DISTINCT order_id) FROM clean_orders) AS distinct_delivered_ids,
                    (SELECT count(*) FROM clean_refunds) AS clean_refunds,
                    (SELECT count(DISTINCT base_order_id) FROM clean_refunds) AS distinct_refunded_orders,
                    (SELECT count(*) FROM clean_orders_all WHERE status = 'CANCELLED') AS clean_cancelled_orders
                """)

    # Hard assertions (like assert() in C++ debug builds)
    utc_disagree = con.execute("SELECT rule_disagreements FROM dq_utc_audit").fetchone()[0]
    assert utc_disagree == 0, f"UTC rules disagreed on {utc_disagree} rows"
    val_conflicts = con.execute("SELECT coalesce(sum(value_conflicts), 0) FROM dq_duplicate_breakdown").fetchone()[0]
    assert val_conflicts == 0, f"Found {val_conflicts} value conflicts inside duplicate order_ids"
    n_rows, n_ids = con.execute("SELECT count(*), count(DISTINCT order_id) FROM clean_orders").fetchone()
    assert n_rows == n_ids, "clean_orders still has duplicate order_id!"
    orphans = con.execute("SELECT orphan_refunds_vs_clean_delivered FROM dq_refund_checks").fetchone()[0]
    assert orphans == 0, f"Found {orphans} orphan refunds!"
    clean_ref_gt = con.execute("SELECT clean_refund_gt_gmv FROM dq_refund_checks").fetchone()[0]
    assert clean_ref_gt == 0, f"Found {clean_ref_gt} cleaned refunds larger than GMV!"
    print("\nALL PHASE 1 ASSERTIONS PASSED.")


if __name__ == "__main__":
    main()
