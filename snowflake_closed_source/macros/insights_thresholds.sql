{#
    Insights flag-system thresholds — single source of truth for the
    numeric tunables used by detect_extreme / detect_streak / detect_accel
    that aren't pure category/value rules.

    Each constant pairs with a hard-to-avoid magic number elsewhere
    (data-svc, FE) — keep them in sync.

    -----------------------------------------------------------------
    min_daily_completeness_pct() — 60

    For DAILY horizon flags, the entity-metric must have ≥ N% of its
    expected daily observations within the chart's display window
    (see daily_chart_lookback_days() below). Below that, the chart
    renders with too many visible gaps and erodes customer trust.

    60% is grounded by the natural cluster split in observed data:
      - Sparse / intermittent metrics cluster ≤ 63% (catastrophic gaps —
        e.g., a stablecoin reporting 13 of 56 days)
      - Weekday-only metrics (equity-bridge tickers like SBET, MARA,
        METAPLANET) cluster at ~71% (5/7 days/week — markets closed
        on weekends, which is legitimate signal)

    60% sits squarely between the two clusters, so it filters
    intermittent reporting without losing weekday-only equity metrics.

    Re-tune if the cluster boundaries shift (verify against the
    completeness distribution in stg_daily_source_data).

    -----------------------------------------------------------------
    daily_chart_lookback_days() — 365

    Display window (in days) for the daily-horizon ATH/ATL sparkline
    on the FE. Mirrors data-svc's _TREND_LOOKBACK_DAYS in
    insights_routes.py — keep these two values aligned. The gap check
    in detect_extreme uses this same window so the dbt-side filter
    matches what the customer actually sees on the chart.
#}

{% macro min_daily_completeness_pct() %}60{% endmacro %}

{% macro daily_chart_lookback_days() %}365{% endmacro %}
