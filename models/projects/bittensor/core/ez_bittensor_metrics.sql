-- depends_on {{ ref("fact_bittensor_tao_txns") }}
-- depends_on {{ ref("fact_bittensor_revenue") }}
{{
    config(
        materialized="incremental",
        snowflake_warehouse="BITTENSOR",
        database="bittensor",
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
    tao_txns as (
        SELECT 
            date
            , amount_tao_deposited
            , deposits
            , amount_tao_withdrawn
            , withdrawals
            , txn_fee_recycled
            , txns
        FROM {{ ref("fact_bittensor_tao_txns") }}
    )
    , revenue as (
        SELECT
            date
            , registration_recycles_native
            , txn_fee_native
            , total_recycled_native
        FROM {{ ref("fact_bittensor_revenue") }}
    )
    , market_data as ({{ get_coingecko_metrics('bittensor') }})
    , supply as (
        SELECT
            date
            , total_issuance_native
            , outstanding_supply_native
            , circulating_supply_native
            , total_supply_native
            , staked_alpha
            , staked_root
            , staked
            , subnet_registration_cost
        FROM {{ ref("fact_bittensor_supply") }}
    )
    , date_spine as (
        {{ custom_date_spine(ctes_list=['tao_txns', 'market_data', 'supply', 'revenue']) }}
    )

select
    date_spine.date
    , 'bittensor' AS artemis_id

    -- Market Data
    , md.price
    , md.market_cap
    , md.fdmc
    , md.token_volume

    -- Usage Data
    , tao_txns.txns
    , tao_txns.deposits
    , tao_txns.withdrawals
    
    -- Transaction/Transfer Data
    , tao_txns.amount_tao_deposited as inflows_native
    , tao_txns.amount_tao_withdrawn as outflows_native
    , tao_txns.amount_tao_deposited - tao_txns.amount_tao_withdrawn as net_flow_native
    , net_flow_native * md.price AS net_flow
    , revenue.txn_fee_native as txn_fee_native
    , revenue.registration_recycles_native as registration_recycles_native
    
    -- Financial Statements
    , 0 AS passive_revenue -- no TAO is ever burned / no buybacks implemented
    , revenue.total_recycled_native AS total_recycled_native
    , total_recycled_native * md.price AS active_revenue
    , active_revenue + passive_revenue AS revenue 
    
    --Developer Data
    -- , weekly_commits_core_ecosystem
    -- , weekly_commits_sub_ecosystem
    -- , weekly_developers_core_ecosystem
    -- , weekly_developers_sub_ecosystem

    -- Supply Data
    , 21000000 AS max_supply_native
    , supply.total_issuance_native
    , supply.outstanding_supply_native
    , supply.circulating_supply_native
    , supply.total_supply_native
    , supply.staked_alpha
    , supply.staked_root
    , supply.staked as total_staked_native
    , supply.subnet_registration_cost -- how much it costs to register a subnet

    -- timestamp columns
    , sysdate() as created_on
    , sysdate() as modified_on
from date_spine
left join tao_txns using (date)
left join revenue using (date)
left join market_data md using (date)
left join supply using (date)
where true
{{ ez_metrics_incremental("date_spine.date", backfill_date) }}
    and date_spine.date < to_date(sysdate())
    and date_spine.date >= '2023-03-20'