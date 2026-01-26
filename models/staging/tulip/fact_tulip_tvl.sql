{{ config(
    materialized="table",
    snowflake_warehouse="ANALYTICS_XL"
) }}

{{ forward_filled_address_balances(
    chain='solana',
    artemis_application_id='tulip',
    type='pool'
) }}
