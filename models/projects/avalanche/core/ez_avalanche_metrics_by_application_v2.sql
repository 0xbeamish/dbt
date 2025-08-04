-- depends_on {{ ref("fact_avalanche_transactions_v2") }}
{{
    config(
        materialized="table",
        snowflake_warehouse="AVALANCHE_MD",
        database="avalanche",
        schema="core",
        alias="ez_metrics_by_application_v2",
        tags=["ez_metrics"],
    )
}}

{{ get_fundamental_data_for_chain_by_application("avalanche", "v2") }}
