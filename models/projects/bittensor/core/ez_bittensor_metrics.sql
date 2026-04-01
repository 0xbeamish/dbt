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
        group="chain_ez_metrics",
        tags=["chain_ez_metrics", "ai_agent_enabled", "production"],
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
    
    -- Transaction/Transfer Data
    , (tao_txns.amount_tao_deposited - tao_txns.amount_tao_withdrawn) * md.price AS net_flow
    
    -- Financial Statements
    , 0 AS passive_revenue -- no TAO is ever burned / no buybacks implemented
    , revenue.total_recycled_native * md.price AS active_revenue
    , (revenue.total_recycled_native * md.price) + 0 AS revenue 

    -- Supply Data
    , 21000000 AS max_supply_native
    , supply.total_issuance_native
    , supply.outstanding_supply_native
    , supply.circulating_supply_native
    , supply.total_supply_native
    , supply.staked_alpha
    , supply.staked_root
    , supply.staked as total_staked_native
    , supply.staked_alpha / total_staked_native as alpha_stake_percentage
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