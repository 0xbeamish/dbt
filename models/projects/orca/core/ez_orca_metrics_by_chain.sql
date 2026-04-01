{{
    config(
        materialized="table",
        database = 'orca',
        schema = 'core',
        snowflake_warehouse = 'ORCA',
        group="ez_metrics",
        tags=["ez_metrics", "ai_agent_enabled", "production"],
        alias = 'ez_metrics_by_chain'
    )
}}

with orca_data as (
    select
        date
        , spot_dau
        , spot_txns
        , spot_volume
        , tvl
        , spot_fees
        , fees
        , treasury_fee_allocation
        , lp_fee_allocation
        , other_fee_allocation
    from {{ ref("ez_orca_metrics") }}
)
, date_spine as (
    select date
    from {{ ref('dim_date_spine') }}
    where date >= (select min(date) from orca_data)
        and date < to_date(sysdate())
)

select
    date_spine.date
    , 'orca' as artemis_id
    , 'solana' as chain

    -- Standardized Metrics
    -- Usage/Sector Metrics
    , orca_data.spot_dau
    , orca_data.spot_txns
    , orca_data.spot_volume
    , orca_data.tvl

    -- Money Metrics
    , orca_data.spot_fees
    , orca_data.fees
    , orca_data.treasury_fee_allocation
    , orca_data.lp_fee_allocation
    , orca_data.other_fee_allocation
from date_spine
left join orca_data using (date)