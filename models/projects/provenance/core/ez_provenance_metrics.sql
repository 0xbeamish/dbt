
{{
    config(
        materialized="incremental",
        snowflake_warehouse="PROVENANCE",
        database="provenance",
        schema="core",
        alias="ez_metrics",
        incremental_strategy="merge",
        unique_key="date",
        on_schema_change="append_new_columns",
        merge_update_columns=var("backfill_columns", []),
        merge_exclude_columns=["created_on"] if not var("backfill_columns", []) else none,
        tags=["ez_metrics", "ai_agent_enabled"]
    )
}}

{% set backfill_date = var("backfill_date", None) %}

-- commented out metrics because historical data is not available

with metrics as (
    select
        date
        , txns
        , chain_fees
        , dau
        , volume
        , loan_payments
        , loan_disbursements
        , loan_balance
        , trading_tvl
        , tvl
        , staked_native
        , max_supply_native
        , total_supply_native
        , foundation_owned_supply_native
        , outstanding_supply_native
        , circulating_supply_native
    from {{ ref("fact_provenance_fundamental_metrics") }}
)
, date_spine as (
    select date
    from {{ ref("dim_date_spine") }}
    where date >= (select min(m.date) from metrics m)
      and date < to_date(sysdate())
)
, market_data as (
    {{ get_coingecko_metrics("hash-2") }}
)
select
    date_spine.date
    , 'provenance' as artemis_id

    -- Market Data
    , market_data.price
    , market_data.market_cap
    , market_data.fdmc
    , market_data.token_volume

    -- Standardized Metrics
    -- , txns
    -- , txns as chain_txns
    , dau
    , dau as chain_dau
    -- , tvl as chain_tvl
    -- , tvl
    -- , trading_tvl
    -- , volume
    -- , staked_native as total_staked_native

    , loan_payments
    , loan_disbursements
    , loan_balance as lending_loans

    -- Fees
    -- , chain_fees as fees
    -- , chain_fees as fees_native
    -- , fees / nullif(txns, 0) as avg_txn_fee

    -- Fee Allocation
    -- , chain_fees * 0.98 as validator_fee_allocation
    -- , chain_fees * 0.02 as dao_fee_allocation -- 2% goes to the community pool

    -- Revenue
    -- https://developer.provenance.io/docs/pb/ecosystem/financial-services-blockchain/distribution/?utm_source=chatgpt.com
    -- (2% goes to the community pool a portion goes to validator as bonus that proposed the block, a percentage is taken as commission by validators and rest goes to delegators)
    -- , chain_fees * 0.98 as active_revenue
    -- , chain_fees * 0.02 as passive_revenue
    -- , active_revenue + passive_revenue as revenue

    -- Supply Data
    -- , max_supply_native
    -- , total_supply_native
    -- , foundation_owned_supply_native
    -- , outstanding_supply_native
    -- , circulating_supply_native

    -- Turnover Data
    , market_data.token_turnover_circulating
    , market_data.token_turnover_fdv

    -- timestamp columns
    , sysdate() as created_on
    , sysdate() as modified_on

from date_spine
left join metrics using (date)
left join market_data using (date)
where true
{{ ez_metrics_incremental('date_spine.date', backfill_date) }}
and date_spine.date < to_date(sysdate())