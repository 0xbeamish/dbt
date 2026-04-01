{{
    config(
        materialized="incremental",
        snowflake_warehouse="NAVI",
        database="navi",
        schema="core",
        alias="ez_metrics",
        incremental_strategy="merge",
        unique_key="date",
        on_schema_change="append_new_columns",
        merge_update_columns=var("backfill_columns", []),
        merge_exclude_columns=["created_on"] if not var("backfill_columns", []) else none,
        full_refresh=var("full_refresh", false),
        group="ez_metrics",
        tags=["ez_metrics", "ai_agent_enabled", "production"],
    )
}}

{% set backfill_date = var("backfill_date", None) %}

WITH 
    defillama_tvl AS (
        SELECT *
        FROM {{ ref("fact_defillama_protocol_tvls") }}
        WHERE try_cast(defillama_protocol_id AS int) = 3323
        QUALIFY ROW_NUMBER() OVER (PARTITION BY date ORDER BY tvl DESC) = 1
    )

    , date_spine AS (
        SELECT date
        FROM {{ ref("dim_date_spine") }}
        WHERE date >= (SELECT MIN(date) FROM defillama_tvl)
          AND date < to_date(sysdate())
    )

    , defillama_tvl_forwardfill AS (
        SELECT
            d.date,
            LAST_VALUE(t.tvl IGNORE NULLS) OVER (
                ORDER BY d.date
                ROWS BETWEEN UNBOUNDED PRECEDING AND CURRENT ROW
            ) AS tvl
        FROM date_spine d
        LEFT JOIN defillama_tvl t ON d.date = t.date
    )

    , market_data AS (
        select *
        from ({{ get_coingecko_metrics("navi") }})
        qualify row_number() over (partition by date order by date) = 1
    )

SELECT
    d.date, 
    'navi' AS artemis_id,

    -- Standardized Metrics
    m.price,
    m.market_cap,
    m.fdmc,
    m.token_volume,
    -- Usage Metrics
    d.tvl,

    -- Turnover Metrics
    m.token_turnover_circulating,
    m.token_turnover_fdv,
    
    -- timestamp columns
    sysdate() as created_on,
    sysdate() as modified_on
FROM defillama_tvl_forwardfill d
LEFT JOIN market_data m USING (date)
where true
{{ ez_metrics_incremental('d.date', backfill_date) }}
and d.date < to_date(sysdate())
