{{
    config(
        materialized = 'incremental',
        snowflake_warehouse = 'REF_FINANCE',
        unique_key = ['date'],
        alias = 'ez_metrics',
        schema = 'core',
        database = 'REF_FINANCE',
        incremental_strategy = 'merge',
        on_schema_change = 'append_new_columns',
        merge_update_columns = var('backfill_columns', []),
        merge_exclude_columns=['created_on'] if not var('backfill_columns', []) else none,
        full_refresh = var("full_refresh", false),
        group="ez_metrics",
        tags=["ez_metrics", "ai_agent_enabled", "production"],
    )
}}

{% set backfill_date = var("backfill_date", None) %}

with dau_txns_volume as(
    select
        date,
        daily_swaps,
        unique_traders,
        volume
    from {{ ref('fact_ref_finance_dau_txns_volume') }}
), price as (
    {{ get_coingecko_metrics('ref-finance') }}
)
, defillama_tvl as (
    with base as (
        SELECT t.date, name, avg(tvl) as tvl FROM {{ ref('fact_defillama_protocol_tvls') }} t -- Use AVG to ensure we get one entry per date per protocol
        JOIN {{ ref('fact_defillama_protocols') }} p ON t.DEFILLAMA_PROTOCOL_ID = p.id
        WHERE name ilike '%rhea%'
        and chain = 'Near'
        GROUP  BY 1, 2
    )
    select date, sum(tvl) as tvl from base group by date -- Use SUM because defillama provides TVL separetely for Rhea DEX and Rhea Lend
)
, date_spine as (
    SELECT date FROM {{ ref('dim_date_spine') }}
    where date between (select min(date) from dau_txns_volume) and to_date(sysdate())
)
select
    ds.date,

    -- Standardized Metrics
    -- Market Metrics
    p.price,
    p.market_cap,
    p.fdmc,
    p.token_volume,
    
    -- Usage Metrics
    dau_txns_volume.unique_traders as spot_dau,
    dau_txns_volume.daily_swaps as spot_txns,
    dau_txns_volume.volume as spot_volume,
    defillama_tvl.tvl as tvl,

    -- Other Metrics
    p.token_turnover_circulating,
    p.token_turnover_fdv,

    -- timestamp columns
    sysdate() as created_on,
    sysdate() as modified_on
from date_spine ds
left join price p using(date)
left join defillama_tvl using(date)
left join dau_txns_volume using(date)
where true     
{{ ez_metrics_incremental('ds.date', backfill_date) }}
and ds.date < to_date(sysdate())
