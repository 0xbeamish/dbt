{{
    config(
        materialized="incremental",
        snowflake_warehouse="DFK",
        database="defi_kingdoms",
        schema="core",
        alias="ez_metrics",
        incremental_strategy="merge",
        unique_key="date",
        on_schema_change="append_new_columns",
        merge_update_columns=var("backfill_columns", []),
        merge_exclude_columns=["created_on"] if not var("backfill_columns", []) else none,
        full_refresh=false,
        tags=["ez_metrics"],
    )
}}

{% set backfill_date = var("backfill_date", None) %}

with
    fundamental_data as (
        select
            date, chain, dau, txns, fees_native
        from {{ ref("fact_dfk_fundamental_metrics") }}
    ),
    price_data as ({{ get_coingecko_metrics("defi-kingdoms") }})
select
    f.date
    , 'defi_kingdoms' as artemis_id

    --Market Data
    , price_data.price
    , price_data.market_cap as market_cap
    , price_data.fdmc
    , price_data.token_volume

    --Usage Data  
    , f.dau as chain_dau
    , f.dau
    , f.txns as chain_txns
    , f.txns
    , (f.fees_native * price_data.price) / f.txns as chain_avg_txn_fee

    --Fee Data
    , f.fees_native
    , f.fees_native * price_data.price as fees

    --Token Turnover/Other Data
    , price_data.token_turnover_circulating
    , price_data.token_turnover_fdv

    -- timestamp columns
    , sysdate() as created_on
    , sysdate() as modified_on
from fundamental_data f
left join price_data on f.date = price_data.date
where true 
{{ ez_metrics_incremental('f.date', backfill_date) }}
and f.date < to_date(sysdate())
