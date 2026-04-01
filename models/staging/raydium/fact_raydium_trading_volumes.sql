{{
    config(
        materialized="incremental",
        unique_key="date",
        snowflake_warehouse="RAYDIUM",
    )
}}

with token_tvl as (
    select
        date
        , case
            when contract_address = 'solana:5eykt4usfv8p8njdtrepy1vzqkqzkvdp:native'
            then 'so11111111111111111111111111111111111111112'
            else contract_address
        end as token_address
        , sum(coalesce(balance, 0)) as token_tvl
    from {{ ref("fact_raydium_tvl") }}
    {% if is_incremental() %}
        where date >= (select dateadd('day', -3, max(date)) from {{ this }})
    {% endif %}
    group by 1, 2
)

, base_tokens as (
    select lower(token) as token
    from (
        values
            ('So11111111111111111111111111111111111111112'),
            ('EPjFWdd5AufqSSqeM2qN1xzybapC8G4wEGGkZwyTDt1v'),
            ('Es9vMFrzaCERmJfrF4H2FYD4KCoNkY11McCe8BenwNYB')
    ) as t(token)
)

, trades_with_tvl as (
    select
        t.block_timestamp
        , t.swapper
        , t.swap_from_amount_usd
        , t.swap_to_amount_usd
        , case
            when lower(t.swap_from_mint) in (select token from base_tokens)
            then coalesce(tvl_to.token_tvl, 0)
            when lower(t.swap_to_mint) in (select token from base_tokens)
            then coalesce(tvl_from.token_tvl, 0)
            else least(coalesce(tvl_from.token_tvl, 0), coalesce(tvl_to.token_tvl, 0))
        end as non_base_tvl
    from {{ ref("fact_raydium_trades") }} t
    left join token_tvl tvl_from
        on tvl_from.token_address = lower(t.swap_from_mint)
        and tvl_from.date = t.block_timestamp::date
    left join token_tvl tvl_to
        on tvl_to.token_address = lower(t.swap_to_mint)
        and tvl_to.date = t.block_timestamp::date
    where
        t.swap_from_amount_usd > 0
        and t.swap_to_amount_usd > 0
        and abs(
            ln(coalesce(nullif(t.swap_from_amount_usd, 0), 1)) / ln(10)
            - ln(coalesce(nullif(t.swap_to_amount_usd, 0), 1)) / ln(10)
        ) < 1
        {% if is_incremental() %}
            and t.block_timestamp::date >= (select dateadd('day', -3, max(date)) from {{ this }})
        {% else %}
            and t.block_timestamp::date >= date('2022-04-22')
        {% endif %}
)

select
    date_trunc('day', block_timestamp) as date
    , sum(coalesce(swap_from_amount_usd, swap_to_amount_usd, 0)) as trading_volume
    , count(distinct swapper) as unique_traders
    , count(*) as number_of_swaps
from trades_with_tvl
where non_base_tvl >= 5000
group by 1
order by 1 desc
