{{ config(materialized="table", snowflake_warehouse="EVM_ADDRESS_PROPAGATION") }}
{{ evm_address_propagation("avalanche") }}
