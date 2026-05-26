{{
    config(
        meta={"share_view_name": "fact_aave_treasury"},
        post_hook="{{ set_share_view_name_comment() }}",
        materialized="view",
        snowflake_warehouse="AAVE",
        database="RESULTS",
        schema="EZ_METRICS_RAW",
    )
}}

with base as (
        SELECT * FROM {{ref("fact_aave_aavura_treasury")}}
        UNION ALL
        SELECT * FROM {{ref("fact_aave_v2_collector")}}
        UNION ALL
        SELECT * FROM {{ref("fact_aave_safety_module")}}
        UNION ALL
        SELECT * FROM {{ref("fact_aave_ecosystem_reserve")}}
    )
select
    date
    , chain
    , token_address
    , amount_nominal as amount_native
    , amount_usd as amount
from base
