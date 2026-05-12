{{
    config(
        materialized="view",
        database="GOLD",
        snowflake_warehouse="EQUITIES_S",
        schema="NON_GAAP",
        tags=["nextgen_equities_weekly"],
        group="nextgen_equities_weekly"
    )
}}

/*
    GOLD layer: Non-GAAP Financial Metrics

    Passthrough view over Silver layer. Exists so that
    fact_equities_internal_financial_metrics can ref gold-layer models from both
    EDGAR and Artemis extraction pipelines.

    Source: silver_non_gaap_financial_metrics
*/

select * from {{ ref('silver_non_gaap_financial_metrics') }}
