{{
    config(
        materialized="incremental",
        snowflake_warehouse="ALEO",
        database="aleo",
        schema="core",
        alias="ez_metrics",
        incremental_strategy="merge",
        unique_key="date",
        on_schema_change="append_new_columns",
        merge_update_columns=var("backfill_columns", []),
        merge_exclude_columns=["created_on"] if not var("backfill_columns", []) else none,
        full_refresh=var("full_refresh", false),
        tags=["ez_metrics"],
    )
}}

{% set backfill_date = var("backfill_date", None) %}

with
aleo_metrics as (
    select
        date,
        txns,
        dau,
        fees,
        gross_emissions
    from {{ ref("fact_aleo_metrics") }}

),
market_data as ({{ get_coingecko_metrics("aleo") }}),
date_spine as (
    select
        date
    from {{ ref("dim_date_spine") }}
    where date >= (select min(date) from aleo_metrics) and date < to_date(sysdate())
)

select
    date_spine.date
    , 'aleo' as artemis_id

    , market_data.price
    , market_data.market_cap
    , market_data.fdmc
    , market_data.token_volume

    -- Usage Data
    , aleo_metrics.txns as chain_txns
    , aleo_metrics.txns

    , aleo_metrics.dau as chain_dau
    , aleo_metrics.dau

    -- Fee Data
    , aleo_metrics.fees as chain_fees_native
    , aleo_metrics.fees as fees_native
    , aleo_metrics.fees * market_data.price as chain_fees
    , aleo_metrics.fees * market_data.price as fees
    , (aleo_metrics.fees * market_data.price) / NULLIF(aleo_metrics.txns, 0) as chain_avg_txn_fee


    , aleo_metrics.gross_emissions as gross_emissions_native
    , aleo_metrics.gross_emissions * market_data.price as gross_emissions

    -- Timestamp Columns
    , sysdate() as created_on
    , sysdate() as modified_on

from date_spine
left join aleo_metrics using (date)
left join market_data using (date)