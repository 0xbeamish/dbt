{{
    config(
        materialized="table",
        snowflake_warehouse="JANUS_HENDERSON",
        database="janus_henderson",
        schema="core",
        alias="ez_metrics_by_chain",
        tags=["ai_agent_enabled", "production"]
    )
}}

with janus_metrics as (
    select 
        date
        , chain
        , sum(tokenized_market_cap) as tokenized_market_cap
        , sum(tokenized_market_cap_net_change) as tokenized_market_cap_net_change
        , sum(token_holder_count) as token_holder_count
    from {{ ref("fact_centrifuge_tokenized_metrics") }}
    group by 1, 2
)
, date_spine as (
    {{ custom_date_spine(ctes_list=[
        'janus_metrics'
    ], column_name='chain') }}
)

select 
    date_spine.date
    , date_spine.chain
    , janus_metrics.tokenized_market_cap
    , janus_metrics.tokenized_market_cap_net_change
    , janus_metrics.token_holder_count
from date_spine
left join janus_metrics using (date, chain)