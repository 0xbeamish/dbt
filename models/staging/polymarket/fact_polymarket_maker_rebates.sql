{{
    config(
        materialized="incremental",
        snowflake_warehouse="POLYMARKET",
        unique_key="date",
        incremental_strategy="delete+insert",
        incremental_predicates=["DBT_INTERNAL_DEST.date >= dateadd(day, -14, current_date())"]
    )
}}

with transfers as (
    select
        dateadd(day, -1, block_timestamp::date) as date,
        to_address,
        amount
    from {{ source("POLYGON_FLIPSIDE", "ez_token_transfers") }}
    where
        contract_address = '0xc011a7e12a19f7b1f670d46f03b03f3342e82dfb'
        and from_address = '0x3a9418b2651c8164db5ebc56f12008137865e0f7' -- Maker rebate contract
        and to_address != '0x2d507657ca4ebcc8f9a38f6764c07310b66dea54' -- Internal address
        -- Transfers settle one day after maker activity; this keeps activity dates >= 2026-05-01.
        and block_timestamp::date > '2026-05-01'
        and amount > 0
        {% if is_incremental() %}
            -- Keep this window aligned with the delete-predicate window above
            -- so the SELECT never produces dates the delete didn't clear (dupes).
            and dateadd(day, -1, block_timestamp::date) >= dateadd(day, -14, current_date())
        {% endif %}
),

daily as (
    select
        date,
        sum(amount) as maker_rebates,
        count(distinct to_address) as maker_rebate_makers
    from transfers
    group by 1
),

date_spine as (
    select date
    from {{ ref("dim_date_spine") }}
    where date >= '2026-05-01'
        and date < to_date(sysdate())
        {% if is_incremental() %}
            and date >= dateadd(day, -14, current_date())
        {% endif %}
)

select
    date_spine.date,
    coalesce(daily.maker_rebates, 0) as maker_rebates,
    coalesce(daily.maker_rebate_makers, 0) as maker_rebate_makers
from date_spine
left join daily using (date)
