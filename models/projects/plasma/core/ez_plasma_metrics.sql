{{
    config(
        materialized="table",
        snowflake_warehouse="PLASMA",
        tags=["realtime"],
        database="plasma",
        schema="core",
        alias="ez_metrics",
    )
}}



with
stablecoin_data AS ({{ get_stablecoin_metrics_by_chain("plasma", backfill_date) }})
, fundamental_data AS (
    select
        date
        , txns
        , dau
        , fees_native
        , fees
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
select
    coalesce(real_time_metrics.date, stablecoin_data.date, fundamental_data.date) as date
    , txns
    , dau
    , fees_native
    , fees
    , coalesce(real_time_metrics.stablecoin_transfer_volume, stablecoin_data.stablecoin_transfer_volume) as stablecoin_transfer_volume
    , coalesce(real_time_metrics.stablecoin_total_supply, stablecoin_data.stablecoin_total_supply) as stablecoin_total_supply
    , stablecoin_txns
    , stablecoin_dau
    , artemis_stablecoin_transfer_volume
    , artemis_stablecoin_txns
    , artemis_stablecoin_dau
    , p2p_stablecoin_transfer_volume
    , p2p_stablecoin_txns
    , p2p_stablecoin_dau
    , stablecoin_tokenholder_count
    , p2p_stablecoin_tokenholder_count
    , p2p_stablecoin_total_supply
    -- timestamp columns
    , sysdate() as created_on
    , sysdate() as modified_on
from real_time_metrics
full join fundamental_data using (date)
full join stablecoin_data using (date)
