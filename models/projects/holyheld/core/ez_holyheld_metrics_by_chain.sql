{{
    config(
        materialized="table",
        snowflake_warehouse="HOLYHELD",
        database="holyheld",
        schema="core",
        alias="ez_metrics_by_chain",
        group="ez_metrics",
        tags=["ez_metrics", "ai_agent_enabled", "production"],
    )
}}

WITH
    transfer_data AS (
        SELECT
            date::date AS date
            , chain
            , SUM(transfer_volume) AS transfer_volume
        FROM {{ ref("fact_holyheld_transfers") }}
        GROUP BY 1, 2
    )
    , date_spine AS (
        {{ custom_date_spine(ctes_list=['transfer_data'], column_name='chain') }}
    )

SELECT
    date_spine.date
    , date_spine.chain
    , transfer_data.transfer_volume
FROM date_spine
LEFT JOIN transfer_data
    ON date_spine.date = transfer_data.date
    AND date_spine.chain = transfer_data.chain
WHERE {{ filter_null_metrics(['transfer_data']) }}