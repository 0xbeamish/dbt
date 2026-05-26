{{
    config(
        meta={"share_view_name": "fact_goldfinch_tokenholders"},
        post_hook="{{ set_share_view_name_comment() }}",
        materialized = 'table',
        snowflake_warehouse = 'GOLDFINCH',
        database = 'RESULTS',
        schema = 'EZ_METRICS_RAW',
    )
}}

{{ token_holders('ethereum', '0xdab396ccf3d84cf2d07c4454e10c8a6f5b008d2b', '2021-10-22')}}
