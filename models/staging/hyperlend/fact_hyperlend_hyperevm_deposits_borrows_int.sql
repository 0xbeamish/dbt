{{
    config(
        materialized="incremental",
        unique_key = ["date", "reserve"],
        snowflake_warehouse="HYPERLEND",
    )
}}

{{ aave_deposits_borrows_int('hyperevm', '0x00A89d7a5A02160f20150EbEA7a2b5E4879A1A8b', '0x8CB4310dD38F6fD59388C9DE225f328092bdC379')}}