{{config(
    materialized="incremental",
    snowflake_warehouse="HYPEREVM",
    unique_key="block_number"
    )
}}

{{ clean_goldsky_blocks("hyperevm") }}
