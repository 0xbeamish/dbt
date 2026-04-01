{{
    config(
        materialized='table',
        snowflake_warehouse='ENZYME',
        database='ENZYME',
        schema='core',
        alias='ez_metrics_by_chain',
        tags=["ai_agent_enabled", "production"]
    )
}}

WITH 
    date_spine AS (
        SELECT date
        FROM {{ ref("dim_date_spine") }}
        WHERE date between '2017-02-21' and to_date(sysdate())
    )
    , token_holders AS (
        SELECT
            date
            , token_holder_count
        FROM {{ ref("fact_enzyme_token_holders") }}
    )

SELECT
    ds.date
    , 'enzyme' AS artemis_id
    , 'ethereum' AS chain
    
    -- Standardized Metrics

    -- Usage Data
    , th.token_holder_count
FROM date_spine ds
LEFT JOIN token_holders th USING (date)