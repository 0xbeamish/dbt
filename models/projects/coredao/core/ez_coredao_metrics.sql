{{
    config(
        materialized="incremental",
        snowflake_warehouse="CORE",
        database="coredao",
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

with 
    dau as (
        select
            date
            , dau
        from {{ ref("fact_core_dau") }}
    )
    ,txns as (
        select
            date
            , txns
        from {{ ref("fact_core_txns") }}
    )
    ,fees as (
        select
            date
            , fees_native
        from {{ ref("fact_core_fees") }}
    )
    , price as (
        {{ get_coingecko_metrics("coredaoorg") }}
    )
    , date_spine as (
        select
            ds.date
        from {{ ref("dim_date_spine") }} ds
        where ds.date between (
            select min(date) from (
                select date from dau
                union all
                select date from txns
                union all
                select date from fees
                union all
                select date from price
            )
        ) and to_date(sysdate())
    )
select
    ds.date

    -- Standardized Metrics

    -- Market Data
    , price.price
    , price.market_cap
    , price.fdmc
    , price.token_volume
    
    -- Usage Data
    , dau.dau
    , dau.dau as chain_dau
    , txns.txns
    , txns.txns as chain_txns

    -- Fees Data
    , fees.fees_native
    , fees.fees_native * price.price as fees

    -- Timestamp
    , sysdate() as created_on
    , sysdate() as modified_on
from date_spine ds
left join dau using (date)
left join txns using (date)
left join fees using (date)
left join price using (date)
where true
{{ ez_metrics_incremental('ds.date', backfill_date) }}
and ds.date < to_date(sysdate())