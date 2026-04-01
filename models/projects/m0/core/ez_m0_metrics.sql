{{
    config(
        materialized="incremental",
        snowflake_warehouse="M0",
        database="m0",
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

with owned_supply as (
    select date, amount as circulating_supply_native
    from {{ ref("fact_m0_owned_supply") }}
)
, collateral_supply as (
    select 
        date
        , eligible_total as tvl
    from {{ ref("fact_m0_collateral_supply") }}
)
, treasury_collateral as (
    select date, yield_to_maturity as yield
    from {{ ref("fact_m0_daily_average_yields") }}
)
, mints as (
    select date, amount as mints
    from {{ ref("fact_m0_mints") }}
)
, burns as (
    select date, amount as burns
    from {{ ref("fact_m0_burns") }}
)
, stablecoin_issuer_metrics as ({{ get_stablecoin_metrics_by_issuer(('USDai', 'M'), 'm0', backfill_date) }})
, date_spine as (
    {{ custom_date_spine(
        ctes_list=[
            'owned_supply',
            'collateral_supply',
            'treasury_collateral',
            'mints',
            'burns',
            'stablecoin_issuer_metrics'
        ]
    ) }}
)

select
    date_spine.date
    , circulating_supply_native
    , tvl
    , yield
    , mints
    , burns

    -- Stablecoin Issuer Metrics
    , stablecoin_issuer_metrics.stablecoin_transfer_volume
    , stablecoin_issuer_metrics.stablecoin_txns
    , stablecoin_issuer_metrics.stablecoin_dau
    , stablecoin_issuer_metrics.stablecoin_mau
    , stablecoin_issuer_metrics.artemis_stablecoin_transfer_volume
    , stablecoin_issuer_metrics.artemis_stablecoin_txns
    , stablecoin_issuer_metrics.artemis_stablecoin_dau
    , stablecoin_issuer_metrics.artemis_stablecoin_mau
    , stablecoin_issuer_metrics.p2p_stablecoin_transfer_volume
    , stablecoin_issuer_metrics.p2p_stablecoin_txns
    , stablecoin_issuer_metrics.p2p_stablecoin_dau
    , stablecoin_issuer_metrics.p2p_stablecoin_mau
    , stablecoin_issuer_metrics.stablecoin_tokenholder_count
    , stablecoin_issuer_metrics.p2p_stablecoin_tokenholder_count
    , stablecoin_issuer_metrics.p2p_stablecoin_total_supply
    , stablecoin_issuer_metrics.stablecoin_total_supply

    -- timestamp columns
    , sysdate() as created_on
    , sysdate() as modified_on
from date_spine
left join owned_supply using (date)
left join collateral_supply using (date)
left join treasury_collateral using (date)
left join mints using (date)
left join burns using (date)
left join stablecoin_issuer_metrics using (date)
where true
{{ ez_metrics_incremental('date_spine.date', backfill_date) }}
and date_spine.date < to_date(sysdate())