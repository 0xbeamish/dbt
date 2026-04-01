{{
    config(
        materialized = 'incremental',
        incremental_strategy = 'merge',
        database = 'plasma',
        schema = 'core',
        snowflake_warehouse = 'PLASMA',
        alias = 'ez_metrics',
        group="ez_metrics",
        tags=["ez_metrics", "ai_agent_enabled", "production"],
        unique_key = ["date"],
        merge_update_columns=var("backfill_columns", []),
        merge_exclude_columns=["created_on"] if not var("backfill_columns", []) else none,
        on_schema_change = "append_new_columns",
        full_refresh = var("full_refresh", false),
    )
}}
-- 2026-01-07: Removed realtime tag since model was already using a date filter and the Plasma team never pinged us about the data not being realtime. If they ping us, we just have to add back the "realtine" tag.
-- See this conversation for more context: https://artemisxyz.slack.com/archives/C08MQF8ATP1/p1767797566284049

{% set backfill_date = var("backfill_date", none) %}

with
stablecoin_data AS ({{ get_stablecoin_metrics_by_chain("plasma", backfill_date) }})
, fundamental_data AS (
    select
        date
        , txns
        , dau
        , fees_native
        , fees
        , passive_revenue
        , active_revenue
    from {{ ref("fact_plasma_fundamental_metrics") }}
)
, real_time_metrics as (
    select
        date
        , sum(stablecoin_transfer_volume) as stablecoin_transfer_volume
        , sum(stablecoin_total_supply) as stablecoin_total_supply
    from {{ ref("fact_plasma_intra_day_metrics") }}
    group by 1
)
, supply_data as (
    select
        date
        , premine_unlocks_native
        , circulating_supply_native
        , outstanding_supply_native
        , total_supply_native
    from {{ ref("fact_plasma_supply") }}
)
, market_data as (
    {{ get_coingecko_metrics("plasma") }}
)
, date_spine as (
    select
        date
    from {{ ref("dim_date_spine") }}
    where date >= '2025-08-31'
    and date < to_date(sysdate())
)

, protocol_datahub_data AS (
    SELECT
        date,
        sum(lending_deposits) as lending_deposits,
        sum(lending_loans) as lending_loans,
    FROM {{ ref("fact_protocol_datahub_by_chain_gold") }}
    WHERE chain = 'plasma'
    GROUP BY 1
)
, chain_tvl as (
    {{ get_artemis_tvl_for_chain('plasma') }}
)
select
    ds.date
    , 'plasma' as artemis_id

    -- Market Data
    , md.price
    , md.market_cap
    , md.fdmc
    , md.token_volume

    -- Usage Data
    , f.txns
    , f.dau
    , f.fees_native
    , f.fees
    , f.passive_revenue as burned_fee_allocation
    , f.active_revenue as validator_fee_allocation

    -- Stablecoin Data
    , coalesce(rm.stablecoin_transfer_volume, sb.stablecoin_transfer_volume) as stablecoin_transfer_volume
    , coalesce(rm.stablecoin_total_supply, sb.stablecoin_total_supply) as stablecoin_total_supply
    , sb.stablecoin_txns
    , sb.stablecoin_dau
    , sb.artemis_stablecoin_transfer_volume
    , sb.artemis_stablecoin_txns
    , sb.artemis_stablecoin_dau
    , sb.p2p_stablecoin_transfer_volume
    , sb.p2p_stablecoin_txns
    , sb.p2p_stablecoin_dau
    , sb.stablecoin_tokenholder_count
    , sb.p2p_stablecoin_tokenholder_count
    , sb.p2p_stablecoin_total_supply

    -- Lending Data
    , pdd.lending_deposits as chain_lending_deposits
    , pdd.lending_loans as chain_lending_loans

    , ct.chain_tvl
    , ct.chain_tvl as tvl -- Keeping for backwards compatibility

    -- Financial Statements
    , f.passive_revenue
    , f.active_revenue
    , f.passive_revenue + f.active_revenue as revenue

    -- Supply Data
    , sd.premine_unlocks_native
    , sd.circulating_supply_native
    , sd.outstanding_supply_native
    , sd.total_supply_native

    -- Turnover Data
    , md.token_turnover_circulating
    , md.token_turnover_fdv

    -- timestamp columns
    , sysdate() as created_on
    , sysdate() as modified_on
from date_spine ds
left join real_time_metrics rm using (date)
left join fundamental_data f using (date)
left join stablecoin_data sb using (date)
left join supply_data sd using (date)
left join market_data md using (date)
left join protocol_datahub_data pdd using (date)
left join chain_tvl ct using (date)
where ds.date < to_date(sysdate())
{{ ez_metrics_incremental('date', backfill_date) }}
