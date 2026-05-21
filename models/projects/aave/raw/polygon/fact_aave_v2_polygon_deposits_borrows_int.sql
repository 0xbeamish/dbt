{{
    config(
        materialized="incremental",
        unique_key = ["date", "reserve"],
        snowflake_warehouse="AAVE",
        database="RESULTS",
        schema="EZ_METRICS_RAW",
    )
}}

{{ aave_deposits_borrows_int('polygon', '0x8dff5e27ea6b7ac08ebfdf9eb090f32ee9a30fcf', '0x8dff5e27ea6b7ac08ebfdf9eb090f32ee9a30fcf')}}