{{
    config(
        materialized="table",
        snowflake_warehouse="HYDRATION",
        database="hydration",
        schema="core",
        alias="ez_metrics_by_chain",
        group="ez_metrics",
        tags=["ez_metrics", "ai_agent_enabled", "production"],
    )
}}

WITH
    fundamental_data AS (
        SELECT
            date
            , txns
            , daa
            , fees_native
            , fees_usd AS fees
        FROM {{ ref("fact_hydration_fundamental_metrics") }}
    )
    , date_spine AS (
        SELECT date
        FROM {{ ref("dim_date_spine") }}
        WHERE date >= (SELECT MIN(date) FROM fundamental_data)
            AND date < TO_DATE(SYSDATE())
    )

SELECT
    date_spine.date
    , 'hydration' AS artemis_id
    , 'hydration' AS chain

    -- Standardized Metrics

    -- Usage Data
    , fundamental_data.daa AS chain_dau
    , fundamental_data.daa AS dau
    , fundamental_data.txns AS chain_txns
    , fundamental_data.txns AS txns

    -- Fee Data
    , fundamental_data.fees_native AS fees_native
    , fundamental_data.fees AS fees

FROM date_spine
LEFT JOIN fundamental_data USING (date)