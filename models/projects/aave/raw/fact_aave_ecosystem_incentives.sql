{{
    config(
        meta={"share_view_name": "fact_aave_ecosystem_incentives"},
        post_hook="{{ set_share_view_name_comment() }}",
        materialized="view",
        snowflake_warehouse="AAVE",
        database="RESULTS",
        schema="EZ_METRICS_RAW",
    )
}}

with base as (
    SELECT * FROM {{ref("fact_aave_v3_arbitrum_ecosystem_incentives")}}
    UNION ALL
    SELECT * FROM {{ref("fact_aave_v2_avalanche_ecosystem_incentives")}}
    UNION ALL
    SELECT * FROM {{ref("fact_aave_v3_avalanche_ecosystem_incentives")}}
    UNION ALL
    SELECT * FROM {{ref("fact_aave_v3_base_ecosystem_incentives")}}
    UNION ALL
    SELECT * FROM {{ref("fact_aave_v3_bsc_ecosystem_incentives")}}
    UNION ALL
    SELECT * FROM {{ref("fact_aave_v2_ethereum_ecosystem_incentives")}}
    UNION ALL
    SELECT * FROM {{ref("fact_aave_v3_ethereum_ecosystem_incentives")}}
    UNION ALL
    SELECT * FROM {{ref("fact_aave_v3_optimism_ecosystem_incentives")}}
    UNION ALL
    SELECT * FROM {{ref("fact_aave_v2_polygon_ecosystem_incentives")}}
    UNION ALL
    SELECT * FROM {{ref("fact_aave_v3_polygon_ecosystem_incentives")}}
)
select
    date
    , chain
    , protocol
    , token_address
    , amount_nominal as amount_native
    , amount_usd as amount
FROM base
