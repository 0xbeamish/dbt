{{
    config(
        materialized="view",
        database="GOLD",
        snowflake_warehouse="EQUITIES_S",
        schema="PRIVATE_COMPANY",
        tags=["nextgen_equities"]
    )
}}

/*
    GOLD layer: Private Company Financial Metrics

    Passthrough view over Silver layer. Exists so that
    fact_equities_internal_financial_metrics can ref gold-layer models from all
    source pipelines (EDGAR, Artemis extraction, private company extraction).

    Source: silver_private_company_financial_metrics
*/

select * from {{ ref('silver_private_company_financial_metrics') }}
