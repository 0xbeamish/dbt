{{ config(materialized="view", snowflake_warehouse="PLASMA", tags=["realtime"], group="realtime") }}



with plasma_transfers as (
            select 
                block_timestamp
                , date
                , is_mint
                , is_burn
                , amount
                , transfer_volume
                , inflow
            from {{ ref("fact_plasma_stablecoin_transfers") }}
    )
    , group_by_date as (
        select 
            date
            , sum(transfer_volume) as stablecoin_transfer_volume
            , sum(inflow) as inflow
        from plasma_transfers
        group by 1
    )
    
select
    date
    , stablecoin_transfer_volume
    , sum(inflow) over (order by date) as stablecoin_total_supply
from group_by_date