{{ config(materialized="table", snowflake_warehouse="CENTRIFUGE") }}
with
tokenized_metrics as (
    select 
        date
        , chain
        , 'JAAA' as token
        , sum(balance_raw / 1e6) as tokenized_market_cap
        , sum(case when balance_raw > 0 then 1 else 0 end) as token_holder_count
    from {{ ref("fact_centrifuge_JAAA_balances") }}
    group by 1, 2
    union all
    select 
        date
        , chain
        , 'JTRSY' as token
        , sum(balance_raw / 1e6) as tokenized_market_cap
        , sum(case when balance_raw > 0 then 1 else 0 end) as token_holder_count
    from {{ ref("fact_centrifuge_JTRSY_balances") }}
    group by 1, 2
)

select 
    date
    , chain
    , token
    , tokenized_market_cap
    , round(tokenized_market_cap - lag(tokenized_market_cap) over (partition by token, chain order by date), 2) as tokenized_market_cap_net_change
    , token_holder_count
from tokenized_metrics