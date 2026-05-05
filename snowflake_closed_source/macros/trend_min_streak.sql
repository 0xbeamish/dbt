{#
    Minimum streak/accel length per horizon for the crypto trend models.

    These thresholds shape what counts as a "real" trend signal:
      - Too low: noise from natural week-to-week fluctuations fires flags.
      - Too high: real momentum is missed, especially for quarterly metrics
        where fewer total observations exist.

    The 4 / 4 / 3 split tracks each horizon's natural signal-to-noise ratio:
      - Weekly  (4): 5 weeks of strict pattern is rare enough to be meaningful
      - Monthly (4): same intuition; 5 months is ~half a fiscal year
      - Quarterly (3): only 4 quarters per year — requiring 4+ would put the
        bar at a full year of consecutive growth, hiding most signals.

    Lookback windows in agg_trend_period_data are sized to ~5x these thresholds
    so each horizon has enough headroom for the longest detectable streak.

    Used by agg_trend_streaks, agg_trend_decline_streaks, agg_trend_accel.
    Equity uses equity_min_quarters() instead — equity quarterly mins are
    independent of the crypto quarterly threshold since equity has its own
    detect_equity_streak / _accel macros.
#}

{% macro min_streak_weekly() %}4{% endmacro %}

{% macro min_streak_monthly() %}4{% endmacro %}

{% macro min_streak_quarterly() %}3{% endmacro %}
