
{{
    config(
        materialized="incremental",
        incremental_strategy="merge",
        unique_key=["date"],
        snowflake_warehouse="BITTENSOR"
    )
}}

{% set backfill_date = var("backfill_date", None) %}

WITH filtered_events AS (
    SELECT
        timestamp,
        netuid,
        tao_numeric
    FROM {{ ref('fact_bittensor_all_events') }}
    WHERE event_name = 'RAORecycledForRegistrationSet'
    AND timestamp >= '2025-02-14'
    {% if backfill_date %}
        -- Load 14 days before backfill_date to ensure all netuids have proper LAG lookback
        AND date(timestamp) >= dateadd('day', -14, to_date('{{ backfill_date }}'))
    {% elif is_incremental() %}
        -- Load 14 days back to ensure all netuids have proper LAG lookback
        AND date(timestamp) >= dateadd('day', -14, (SELECT max(date) FROM {{ this }}))
    {% endif %}
)
, daily_max AS (
    SELECT
        date_trunc('day', timestamp) AS date
        , netuid
        , MAX(tao_numeric) AS max_tao_rao  -- highest cumulative value for the day per subnet
    FROM filtered_events
    GROUP BY date, netuid
)
, daily_deltas AS (
    SELECT
        date
        , netuid
        , GREATEST(max_tao_rao - COALESCE(LAG(max_tao_rao) OVER (PARTITION BY netuid ORDER BY date), 0), 0) AS delta_rao
    FROM daily_max
)
, date_spine AS (
    {{ custom_date_spine(ctes_list=['daily_deltas']) }}
)
SELECT
    date_spine.date
    , CASE
        WHEN date_spine.date < '2025-02-15' THEN NULL
        ELSE LEAST(SUM(delta_rao) / 1e9, 2000)
      END AS total_recycled_tao
FROM date_spine
LEFT JOIN daily_deltas
    ON date_spine.date = daily_deltas.date
{% if backfill_date %}
WHERE date_spine.date >= to_date('{{ backfill_date }}')
{% elif is_incremental() %}
WHERE date_spine.date >= dateadd('day', -3, (SELECT max(date) FROM {{ this }}))
{% endif %}
GROUP BY date_spine.date
