{{
    config(
        materialized='incremental',
        snowflake_warehouse=var('snowflake_warehouse', default='BANANAGUN'),
        unique_key=['transaction_hash', 'dex_platform'],
        incremental_strategy = 'merge'
    )
}}

{{ get_bananagun_trades('solana') }}