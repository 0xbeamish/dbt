{{
    config(
        materialized="incremental",
        snowflake_warehouse="ANALYTICS_XL",
        unique_key=["date"],
    )
}}

--QUERY

-- Takes 12 min to run 2 month historic data on warehouse ANALYTICS_XL
with price as (
    {{ get_coingecko_price_with_current_day('tron') }}
)
, block_rewards as (
    SELECT
        b.datetime::date as date,
        b.block_number as number,
        CASE 
            WHEN b.block_number < 14228706 THEN 48
            ELSE 176
        END AS block_rewards_trx,
        block_rewards_trx * price.price as block_rewards
    FROM sonarx_tron.tron_share.blocks b
    left join price on b.datetime::date = price.date
    {% if is_incremental() %}
        where b.datetime::date >= (select dateadd('day', -3, max(date)) from {{ this }})
    {% endif %}
)
select
    date,
    'block_rewards' as incentive_type,
    sum(block_rewards) as token_incentives
from block_rewards
group by date
