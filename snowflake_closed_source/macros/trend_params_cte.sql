{% macro trend_params_cte(name='params') %}
{#
    Standard parameters CTE for the crypto trend models (streaks,
    decline_streaks, accel). Single source of truth for `cmp_date`
    and the quarterly calendar gate.

    Args:
        name:  CTE alias to emit (default: 'params')

    Output: a single CTE named `{{ name }}` with a trailing comma, ready
    to be chained as the first CTE in a WITH clause.

    cmp_date is yesterday — matching detect_extreme's default — so flags
    settle against the most recent fully-loaded source data.

    is_end_of_quarter gates the quarterly recency_condition in
    detect_streak/detect_accel so quarterly cards only fire on the actual
    quarter-end day (Mar 31 / Jun 30 / Sep 30 / Dec 31).
#}
{{ name }} AS (
    SELECT
        SYSDATE()::DATE - 1 as cmp_date,
        SYSDATE()::DATE - 1
            = DATEADD('month', 3, DATE_TRUNC('quarter', SYSDATE()::DATE - 1))::DATE - 1
            as is_end_of_quarter
),
{% endmacro %}
