{{
    config(
        meta={"share_view_name": "ez_pendle_trades"},
        post_hook="{{ set_share_view_name_comment() }}",
        materialized="view",
        snowflake_warehouse="PENDLE",
        database="RESULTS",
        schema="EZ_METRICS_RAW",
    )
}}

SELECT * FROM {{ ref("fact_pendle_trades") }}