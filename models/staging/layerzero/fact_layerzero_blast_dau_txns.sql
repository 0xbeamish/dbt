{{ config(
    materialized= "incremental",
    snowflake_warehouse="LAYERZERO"
,
        enabled=false,) }}

{{ get_layerzero_dau_txns_for_chain('blast') }}