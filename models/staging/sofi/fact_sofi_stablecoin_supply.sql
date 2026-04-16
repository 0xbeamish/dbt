{{
    config(
        materialized="incremental",
        snowflake_warehouse="SOFI",
        unique_key="date",
        incremental_strategy="merge"
    )
}}

with mint_burns as (
    select
        block_timestamp::date as date,
        sum(
            case
                when from_address = '0x0000000000000000000000000000000000000000'
                then amount
                else 0
            end
        ) as minted,
        sum(
            case
                when to_address = '0x0000000000000000000000000000000000000000'
                then amount
                else 0
            end
        ) as burned
    from {{ source("ETHEREUM_FLIPSIDE", "ez_token_transfers") }}
    where
        contract_address = '0x0cb6d03b0ac88a463f67b7ad99f9f3ec4678092e'
        and (
            from_address = '0x0000000000000000000000000000000000000000'
            or to_address = '0x0000000000000000000000000000000000000000'
        )
        and block_timestamp >= '2025-12-09'
        {% if is_incremental() %}
            and block_timestamp::date >= (select dateadd(day, -3, max(date)) from {{ this }})
        {% endif %}
    group by 1
),
date_spine as (
    select date
    from {{ ref("dim_date_spine") }}
    where date >= {% if is_incremental() %}(select dateadd(day, -3, max(date)) from {{ this }}){% else %}'2025-12-09'{% endif %}
        and date < to_date(sysdate())
),
{% if is_incremental() %}
prior_supply as (
    -- Anchor cumulative sum to supply on day before the incremental window,
    -- regardless of whether mint/burn events occurred in the window.
    select coalesce(stablecoin_total_supply, 0) as supply
    from {{ this }}
    where date = (select dateadd(day, -1, min(date)) from date_spine)
),
{% endif %}
daily_supply as (
    select
        ds.date,
        coalesce(mb.minted, 0) - coalesce(mb.burned, 0) as net_change
    from date_spine ds
    left join mint_burns mb on ds.date = mb.date
)
select
    date,
    {% if is_incremental() %}
        coalesce((select supply from prior_supply), 0) +
    {% endif %}
    sum(net_change) over (order by date) as stablecoin_total_supply
from daily_supply
