"""Phase 4 (M4): Statistical analysis of the free-delivery night experiment.

Reads directly from DuckDB views built by sql/04_experiment.sql (single source of truth).
Saves structured results to reports/experiment_results.json for reports and dashboard.

C++ mental model:
- DataFrame ≈ struct-of-arrays (each column is a contiguous vector<double>).
- Vectorized bootstrap uses NumPy arrays to avoid slow Python loops over 42,000 users.
"""

from __future__ import annotations

import json
from pathlib import Path
import numpy as np
import pandas as pd
from scipy import stats

from src.db import build_db, PROJECT_ROOT


def welch_diff_stats(treat: np.ndarray, ctrl: np.ndarray, label: str, metric: str) -> dict:
    """Two-sample Welch t-test (unequal variance) for user-level means."""
    mt, mc = float(treat.mean()), float(ctrl.mean())
    diff = mt - mc
    res = stats.ttest_ind(treat, ctrl, equal_var=False)
    # Welch-Satterthwaite degrees of freedom for 95% CI
    vt, vc = float(treat.var(ddof=1)), float(ctrl.var(ddof=1))
    nt, nc = len(treat), len(ctrl)
    se = float(np.sqrt(vt / nt + vc / nc))
    df_num = (vt / nt + vc / nc) ** 2
    df_den = ((vt / nt) ** 2) / (nt - 1) + ((vc / nc) ** 2) / (nc - 1)
    df = df_num / df_den if df_den > 0 else nt + nc - 2
    t_crit = float(stats.t.ppf(0.975, df))
    ci_low, ci_high = diff - t_crit * se, diff + t_crit * se
    pooled_sd = float(np.sqrt((vt + vc) / 2.0))
    smd = diff / pooled_sd if pooled_sd > 0 else 0.0
    pct_lift = 100.0 * diff / mc if mc != 0 else None
    return {
        "group": label,
        "metric": metric,
        "method": "Welch t-test (user-level)",
        "treat_mean": mt,
        "ctrl_mean": mc,
        "abs_diff": diff,
        "pct_lift": pct_lift,
        "ci_low": ci_low,
        "ci_high": ci_high,
        "p_value": float(res.pvalue),
        "smd": smd,
        "significant_5pct": bool(res.pvalue < 0.05),
    }


def bootstrap_ratio_diff(
    num_t: np.ndarray,
    den_t: np.ndarray,
    num_c: np.ndarray,
    den_c: np.ndarray,
    label: str,
    metric: str,
    n_boot: int = 2000,
    seed: int = 42,
) -> dict:
    """User-level nonparametric bootstrap for ratio metrics (e.g. AOV = sum(gmv)/sum(orders)).

    Resamples USERS with replacement (never individual orders), preserving within-user correlation.
    """
    rng = np.random.default_rng(seed)
    nt, nc = len(num_t), len(num_c)

    obs_t = float(num_t.sum() / den_t.sum())
    obs_c = float(num_c.sum() / den_c.sum())
    obs_diff = obs_t - obs_c

    # Batch resampling keeps RAM modest while staying fast
    diffs = np.empty(n_boot, dtype=np.float64)
    batch = 200
    for start in range(0, n_boot, batch):
        end = min(start + batch, n_boot)
        b = end - start
        idx_t = rng.integers(0, nt, size=(b, nt))
        idx_c = rng.integers(0, nc, size=(b, nc))
        rt = num_t[idx_t].sum(axis=1) / den_t[idx_t].sum(axis=1)
        rc = num_c[idx_c].sum(axis=1) / den_c[idx_c].sum(axis=1)
        diffs[start:end] = rt - rc

    ci_low, ci_high = float(np.percentile(diffs, 2.5)), float(np.percentile(diffs, 97.5))
    # Two-sided bootstrap p-value anchored around 0 under shifted distribution
    centered = diffs - obs_diff
    p_val = float((np.sum(np.abs(centered) >= abs(obs_diff)) + 1) / (n_boot + 1))
    pct_lift = 100.0 * obs_diff / obs_c if obs_c != 0 else None

    return {
        "group": label,
        "metric": metric,
        "method": f"User-level bootstrap ({n_boot} reps)",
        "treat_mean": obs_t,
        "ctrl_mean": obs_c,
        "abs_diff": obs_diff,
        "pct_lift": pct_lift,
        "ci_low": ci_low,
        "ci_high": ci_high,
        "p_value": p_val,
        "smd": None,
        "significant_5pct": bool(p_val < 0.05),
    }


def run_experiment_analysis(save_json: bool = True) -> dict:
    con = build_db(max_sql_prefix="04")
    df = con.execute("SELECT * FROM exp_user_metrics").fetchdf()
    waiver_df = con.execute("SELECT * FROM exp_waiver_compliance").fetchdf()
    weekly_df = con.execute("SELECT * FROM exp_weekly_lift").fetchdf()
    city_bal_df = con.execute("SELECT * FROM exp_city_balance").fetchdf()

    treat = df[df["experiment_group"] == "free_delivery"]
    ctrl = df[df["experiment_group"] == "control"]

    nt, nc = len(treat), len(ctrl)
    # 1. Sample Ratio Mismatch (SRM) chi-square test against 50/50 split
    srm_stat, srm_p = stats.chisquare([nt, nc], f_exp=[(nt + nc) / 2.0, (nt + nc) / 2.0])

    # 2. City balance chi-square test
    contingency = city_bal_df[["free_delivery_users", "control_users"]].to_numpy()
    city_chi2, city_p, _, _ = stats.chi2_contingency(contingency)

    # 3. Pre-launch balance & A/A checks (weeks 1..8)
    aa_checks = [
        welch_diff_stats(treat["pre_day_orders"].to_numpy(), ctrl["pre_day_orders"].to_numpy(), "pre_aa", "Pre-launch orders / user"),
        welch_diff_stats(treat["pre_converted"].to_numpy(), ctrl["pre_converted"].to_numpy(), "pre_aa", "Pre-launch conversion rate"),
        welch_diff_stats(treat["pre_day_gmv"].to_numpy(), ctrl["pre_day_gmv"].to_numpy(), "pre_aa", "Pre-launch GMV / user (INR)"),
        welch_diff_stats(treat["pre_day_cm"].to_numpy(), ctrl["pre_day_cm"].to_numpy(), "pre_aa", "Pre-launch CM / user (INR)"),
        bootstrap_ratio_diff(
            treat["pre_day_gmv"].to_numpy(), treat["pre_day_orders"].to_numpy(),
            ctrl["pre_day_gmv"].to_numpy(), ctrl["pre_day_orders"].to_numpy(),
            "pre_aa", "Pre-launch AOV (INR/order)", n_boot=1500, seed=101,
        ),
        welch_diff_stats(treat["tenure_days_at_launch"].to_numpy(), ctrl["tenure_days_at_launch"].to_numpy(), "pre_aa", "Tenure at launch (days)"),
    ]

    # 4. Core post-launch night experiment outcomes (weeks 9..16, ITT)
    core_results = [
        welch_diff_stats(treat["night_converted"].to_numpy(), ctrl["night_converted"].to_numpy(), "post_night", "Night conversion rate (any order)"),
        welch_diff_stats(treat["post_night_orders"].to_numpy(), ctrl["post_night_orders"].to_numpy(), "post_night", "Night orders / assigned user (Q12)"),
        welch_diff_stats(treat["post_night_gmv"].to_numpy(), ctrl["post_night_gmv"].to_numpy(), "post_night", "Night GMV / assigned user (INR)"),
        welch_diff_stats(treat["post_night_cm"].to_numpy(), ctrl["post_night_cm"].to_numpy(), "post_night", "Night CM / assigned user (INR, Opt B)"),
        bootstrap_ratio_diff(
            treat["post_night_gmv"].to_numpy(), treat["post_night_orders"].to_numpy(),
            ctrl["post_night_gmv"].to_numpy(), ctrl["post_night_orders"].to_numpy(),
            "post_night", "Night AOV (INR/order)", n_boot=2000, seed=42,
        ),
        bootstrap_ratio_diff(
            treat["post_night_cm"].to_numpy(), treat["post_night_orders"].to_numpy(),
            ctrl["post_night_cm"].to_numpy(), ctrl["post_night_orders"].to_numpy(),
            "post_night", "Night CM / order (INR, Opt B)", n_boot=2000, seed=43,
        ),
        bootstrap_ratio_diff(
            treat["post_night_cm_opt_a"].to_numpy(), treat["post_night_orders"].to_numpy(),
            ctrl["post_night_cm_opt_a"].to_numpy(), ctrl["post_night_orders"].to_numpy(),
            "post_night", "Night CM / order (INR, Opt A)", n_boot=1500, seed=44,
        ),
        bootstrap_ratio_diff(
            treat["night_repeat_flag"].to_numpy(), treat["night_converted"].to_numpy(),
            ctrl["night_repeat_flag"].to_numpy(), ctrl["night_converted"].to_numpy(),
            "post_night", "Night repeat rate (2+ | 1+ orders)", n_boot=2000, seed=45,
        ),
    ]

    # Note: store fixed cost is city/store-night fixed, so compare per-user night CM net of order-allocated store cost.
    # Also check day-order spillover (ITT)
    day_spillover = welch_diff_stats(
        treat["post_day_orders"].to_numpy(),
        ctrl["post_day_orders"].to_numpy(),
        "post_day",
        "Day orders / assigned user (post-launch)",
    )

    # 5. Weekly lift trend (novelty effect check)
    weeks = weekly_df["week_num"].to_numpy(dtype=float)
    pct_lifts = weekly_df["pct_lift_orders_per_user"].to_numpy(dtype=float)
    lin = stats.linregress(weeks, pct_lifts)

    # 6. Waiver compliance check
    t_night_bad = int(waiver_df[(waiver_df["experiment_group"] == "free_delivery") & (waiver_df["day_night"] == "night") & (waiver_df["delivery_fee"] != 0.0)]["orders"].sum())
    c_night_bad = int(waiver_df[(waiver_df["experiment_group"] == "control") & (waiver_df["day_night"] == "night") & (waiver_df["delivery_fee"] != 25.0)]["orders"].sum())
    day_bad = int(waiver_df[(waiver_df["day_night"] == "day") & (waiver_df["delivery_fee"] != 15.0)]["orders"].sum())

    results = {
        "sample_sizes": {"free_delivery": nt, "control": nc, "total": nt + nc},
        "srm": {
            "treat_share_pct": 100.0 * nt / (nt + nc),
            "chi2_stat": float(srm_stat),
            "p_value": float(srm_p),
            "srm_detected_5pct": bool(srm_p < 0.05),
        },
        "city_balance": {
            "chi2_stat": float(city_chi2),
            "p_value": float(city_p),
            "balanced_5pct": bool(city_p >= 0.05),
            "table": city_bal_df.to_dict(orient="records"),
        },
        "waiver_compliance": {
            "treat_night_nonzero_fee_orders": t_night_bad,
            "ctrl_night_non25_fee_orders": c_night_bad,
            "day_non15_fee_orders": day_bad,
            "perfect_compliance": bool(t_night_bad == 0 and c_night_bad == 0 and day_bad == 0),
            "table": waiver_df.to_dict(orient="records"),
        },
        "pre_aa_checks": aa_checks,
        "core_results": core_results,
        "day_spillover_itt": day_spillover,
        "weekly_lift": weekly_df.to_dict(orient="records"),
        "novelty_trend": {
            "slope_pct_pts_per_week": float(lin.slope),
            "r_value": float(lin.rvalue),
            "p_value": float(lin.pvalue),
            "week9_pct_lift": float(pct_lifts[0]),
            "week16_pct_lift": float(pct_lifts[-1]),
        },
    }

    if save_json:
        out_path = PROJECT_ROOT / "reports" / "experiment_results.json"
        out_path.parent.mkdir(parents=True, exist_ok=True)
        out_path.write_text(json.dumps(results, indent=2), encoding="utf-8")

    return results


def main() -> None:
    res = run_experiment_analysis(save_json=True)
    print("=== SRM Test ===")
    print(res["srm"])
    print("\n=== City Balance ===")
    print(f"chi2={res['city_balance']['chi2_stat']:.4f}, p={res['city_balance']['p_value']:.4f}")
    print("\n=== Waiver Compliance ===")
    print(f"perfect={res['waiver_compliance']['perfect_compliance']}")
    print("\n=== Pre-Period A/A & Balance Checks ===")
    for r in res["pre_aa_checks"]:
        print(f"  {r['metric']}: T={r['treat_mean']:.4f}, C={r['ctrl_mean']:.4f}, diff={r['abs_diff']:+.4f}, 95%CI=[{r['ci_low']:+.4f}, {r['ci_high']:+.4f}], p={r['p_value']:.4g}")
    print("\n=== Post-Launch Night ITT Results ===")
    for r in res["core_results"]:
        lift_str = f"{r['pct_lift']:+.2f}%" if r["pct_lift"] is not None else "n/a"
        print(f"  {r['metric']}: T={r['treat_mean']:.4f}, C={r['ctrl_mean']:.4f}, diff={r['abs_diff']:+.4f} ({lift_str}), 95%CI=[{r['ci_low']:+.4f}, {r['ci_high']:+.4f}], p={r['p_value']:.4g}")
    print("\n=== Day Spillover ITT ===")
    d = res["day_spillover_itt"]
    print(f"  {d['metric']}: T={d['treat_mean']:.4f}, C={d['ctrl_mean']:.4f}, diff={d['abs_diff']:+.4f} ({d['pct_lift']:+.2f}%), p={d['p_value']:.4g}")
    print("\n=== Novelty Trend (Weekly Lift %) ===")
    print(res["novelty_trend"])


if __name__ == "__main__":
    main()
