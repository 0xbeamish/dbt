-- depends_on {{ ref("fact_ethereum_transactions_v2") }}
{{
    config(
        materialized="table",
        snowflake_warehouse="ETHEREUM_LG",
        database="ethereum",
        schema="core",
        alias="ez_metrics_by_application_v2",
        tags=["ez_metrics"],
    )
}}

{{ get_fundamental_data_for_chain_by_application("ethereum", "v2") }}
