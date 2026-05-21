{{
    config(
        materialized="table",
        snowflake_warehouse="PUMPFUN",
        alias="fact_pumpfun_metrics",
    )
}}

with pumpfun_metrics as (
    select
        block_timestamp::date as date,
        sum(coalesce(swap_to_amount_usd, swap_from_amount_usd)) as launchpad_volume,
        sum(fee) as launchpad_fees,
        count(distinct creator) as launchpad_creator,
        sum(creator_fee) as launchpad_creator_fees
    from {{ ref('fact_pumpfun_trades_full_history') }}
    where date > '2024-05-31'
    group by 1
)

, direct_decoded_fees as (
    select
        date,
        fee_usd as direct_launchpad_fees,
        coalesce(creator_fee_usd, 0) + coalesce(cashback_fee_usd, 0) as direct_launchpad_creator_fees
    from {{ ref('fact_pumpfun_direct_decoded_fees') }}
)

, dex_swaps as (
    select
        block_timestamp::date as date,
        count(*) as launchpad_txns,
        count(distinct swapper) as launchpad_dau
    from {{ source("SOLANA_FLIPSIDE_DEFI", "ez_dex_swaps") }}
    where program_id = '6EF8rrecthR5Dkzon8Nwu78hRvfCKubJ14M5uBEwF6P'
    group by date
)

, coins_minted as (
    select
        date,
        count(distinct mint_address) as coins_minted
    from {{ ref("fact_pumpfun_coins_minted") }}
    group by 1
)

, tokens_graduated as (
    select
        date,
        count(distinct mint_address) as tokens_graduated
    from {{ ref("fact_pumpfun_tokens_graduated") }}
    group by 1
)

, migration_percentage as (
    select
        c.date,
        c.coins_minted,
        t.tokens_graduated,
        ROUND(t.tokens_graduated / c.coins_minted, 4) as migration_percentage
    FROM coins_minted c
    left join tokens_graduated t on c.date = t.date
)

, aggregated_fdmc as (
    select
        date,
        aggregated_fdmc_usd
    from {{ ref("fact_pumpfun_aggregated_fdmc") }}
)

select
    date,
    dex_swaps.launchpad_dau,
    dex_swaps.launchpad_txns,
    pumpfun_metrics.launchpad_volume,
    coalesce(direct_decoded_fees.direct_launchpad_fees, pumpfun_metrics.launchpad_fees) as launchpad_fees,
    pumpfun_metrics.launchpad_creator,
    coins_minted.coins_minted,
    tokens_graduated.tokens_graduated,
    coalesce(direct_decoded_fees.direct_launchpad_creator_fees, pumpfun_metrics.launchpad_creator_fees) as launchpad_creator_fees,
    migration_percentage.migration_percentage,
    aggregated_fdmc.aggregated_fdmc_usd
from pumpfun_metrics
left join dex_swaps using(date)
left join coins_minted using(date)
left join tokens_graduated using(date)
left join migration_percentage using(date)
left join aggregated_fdmc using(date)
left join direct_decoded_fees using(date)