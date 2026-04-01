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
        group="ez_metrics",
        tags=["ez_metrics", "ai_agent_enabled", "production"],
    )
}}

{% set backfill_date = var("backfill_date", None) %}

with
    fundamental_data as (
        select
            date, chain, dau, txns, fees_native
        from {{ ref("fact_dfk_fundamental_metrics") }}
    ),
    price_data as ({{ get_coingecko_metrics("defi-kingdoms") }}),
    date_spine as (
        {{ custom_date_spine(
            ctes_list=[
                'fundamental_data',
                'price_data'
            ]
        ) }}
    )
select
    date_spine.date
    , 'defi_kingdoms' as artemis_id

    --Market Data
    , price_data.price
    , price_data.market_cap as market_cap
    , price_data.fdmc
    , price_data.token_volume

    --Usage Data
    , fundamental_data.dau as chain_dau
    , fundamental_data.dau
    , fundamental_data.txns as chain_txns
    , fundamental_data.txns
    , (fundamental_data.fees_native * price_data.price) / fundamental_data.txns as chain_avg_txn_fee

    --Fee Data
    , fundamental_data.fees_native
    , fundamental_data.fees_native * price_data.price as fees

    --Token Turnover/Other Data
    , price_data.token_turnover_circulating
    , price_data.token_turnover_fdv

    -- timestamp columns
    , sysdate() as created_on
    , sysdate() as modified_on
from date_spine
left join fundamental_data using (date)
left join price_data using (date)
where true
{{ ez_metrics_incremental('date_spine.date', backfill_date) }}
and date_spine.date < to_date(sysdate())
