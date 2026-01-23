{{ config(
    materialized= "incremental",
    snowflake_warehouse="LAYERZERO"
,
        enabled=false,) }}

{{ get_layerzero_dvn_fees_for_chain('blast') }}