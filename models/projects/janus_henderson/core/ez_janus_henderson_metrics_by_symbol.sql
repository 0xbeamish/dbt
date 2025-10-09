{{
    config(
        materialized="table",
        snowflake_warehouse="JANUS_HENDERSON",
        database="janus_henderson",
        schema="core",
        alias="ez_metrics_by_symbol",
    )
}}

select 
    date
    , token as symbol
    , sum(tokenized_market_cap) as tokenized_market_cap
    , sum(tokenized_market_cap_net_change) as tokenized_market_cap_net_change
    , sum(token_holder_count) as token_holder_count
from {{ ref("fact_centrifuge_tokenized_metrics") }}
group by 1, 2