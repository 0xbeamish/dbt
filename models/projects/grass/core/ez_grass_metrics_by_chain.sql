{{
    config(
        materialized="table",
        snowflake_warehouse="GRASS",
        database="grass",
        schema="core",
        alias="ez_metrics_by_chain",
        tags=["ai_agent_enabled", "production"]
    )
}}

WITH
    date_spine AS (
        SELECT date
        FROM {{ ref("dim_date_spine") }}
        WHERE date between '2024-10-28' and to_date(sysdate())
    )
    , data_collected AS (
        SELECT
            date
            , data_collected_tb
        FROM {{ ref("fact_grass_data_scraped") }}
    )

SELECT
    date_spine.date
    , 'grass' AS artemis_id
    , 'solana' AS chain

    -- Bespoke Data
    , data_collected.data_collected_tb

    -- timestamp columns
    , TO_TIMESTAMP_NTZ(CURRENT_TIMESTAMP()) AS created_on
    , TO_TIMESTAMP_NTZ(CURRENT_TIMESTAMP()) AS modified_on
FROM date_spine
LEFT JOIN data_collected USING (date)
WHERE true
AND date_spine.date < dateadd(day, -1, to_date(sysdate())) -- Grass API data lands 1 day late