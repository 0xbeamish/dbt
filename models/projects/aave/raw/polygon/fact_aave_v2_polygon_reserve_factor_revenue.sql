{{
    config(
        meta={"share_view_name": "fact_v2_poylgon_reserve_factor_revenue"},
        post_hook="{{ set_share_view_name_comment() }}",
        materialized="table",
        snowflake_warehouse="AAVE",
        database="RESULTS",
        schema="EZ_METRICS_RAW",
    )
}}

{{ aave_v2_reserve_factor_revenue('polygon', '0xe8599F3cc5D38a9aD6F3684cd5CEa72f10Dbc383', 'AAVE V2')}}