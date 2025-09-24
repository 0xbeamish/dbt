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
    , sum(tokenized_mcap) as tokenized_mcap
    , sum(tokenized_mcap_change) as tokenized_mcap_change
    , sum(token_holder_count) as token_holder_count
from {{ ref("fact_centrifuge_tokenized_metrics") }}
group by 1, 2