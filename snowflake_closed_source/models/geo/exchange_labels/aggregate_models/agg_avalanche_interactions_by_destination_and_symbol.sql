{{
    config(
        materialized="incremental",
        unique_key=["from_address", "to_address", "contract_address"],
        snowflake_warehouse="EXCHANGE_LABELS",
    )
}}
{{ aggregated_interactions_by_destination_and_symbol("avalanche") }}
