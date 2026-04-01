{{
    config(
        materialized="table",
        snowflake_warehouse="PYUSD",
        database="pyusd",
        schema="core",
        alias="ez_metrics",
        group="realtime",
        tags=["realtime", "ai_agent_enabled", "production"],
    )
}}



with
    stablecoin_metrics as (
        {{ get_stablecoin_metrics("PYUSD", breakdown='symbol') }}
    )
    , real_time_metrics as (
        select
            date
            , sum(stablecoin_transfer_volume) as stablecoin_transfer_volume
            , sum(stablecoin_total_supply) as stablecoin_total_supply
        from {{ ref("fact_pyusd_intra_day_metrics") }}
        group by 1
    )

select
    coalesce(real_time_metrics.date, stablecoin_metrics.date) as date
    , coalesce(stablecoin_metrics.symbol, 'PYUSD') as symbol
    , coalesce(stablecoin_metrics.stablecoin_transfer_volume, real_time_metrics.stablecoin_transfer_volume) as stablecoin_transfer_volume
    , coalesce(stablecoin_metrics.stablecoin_total_supply, real_time_metrics.stablecoin_total_supply) as stablecoin_total_supply
    , stablecoin_metrics.stablecoin_txns
    , stablecoin_metrics.stablecoin_dau
    , stablecoin_metrics.artemis_stablecoin_transfer_volume
    , stablecoin_metrics.artemis_stablecoin_txns
    , stablecoin_metrics.artemis_stablecoin_dau
    , stablecoin_metrics.p2p_stablecoin_transfer_volume
    , stablecoin_metrics.p2p_stablecoin_txns
    , stablecoin_metrics.p2p_stablecoin_dau
    , stablecoin_metrics.tokenholder_count
    , stablecoin_metrics.p2p_tokenholder_count
    , stablecoin_metrics.p2p_stablecoin_total_supply
    , sysdate() as created_on
    , sysdate() as modified_on
from stablecoin_metrics
full join real_time_metrics using(date)