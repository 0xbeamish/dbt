{{
    config(
        materialized="table",
        snowflake_warehouse="METEORA",
    )
}}

With coins_minted as (
    select
        block_timestamp::date as date,
        count(distinct coins_minted_address) as coins_minted
    from {{ ref("fact_meteora_dbc_coins_minted") }}
    group by 1
)
, graduated_tokens as (
    select
        date,
        count(distinct migrated_token) as graduated_tokens
    from {{ ref("fact_meteora_dbc_tokens_graduated") }}
    group by 1
)

, aggregated_fdmc as (
    select
        date,
        sum(aggregated_fdmc_usd) as aggregated_fdmc_usd
    from {{ ref("fact_meteora_dbc_aggregated_fdmc") }}
    group by 1
)

, swap_metrics as (
    select
        date,
        SUM(unique_traders) as dau,
        SUM(number_of_swaps) as spot_txns,
        SUM(trading_volume) as spot_volume
    from {{ ref("fact_meteora_dbc_swap_metrics") }}
    group by 1
)

, fees as (
     select
        date,
        SUM(TRADING_FEES_USD) as trading_fees,
        SUM(PROTOCOL_FEES_USD) as protocol_fees,
        SUM(REFERRAL_FEES_USD) as referral_fees,
        SUM(total_fees) as fees
    from {{ ref("fact_meteora_dbc_fees_and_volume") }}
    group by 1
)
, date_spine as (
    select
        date
    from {{ ref("dim_date_spine") }}
    where date between '2025-04-23' and to_date(sysdate()) - 1
)
SELECT 
    d.date,
    coins_minted.coins_minted,
    graduated_tokens.graduated_tokens,
    aggregated_fdmc.aggregated_fdmc_usd,
    swap_metrics.dau,
    swap_metrics.spot_txns,
    swap_metrics.spot_volume,
    fees.fees,
    fees.trading_fees,
    fees.protocol_fees,
    fees.referral_fees
FROM date_spine d
LEFT JOIN coins_minted ON d.date = coins_minted.date
LEFT JOIN aggregated_fdmc ON d.date = aggregated_fdmc.date
LEFT JOIN swap_metrics ON d.date = swap_metrics.date
LEFT JOIN fees ON d.date = fees.date
LEFT JOIN graduated_tokens ON d.date = graduated_tokens.date