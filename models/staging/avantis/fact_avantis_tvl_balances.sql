{{
    config(
        materialized="incremental",
        snowflake_warehouse="AVANTIS",
        unique_key="unique_id"
    )

}}

{{ forward_filled_address_balances(
        artemis_application_id='avantis'
        , type='perps_pool'
        , chain='base'
)}}
