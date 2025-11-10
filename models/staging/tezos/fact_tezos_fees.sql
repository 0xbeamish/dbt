{{
    config(
        materialized="table",
        snowflake_warehouse="TEZOS",
    )
}}

with tezos_data as (
    select
        date(timestamp) as date
        , sum(
            reward_delegated
            + reward_staked_own
            + reward_staked_edge
            + reward_staked_shared
            + bonus_delegated
            + bonus_staked_own
            + bonus_staked_edge
            + bonus_staked_shared
        ) as gross_emissions_raw
        , sum(
            reward_delegated
            + reward_staked_own
            + reward_staked_edge
            + reward_staked_shared
            + bonus_delegated
            + bonus_staked_own
            + bonus_staked_edge
            + bonus_staked_shared
        ) / 1e6 as gross_emissions_native
        , sum(fees) as fees_raw
        , sum(fees) / 1e6 as fees_native
        , (gross_emissions_raw + fees_raw) / 1e6 as total_rewards_native
    from {{ source("raw_tezos_blocks", "raw_tezos_blocks") }}
    group by 1
)
select
    date
    , gross_emissions_raw
    , gross_emissions_native
    , fees_raw
    , fees_native
    , total_rewards_native
from tezos_data
order by date desc
