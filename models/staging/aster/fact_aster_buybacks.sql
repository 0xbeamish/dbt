{{
    config(
        materialized="incremental",
        snowflake_warehouse="ASTER",
        unique_key="date",
        incremental_strategy="merge",
    )
}}

{#
    Aster buyback tracking: ASTER token purchases sent to buyback wallets.
    Uses nextgen BSC events (Goldsky pipeline) since Flipside BSC does not index the ASTER token.

    ASTER token: 0x000ae314e2a2172a039b26378814c252734f556a

    Buyback wallets (multiple stages):
      Stage 5: 0x573ca9ff6b7f164dff513077850d5cd796006ff4
      Stage 6 automatic (40% of fees): 0x664827c71193018d7843f0d0f41a5d0d6dcebe0f
      Stage 6 strategic (20-40% of fees): 0xe5779aeef4ccc5ec4fd78f008063d7dc4d0a780c

    ERC-20 Transfer event: topics[1] = from (padded), topics[2] = to (padded), data = amount (uint256)
#}

with date_spine as (
    select date
    from {{ ref("dim_date_spine") }}
    where date between '2024-07-05' and to_date(sysdate())
    {% if is_incremental() %}
        and date >= dateadd(day, -3, (select max(date) from {{ this }}))
    {% endif %}
)

, raw_transfers as (
    select
        block_timestamp::date as date,
        PC_DBT_DB.PROD.HEX_TO_INT(data)::float / 1e18 as aster_amount
    from PC_DBT_DB.PROD.FACT_BSC_EVENTS
    where contract_address = '0x000ae314e2a2172a039b26378814c252734f556a'
        and topic_zero = '0xddf252ad1be2c89b69c2b068fc378daa952ba7f163c4a11628f55a4df523b3ef'
        and lower(right(topics[2]::string, 40)) in (
            '573ca9ff6b7f164dff513077850d5cd796006ff4',
            '664827c71193018d7843f0d0f41a5d0d6dcebe0f',
            'e5779aeef4ccc5ec4fd78f008063d7dc4d0a780c'
        )
        {% if is_incremental() %}
            and block_timestamp >= dateadd(day, -3, (select max(date) from {{ this }}))
        {% endif %}
)

, daily_buybacks as (
    select
        date,
        sum(coalesce(aster_amount, 0)) as buyback_native
    from raw_transfers
    group by 1
)

, aster_prices as (
    {{ get_coingecko_metrics("aster-2") }}
)

, buybacks_with_prices as (
    select
        db.date,
        db.buyback_native,
        db.buyback_native * coalesce(ap.price, 0) as buyback
    from daily_buybacks db
    left join aster_prices ap using (date)
)

, sparse as (
    select
        ds.date,
        coalesce(bwp.buyback, 0) as buyback,
        coalesce(bwp.buyback_native, 0) as buyback_native
    from date_spine ds
    left join buybacks_with_prices bwp using (date)
)

{% if is_incremental() %}
, prior_cumulative as (
    select coalesce(max(cumulative_buyback_native), 0) as prior_total
    from {{ this }}
    where date < dateadd(day, -3, (select max(date) from {{ this }}))
)
{% endif %}

select
    date,
    buyback,
    buyback_native,
    sum(buyback_native) over (order by date)
    {% if is_incremental() %}
        + (select prior_total from prior_cumulative)
    {% endif %}
    as cumulative_buyback_native
from sparse
