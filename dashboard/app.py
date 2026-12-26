"""Phase 5 (M5) + Bonus Q3: Zippto Night Owl Streamlit Dashboard.

One source of truth: reads directly from DuckDB views built by sql/00..05.sql.
Run locally:
    streamlit run dashboard/app.py
"""

from __future__ import annotations

import json
import re
import sys
from pathlib import Path

import pandas as pd
import plotly.express as px
import plotly.graph_objects as go
import streamlit as st

# Ensure project root is importable when running `streamlit run dashboard/app.py`
PROJECT_ROOT = Path(__file__).resolve().parent.parent
if str(PROJECT_ROOT) not in sys.path:
    sys.path.insert(0, str(PROJECT_ROOT))

from src.db import build_db

st.set_page_config(page_title="Zippto Night Owl — Analytics", page_icon="🌙", layout="wide")


@st.cache_resource(show_spinner="Loading DuckDB views from sql/...")
def get_connection():
    """Build DuckDB database once per Streamlit server process (singleton cache)."""
    return build_db(db_path=":memory:", max_sql_prefix="05")


@st.cache_data(show_spinner=False)
def load_json_report(filename: str) -> dict | None:
    path = PROJECT_ROOT / "reports" / filename
    if path.exists():
        return json.loads(path.read_text(encoding="utf-8"))
    return None


@st.cache_data(show_spinner="Querying order_economics...")
def load_base_orders() -> pd.DataFrame:
    con = get_connection()
    return con.execute(
        """
        SELECT
            order_id, customer_id, store_id, city, week_num, order_date_ist,
            order_hour_ist, day_night, is_night, since_launch, experiment_group,
            gmv, discount, refund_amount, net_gmv, delivery_fee, net_revenue,
            rider_cost, packaging_cost, store_cost_allocated, contribution_margin,
            is_on_time, is_refunded
        FROM order_economics
        """
    ).fetchdf()


@st.cache_data(show_spinner=False)
def load_answer_table() -> pd.DataFrame:
    con = get_connection()
    return con.execute("SELECT q_num, question, answer, unit, assumption FROM answer_table ORDER BY q_num").fetchdf()


@st.cache_data(show_spinner=False)
def load_waterfall() -> pd.DataFrame:
    con = get_connection()
    return con.execute("SELECT * FROM ue_waterfall ORDER BY day_night DESC, line_order").fetchdf()


def is_safe_readonly_sql(query: str) -> tuple[bool, str]:
    """Allow strictly single read-only SELECT / WITH queries (no writes, no filesystem ops)."""
    cleaned = re.sub(r"--.*?$", "", query, flags=re.MULTILINE)
    cleaned = re.sub(r"/\*.*?\*/", "", cleaned, flags=re.DOTALL).strip()
    if not cleaned:
        return False, "Query is empty."
    # Strip trailing semicolon then disallow multiple statements
    if cleaned.endswith(";"):
        cleaned = cleaned[:-1].strip()
    if ";" in cleaned:
        return False, "Only a single read-only SQL statement is allowed."
    first_word = cleaned.split(None, 1)[0].upper()
    if first_word not in {"SELECT", "WITH"}:
        return False, "Only SELECT or WITH read-only queries are allowed."
    forbidden = re.compile(
        r"\b(INSERT|UPDATE|DELETE|DROP|CREATE|ALTER|TRUNCATE|REPLACE|ATTACH|DETACH|COPY|EXPORT|IMPORT|PRAGMA|CALL|READ_CSV|READ_PARQUET|READ_JSON)\b",
        re.IGNORECASE,
    )
    match = forbidden.search(cleaned)
    if match:
        return False, f"Keyword '{match.group(0).upper()}' is blocked in read-only mode."
    return True, cleaned


def compute_kpis(df: pd.DataFrame) -> dict:
    orders = len(df)
    gmv = float(df["gmv"].sum())
    net_gmv = float(df["net_gmv"].sum())
    aov = gmv / orders if orders else 0.0
    total_cm = float(df["contribution_margin"].sum())
    cm_per_order = total_cm / orders if orders else 0.0
    on_time_pct = 100.0 * float(df["is_on_time"].mean()) if orders else 0.0
    refund_rate = 100.0 * float(df["refund_amount"].sum()) / gmv if gmv else 0.0
    user_counts = df.groupby("customer_id").size()
    repeat_users = int((user_counts >= 2).sum())
    total_users = int(len(user_counts))
    repeat_pct = 100.0 * repeat_users / total_users if total_users else 0.0
    store_cost = float(df["store_cost_allocated"].sum())
    return {
        "orders": orders,
        "gmv": gmv,
        "net_gmv": net_gmv,
        "aov": aov,
        "total_cm": total_cm,
        "cm_per_order": cm_per_order,
        "on_time_pct": on_time_pct,
        "refund_rate": refund_rate,
        "repeat_pct": repeat_pct,
        "repeat_users": repeat_users,
        "total_users": total_users,
        "store_cost": store_cost,
    }


def main() -> None:
    st.title("🌙 Zippto Night Owl — Unit Economics & Experiment Dashboard")
    st.caption("Single source of truth: DuckDB SQL views built from `sql/00_load_raw.sql` through `sql/05_bonus.sql` (no hardcoded metrics).")

    df_all = load_base_orders()

    # Sidebar filters
    st.sidebar.header("Filters")
    period = st.sidebar.radio(
        "Time period",
        ["Since Launch (Weeks 9–16)", "All 16 Weeks", "Pre-Launch (Weeks 1–8)"],
        index=0,
    )
    if period == "Since Launch (Weeks 9–16)":
        wk_min, wk_max = 9, 16
        df_period = df_all[df_all["since_launch"]]
    elif period == "Pre-Launch (Weeks 1–8)":
        wk_min, wk_max = 1, 8
        df_period = df_all[~df_all["since_launch"]]
    else:
        wk_min, wk_max = 1, 16
        df_period = df_all

    week_range = st.sidebar.slider("Week range", min_value=wk_min, max_value=wk_max, value=(wk_min, wk_max))

    all_cities = sorted(df_all["city"].unique().tolist())
    sel_cities = st.sidebar.multiselect("City", options=all_cities, default=all_cities)

    sel_bands = st.sidebar.multiselect("Hour band", options=["night", "day"], default=["night", "day"])

    all_groups = sorted(df_all["experiment_group"].dropna().unique().tolist())
    sel_groups = st.sidebar.multiselect("Experiment group", options=all_groups, default=all_groups)

    df_filt = df_period[
        (df_period["week_num"] >= week_range[0])
        & (df_period["week_num"] <= week_range[1])
        & (df_period["city"].isin(sel_cities))
        & (df_period["day_night"].isin(sel_bands))
        & (df_period["experiment_group"].isin(sel_groups))
    ]

    # Required explicit on-screen definitions for repeat rate & store cost under filters
    with st.expander("ℹ️ How Repeat Rate and Night Store Cost behave under filters", expanded=True):
        st.markdown(
            """
            - **Repeat Rate:** `% of unique customers with ≥ 2 delivered orders *within the currently filtered slice*`. Narrowing to fewer weeks, one hour band, or one city reduces repeat rate relative to the full 8-week night window.
            - **Night Store Cost:** Fixed at **₹2,300 per night-enabled store per night** (`16 stores × 56 nights = 896 store-nights = ₹20,60,800`). Cost is pre-allocated per order (`₹2,300 / delivered_night_orders_in_that_store_night`) *before* filtering, so filtering by experiment group or hour shows that slice's exact proportional share of fixed cost. (All 896 store-nights had ≥1 delivered order, so zero-order residual cost is ₹0.)
            - **Contribution Margin (Option B):** `0.22 × (GMV − discount − refund) + delivery_fee − rider_cost − packaging_cost − store_cost_allocated`.
            """
        )

    if df_filt.empty:
        st.warning("No orders match the current filter selection. Please broaden at least one filter in the sidebar.")
        st.stop()

    k = compute_kpis(df_filt)

    c1, c2, c3, c4, c5, c6 = st.columns(6)
    c1.metric("Delivered Orders", f"{k['orders']:,}")
    c2.metric("Gross GMV", f"₹{k['gmv']/1e6:,.1f}M", help=f"Gross GMV: ₹{k['gmv']:,.0f} | Net GMV: ₹{k['net_gmv']:,.0f}")
    c3.metric("AOV (GMV)", f"₹{k['aov']:,.2f}")
    c4.metric("Margin / Order", f"₹{k['cm_per_order']:,.2f}", help=f"Total CM: ₹{k['total_cm']:,.0f} | Store cost in slice: ₹{k['store_cost']:,.0f}")
    c5.metric("Repeat Rate", f"{k['repeat_pct']:.2f}%", help=f"{k['repeat_users']:,} / {k['total_users']:,} users in slice")
    c6.metric("On-Time %", f"{k['on_time_pct']:.2f}%", help=f"Refund rate: {k['refund_rate']:.2f}%")

    tab1, tab2, tab3, tab4, tab5 = st.tabs([
        "Overview & Waterfall",
        "Drill-Down (City → Store → Hour)",
        "Experiment (M4)",
        "Bonus: Halo & Forecast",
        "Ask the Data (SQL)",
    ])

    with tab1:
        col_a, col_b = st.columns([1.2, 1])
        with col_a:
            st.subheader("Per-Order Unit Economics Waterfall (Since Launch)")
            wf = load_waterfall()
            wf_choice = st.radio("Band", ["night", "day"], horizontal=True, key="wf_band")
            wfs = wf[(wf["day_night"] == wf_choice) & (wf["line_item"].isin([
                "Net Revenue (22% of net goods + fee)",
                "Rider Cost",
                "Packaging Cost",
                "Night Store Cost",
                "Contribution Margin",
            ]))].copy()
            measures = [
                "absolute" if "Net Revenue" in x else ("total" if "Contribution" in x else "relative")
                for x in wfs["line_item"]
            ]
            fig = go.Figure(go.Waterfall(
                orientation="v",
                measure=measures,
                x=["Net Revenue", "Rider Cost", "Packaging", "Night Store Cost", "Contribution Margin"],
                y=wfs["per_order_inr"].tolist(),
                text=[f"₹{v:,.2f}" for v in wfs["per_order_inr"]],
                textposition="outside",
                increasing={"marker": {"color": "#2ecc71"}},
                decreasing={"marker": {"color": "#e74c3c"}},
                totals={"marker": {"color": "#3498db"}},
            ))
            fig.update_layout(height=380, margin=dict(t=20, b=20), yaxis_title="INR per order")
            st.plotly_chart(fig, use_container_width=True)

        with col_b:
            st.subheader("Filtered Slice by City")
            city_tbl = (
                df_filt.groupby("city", as_index=False)
                .agg(
                    orders=("order_id", "count"),
                    net_gmv=("net_gmv", "sum"),
                    aov=("gmv", "mean"),
                    store_cost=("store_cost_allocated", "sum"),
                    total_cm=("contribution_margin", "sum"),
                    on_time_pct=("is_on_time", lambda s: 100.0 * s.mean()),
                )
            )
            city_tbl["cm_per_order"] = city_tbl["total_cm"] / city_tbl["orders"]
            fig_city = px.bar(
                city_tbl.sort_values("cm_per_order"),
                x="city",
                y="cm_per_order",
                color="cm_per_order",
                color_continuous_scale=["#e74c3c", "#f1c40f", "#2ecc71"],
                text=city_tbl.sort_values("cm_per_order")["cm_per_order"].map(lambda x: f"₹{x:,.2f}"),
                title="Contribution Margin per Order by City (Filtered)",
            )
            fig_city.update_traces(textposition="outside")
            fig_city.update_layout(height=380, coloraxis_showscale=False, yaxis_title="INR / order")
            st.plotly_chart(fig_city, use_container_width=True)

        st.subheader("The 12 Business Questions (Live from `answer_table`)")
        st.dataframe(load_answer_table(), use_container_width=True, hide_index=True)

    with tab2:
        st.subheader("Hierarchical Drill-Down: City → Store → Hour")
        dd_city = (
            df_filt.groupby("city", as_index=False)
            .agg(
                orders=("order_id", "count"),
                gmv=("gmv", "sum"),
                store_cost=("store_cost_allocated", "sum"),
                total_cm=("contribution_margin", "sum"),
                on_time_pct=("is_on_time", lambda s: 100.0 * s.mean()),
            )
        )
        dd_city["cm_per_order"] = dd_city["total_cm"] / dd_city["orders"]
        st.markdown("**1. City level**")
        st.dataframe(dd_city.sort_values("cm_per_order"), use_container_width=True, hide_index=True)

        chosen_city = st.selectbox("Select city to drill into stores", sorted(dd_city["city"].tolist()))
        df_city = df_filt[df_filt["city"] == chosen_city]
        dd_store = (
            df_city.groupby("store_id", as_index=False)
            .agg(
                orders=("order_id", "count"),
                gmv=("gmv", "sum"),
                store_cost=("store_cost_allocated", "sum"),
                total_cm=("contribution_margin", "sum"),
                on_time_pct=("is_on_time", lambda s: 100.0 * s.mean()),
            )
        )
        dd_store["cm_per_order"] = dd_store["total_cm"] / dd_store["orders"]
        st.markdown(f"**2. Store level — {chosen_city}**")
        st.dataframe(dd_store.sort_values("cm_per_order"), use_container_width=True, hide_index=True)

        chosen_store = st.selectbox("Select store to drill into hours", sorted(dd_store["store_id"].tolist()))
        df_store = df_city[df_city["store_id"] == chosen_store]
        dd_hour = (
            df_store.groupby("order_hour_ist", as_index=False)
            .agg(
                orders=("order_id", "count"),
                net_rev=("net_revenue", "sum"),
                rider_cost=("rider_cost", "sum"),
                store_cost=("store_cost_allocated", "sum"),
                total_cm=("contribution_margin", "sum"),
                on_time_pct=("is_on_time", lambda s: 100.0 * s.mean()),
            )
        )
        dd_hour["cm_per_order"] = dd_hour["total_cm"] / dd_hour["orders"]
        fig_hr = px.bar(
            dd_hour,
            x="order_hour_ist",
            y="cm_per_order",
            color="orders",
            title=f"Hourly CM/Order — {chosen_store} ({chosen_city})",
            labels={"order_hour_ist": "Hour (IST)", "cm_per_order": "CM / Order (INR)"},
        )
        st.plotly_chart(fig_hr, use_container_width=True)
        st.dataframe(dd_hour, use_container_width=True, hide_index=True)

    with tab3:
        exp = load_json_report("experiment_results.json")
        if not exp:
            st.info("Run `python -m src.experiment_stats` to populate experiment results.")
        else:
            srm = exp["srm"]
            ec1, ec2, ec3 = st.columns(3)
            ec1.metric("Assigned Users", f"{exp['sample_sizes']['total']:,}", f"T: {exp['sample_sizes']['free_delivery']:,} / C: {exp['sample_sizes']['control']:,}")
            ec2.metric("SRM p-value", f"{srm['p_value']:.4f}", "OK (no SRM)" if not srm["srm_detected_5pct"] else "SRM Alert!")
            ec3.metric("Fee Waiver Compliance", "100%" if exp["waiver_compliance"]["perfect_compliance"] else "Issues Found")

            st.subheader("Core Post-Launch Night Outcomes (ITT, 42,000 Assigned Users)")
            st.dataframe(pd.DataFrame(exp["core_results"])[
                ["metric", "method", "treat_mean", "ctrl_mean", "abs_diff", "pct_lift", "ci_low", "ci_high", "p_value", "significant_5pct"]
            ], use_container_width=True, hide_index=True)

            st.subheader("Pre-Launch Balance & A/A Check (Weeks 1–8)")
            st.dataframe(pd.DataFrame(exp["pre_aa_checks"])[
                ["metric", "treat_mean", "ctrl_mean", "abs_diff", "ci_low", "ci_high", "p_value"]
            ], use_container_width=True, hide_index=True)

            wk_df = pd.DataFrame(exp["weekly_lift"])
            fig_wk = px.line(
                wk_df,
                x="week_num",
                y="pct_lift_orders_per_user",
                markers=True,
                title="Weekly % Lift in Night Orders / Assigned User (Novelty Check)",
                labels={"week_num": "Week Number (Launch = Wk 9)", "pct_lift_orders_per_user": "% Lift vs Control"},
            )
            fig_wk.add_hline(y=0, line_dash="dash", line_color="gray")
            st.plotly_chart(fig_wk, use_container_width=True)

    with tab4:
        bonus = load_json_report("bonus_results.json")
        if not bonus:
            st.info("Run `python -m src.bonus_analysis` to populate bonus results.")
        else:
            st.subheader("Bonus 1: Day-Order Halo Effect")
            st.caption(bonus["day_halo"]["selection_bias_note"])
            b1, b2 = st.columns(2)
            with b1:
                st.markdown("**Observational (subject to selection bias)**")
                st.dataframe(pd.DataFrame(bonus["day_halo"]["observational"]), use_container_width=True, hide_index=True)
            with b2:
                st.markdown("**Causal ITT (free_delivery vs control)**")
                st.dataframe(pd.DataFrame(bonus["day_halo"]["itt"]), use_container_width=True, hide_index=True)
                st.write(f"ITT DiD p-value: `{bonus['day_halo']['itt_did_p_value']:.4f}`")

            st.subheader("Bonus 2: 4-Week Night Demand Forecast & Backtest")
            bt_df = pd.DataFrame(bonus["forecast"]["backtest_metrics"]).T.reset_index().rename(columns={"index": "model"})
            st.dataframe(bt_df, use_container_width=True, hide_index=True)

            hist = pd.DataFrame(bonus["forecast"]["history_daily"])
            fc = pd.DataFrame(bonus["forecast"]["forecast_daily"])
            fig_fc = go.Figure()
            fig_fc.add_trace(go.Scatter(x=hist["order_date_ist"], y=hist["night_orders"], mode="lines+markers", name="Actual"))
            fig_fc.add_trace(go.Scatter(x=fc["date"], y=fc["pred_night_orders"], mode="lines+markers", name="Forecast (Trend + DoW)"))
            fig_fc.add_trace(go.Scatter(
                x=list(fc["date"]) + list(fc["date"])[::-1],
                y=list(fc["ci_high_95"]) + list(fc["ci_low_95"])[::-1],
                fill="toself",
                fillcolor="rgba(52, 152, 219, 0.15)",
                line=dict(color="rgba(255,255,255,0)"),
                name="95% PI",
            ))
            fig_fc.update_layout(height=400, title="Daily Night Orders: Actuals + 4-Week Forecast", yaxis_title="Night Orders")
            st.plotly_chart(fig_fc, use_container_width=True)

    with tab5:
        st.subheader("Bonus 3: Ask the Data (Read-Only SQL — No API Key Required)")
        presets = {
            "12-question answer table": "SELECT q_num, question, answer, unit FROM answer_table ORDER BY q_num;",
            "Night vs day summary since launch": "SELECT day_night, orders, round(aov,2) AS aov, round(on_time_pct,2) AS on_time_pct, round(cm_per_order,2) AS cm_per_order, round(refund_rate_pct,2) AS refund_rate_pct FROM ue_summary_day_night;",
            "Worst night stores by CM/order": "SELECT city, store_id, count(*) AS night_orders, round(avg(contribution_margin), 2) AS cm_per_order, round(sum(store_cost_allocated), 2) AS store_cost FROM order_economics WHERE since_launch AND is_night GROUP BY 1, 2 ORDER BY cm_per_order ASC LIMIT 10;",
            "Experiment weekly lift": "SELECT * FROM exp_weekly_lift;",
            "Data quality audit summary": "SELECT * FROM dq_audit_summary;",
        }
        chosen = st.selectbox("Pick a preset question or edit the SQL below", list(presets.keys()))
        sql_input = st.text_area("Read-only DuckDB SQL", value=presets[chosen], height=120)
        if st.button("Run Read-Only Query", type="primary"):
            ok, payload = is_safe_readonly_sql(sql_input)
            if not ok:
                st.error(payload)
            else:
                try:
                    con = get_connection()
                    res_df = con.execute(payload).fetchdf()
                    st.success(f"Returned {len(res_df):,} row(s).")
                    st.dataframe(res_df, use_container_width=True, hide_index=True)
                except Exception as exc:
                    st.error(f"SQL error: {exc}")


if __name__ == "__main__":
    main()
