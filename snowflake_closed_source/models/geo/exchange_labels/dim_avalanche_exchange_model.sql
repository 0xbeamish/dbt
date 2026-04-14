{{ config(materialized="table", snowflake_warehouse="EXCHANGE_LABELS") }}
{{ exchange_model("avalanche") }}
