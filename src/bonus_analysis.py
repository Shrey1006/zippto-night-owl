"""Phase 8 (Bonus):
1. Day-order halo check (observational night buyers vs non-night, + causal ITT check).
2. 4-week night demand forecast (28 days: 2026-11-23 to 2026-12-20) with backtest
   on weeks 15-16 vs seasonal-naive (lag 7) and flat 7-day moving average baselines.
"""

from __future__ import annotations

import json
import numpy as np
import pandas as pd
from scipy import stats

from src.db import build_db, PROJECT_ROOT


def _fit_trend_dow(train_df: pd.DataFrame) -> tuple[float, float, dict[int, float]]:
    """Simple interpretable time-series model: linear trend + multiplicative day-of-week index."""
    t = np.arange(len(train_df), dtype=float)
    y = train_df["night_orders"].to_numpy(dtype=float)
    slope, intercept = np.polyfit(t, y, 1)
    trend = np.maximum(intercept + slope * t, 1.0)
    ratios = y / trend
    dow_idx = {}
    for dow in range(7):
        mask = train_df["dow_num"].to_numpy() == dow
        dow_idx[dow] = float(ratios[mask].mean()) if mask.any() else 1.0
    # Re-center seasonal factors around 1.0
    mean_idx = float(np.mean(list(dow_idx.values())))
    dow_idx = {k: v / mean_idx for k, v in dow_idx.items()}
    return float(slope), float(intercept), dow_idx


def _predict_trend_dow(
    slope: float,
    intercept: float,
    dow_idx: dict[int, float],
    start_t: int,
    dates: pd.DatetimeIndex,
) -> np.ndarray:
    preds = []
    for i, dt in enumerate(dates):
        t = start_t + i
        # DuckDB dayofweek(): 0=Sunday .. 6=Saturday; pandas weekday(): 0=Monday .. 6=Sunday
        duck_dow = (dt.weekday() + 1) % 7
        base = max(intercept + slope * t, 0.0)
        preds.append(base * dow_idx[duck_dow])
    return np.array(preds, dtype=float)


def _metrics(y_true: np.ndarray, y_pred: np.ndarray) -> dict:
    err = y_true - y_pred
    mae = float(np.mean(np.abs(err)))
    rmse = float(np.sqrt(np.mean(err ** 2)))
    mape = float(np.mean(np.abs(err) / np.maximum(y_true, 1.0)) * 100.0)
    return {"mae": mae, "rmse": rmse, "mape_pct": mape}


def run_bonus_analysis(save_json: bool = True) -> dict:
    con = build_db(max_sql_prefix="05")

    halo_obs = con.execute("SELECT * FROM bonus_day_halo_observational").fetchdf()
    halo_itt = con.execute("SELECT * FROM bonus_day_halo_itt").fetchdf()
    users_df = con.execute("SELECT experiment_group, post_night_orders, pre_day_orders, post_day_orders FROM exp_user_metrics").fetchdf()

    # Welch t-test on post-minus-pre day-order change (both observational & ITT)
    nb = users_df[users_df["post_night_orders"] > 0]
    non_nb = users_df[users_df["post_night_orders"] == 0]
    obs_diff_test = stats.ttest_ind(
        (nb["post_day_orders"] - nb["pre_day_orders"]).to_numpy(),
        (non_nb["post_day_orders"] - non_nb["pre_day_orders"]).to_numpy(),
        equal_var=False,
    )
    t_grp = users_df[users_df["experiment_group"] == "free_delivery"]
    c_grp = users_df[users_df["experiment_group"] == "control"]
    itt_diff_test = stats.ttest_ind(
        (t_grp["post_day_orders"] - t_grp["pre_day_orders"]).to_numpy(),
        (c_grp["post_day_orders"] - c_grp["pre_day_orders"]).to_numpy(),
        equal_var=False,
    )

    daily = con.execute("SELECT * FROM bonus_daily_night_demand").fetchdf()
    daily["order_date_ist"] = pd.to_datetime(daily["order_date_ist"])
    weekly = con.execute("SELECT * FROM bonus_weekly_night_demand").fetchdf()
    weekly["week_start"] = weekly["week_start"].astype(str)
    weekly["week_end"] = weekly["week_end"].astype(str)

    # Backtest: train weeks 9..14 (42 days), test weeks 15..16 (14 days)
    train = daily.iloc[:42].copy()
    test = daily.iloc[42:].copy()
    y_test = test["night_orders"].to_numpy(dtype=float)

    slope_bt, intercept_bt, dow_bt = _fit_trend_dow(train)
    pred_model = _predict_trend_dow(slope_bt, intercept_bt, dow_bt, start_t=len(train), dates=pd.DatetimeIndex(test["order_date_ist"]))

    # Naive baseline 1: Seasonal naive (repeat last week's same weekday for each of the 2 forecast weeks)
    last_week_vals = train["night_orders"].iloc[-7:].to_numpy(dtype=float)
    pred_snaive = np.tile(last_week_vals, 2)

    # Naive baseline 2: Flat mean of last 7 days
    pred_flat = np.full(len(test), float(last_week_vals.mean()))

    backtest_metrics = {
        "trend_plus_dow": _metrics(y_test, pred_model),
        "seasonal_naive_lag7": _metrics(y_test, pred_snaive),
        "flat_last7_mean": _metrics(y_test, pred_flat),
    }

    # Final 4-week forecast (28 days: 2026-11-23 to 2026-12-20) trained on all 56 days
    slope_full, intercept_full, dow_full = _fit_trend_dow(daily)
    future_dates = pd.date_range("2026-11-23", periods=28, freq="D")
    future_pred = _predict_trend_dow(slope_full, intercept_full, dow_full, start_t=len(daily), dates=future_dates)

    # Approximate 95% prediction interval from backtest residual std
    resid_std = float(np.std(y_test - pred_model, ddof=1))
    forecast_df = pd.DataFrame({
        "date": future_dates.strftime("%Y-%m-%d"),
        "week_num": [17 + i // 7 for i in range(28)],
        "dow_name": future_dates.day_name(),
        "pred_night_orders": np.round(future_pred, 1),
        "ci_low_95": np.round(np.maximum(future_pred - 1.96 * resid_std, 0.0), 1),
        "ci_high_95": np.round(future_pred + 1.96 * resid_std, 1),
    })

    # Also build weekly forecast rollup
    weekly_fc = (
        forecast_df.groupby("week_num", as_index=False)
        .agg(
            week_start=("date", "min"),
            week_end=("date", "max"),
            pred_night_orders=("pred_night_orders", "sum"),
            ci_low_95=("ci_low_95", lambda s: round(float(s.sum()), 1)),
            ci_high_95=("ci_high_95", lambda s: round(float(s.sum()), 1)),
        )
    )

    backtest_daily = pd.DataFrame({
        "date": test["order_date_ist"].dt.strftime("%Y-%m-%d"),
        "actual": y_test,
        "trend_plus_dow": np.round(pred_model, 1),
        "seasonal_naive_lag7": np.round(pred_snaive, 1),
        "flat_last7_mean": np.round(pred_flat, 1),
    })

    results = {
        "day_halo": {
            "observational": halo_obs.to_dict(orient="records"),
            "observational_did_p_value": float(obs_diff_test.pvalue),
            "itt": halo_itt.to_dict(orient="records"),
            "itt_did_p_value": float(itt_diff_test.pvalue),
            "selection_bias_note": (
                "Observational comparison suffers from selection bias: users who choose to order at night "
                "tend to be heavier Zippto users overall (higher baseline pre-launch day orders too). "
                "The randomized ITT comparison (free_delivery vs control) removes selection bias."
            ),
        },
        "forecast": {
            "model_slope_orders_per_day": slope_full,
            "model_intercept": intercept_full,
            "dow_factors": {str(k): round(v, 4) for k, v in dow_full.items()},
            "backtest_residual_std": resid_std,
            "backtest_metrics": backtest_metrics,
            "backtest_daily": backtest_daily.to_dict(orient="records"),
            "history_daily": daily.assign(order_date_ist=daily["order_date_ist"].dt.strftime("%Y-%m-%d")).to_dict(orient="records"),
            "history_weekly": weekly.to_dict(orient="records"),
            "forecast_daily": forecast_df.to_dict(orient="records"),
            "forecast_weekly": weekly_fc.to_dict(orient="records"),
        },
    }

    if save_json:
        out_path = PROJECT_ROOT / "reports" / "bonus_results.json"
        out_path.parent.mkdir(parents=True, exist_ok=True)
        out_path.write_text(json.dumps(results, indent=2), encoding="utf-8")

    return results


def main() -> None:
    res = run_bonus_analysis(save_json=True)
    print("=== Day-Order Halo (Observational) ===")
    for r in res["day_halo"]["observational"]:
        print(" ", r)
    print("  obs DiD p-value:", res["day_halo"]["observational_did_p_value"])
    print("\n=== Day-Order Halo (Causal ITT) ===")
    for r in res["day_halo"]["itt"]:
        print(" ", r)
    print("  ITT DiD p-value:", res["day_halo"]["itt_did_p_value"])
    print("\n=== Forecast Backtest (Weeks 15-16) ===")
    for m, vals in res["forecast"]["backtest_metrics"].items():
        print(f"  {m}: MAE={vals['mae']:.2f}, RMSE={vals['rmse']:.2f}, MAPE={vals['mape_pct']:.2f}%")
    print("\n=== 4-Week Weekly Forecast (Weeks 17-20) ===")
    for r in res["forecast"]["forecast_weekly"]:
        print(" ", r)


if __name__ == "__main__":
    main()
