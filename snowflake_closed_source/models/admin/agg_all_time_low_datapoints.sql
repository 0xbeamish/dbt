{{
    config(
        materialized="table",
        schema="core",
        database="COMMON",
        snowflake_warehouse="PRODUCT_ANALYTICS"
    )
}}

{#
    For each ATL flag in AGG_ALL_TIME_LOW (protocols + stablecoins only),
    join back to the source metric tables to produce one row per daily data point.
    Full history — no date window applied.

    Grain: (domain, entity_id, metric_name, horizon, date)
#}

WITH

atl_flags AS (
    SELECT
        domain,
        entity_id,
        metric_name,
        metric_type,
        unit,
        horizon,
        new_value,
        new_date,
        previous_atl_value,
        previous_atl_date,
        percent_below_previous
    FROM {{ ref('agg_all_time_low') }}
    WHERE domain IN ('protocol', 'stablecoin_per_chain')
)

SELECT
    f.domain,
    f.entity_id,
    f.metric_name,
    f.metric_type,
    f.unit,
    f.horizon,
    f.new_value,
    f.new_date,
    f.previous_atl_value,
    f.previous_atl_date,
    f.percent_below_previous,
    d.DATE AS datapoint_date,
    d.METRIC_VALUE AS datapoint_value
FROM atl_flags f
INNER JOIN {{ ref('stg_daily_source_data') }} d
    ON f.domain = d.domain
    AND f.entity_id = d.entity_id
    AND f.metric_name = d.metric_name
ORDER BY
    f.domain,
    f.entity_id,
    f.metric_name,
    f.horizon,
    d.DATE
