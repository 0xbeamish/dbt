{{
    config(
        materialized="incremental",
        unique_key = ["date", "reserve"],
        snowflake_warehouse="AAVE",
        database="aave",
        schema="raw",
        alias="fact_v2_polygon_deposits_borrows_int",
    )
}}

{{ aave_deposits_borrows_int('polygon', '0x8dff5e27ea6b7ac08ebfdf9eb090f32ee9a30fcf', '0x8dff5e27ea6b7ac08ebfdf9eb090f32ee9a30fcf')}}