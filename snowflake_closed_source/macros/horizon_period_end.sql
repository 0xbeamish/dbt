{% macro horizon_period_end(horizon_col, anchor_date_col) %}
{#
    Maps (horizon, anchor_date) → end of that horizon's period.

    Args:
        horizon_col:       column carrying the horizon string
                           ('daily' | 'weekly' | 'monthly' | 'quarterly')
        anchor_date_col:   column whose value gets bumped to its period end.
                           For feeder models (agg_trend_period_data,
                           agg_extreme_period_data) this is `period_start`.
                           For ATH/ATL parents (agg_all_time_high/low) this
                           is `new_date` (the day the high/low was set).

    Horizon → period_end semantics:
        daily      → anchor_date_col itself (pass-through)
        weekly     → anchor + 6 days (Monday-anchored ISO week → Sunday)
        monthly    → LAST_DAY(anchor)
        quarterly  → anchor + 3 months - 1 day

    The 'daily' branch is only exercised by ATH/ATL parents today — the
    two feeder models bucket weekly/monthly/quarterly only and never emit
    a 'daily' row through this macro. Keep the branch documented here so
    a future caller that does emit daily rows gets the right pass-through
    behavior without needing to special-case.

    The ELSE branch returns NULL::DATE on purpose. Every model that uses
    this macro has a `not_null` test on cmp_date, so an unrecognized
    horizon value (typo, new bucket added upstream without updating this
    macro) fails the test suite loudly rather than silently writing a
    bogus date.
#}
CASE {{ horizon_col }}
    WHEN 'daily'     THEN {{ anchor_date_col }}
    WHEN 'weekly'    THEN DATEADD('day', 6, {{ anchor_date_col }})::DATE
    WHEN 'monthly'   THEN LAST_DAY({{ anchor_date_col }})
    WHEN 'quarterly' THEN DATEADD('month', 3, {{ anchor_date_col }})::DATE - 1
    ELSE NULL::DATE
END
{% endmacro %}
