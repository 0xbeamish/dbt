{{
    config(
        materialized="table",
        database="GOLD",
        schema="EQUITIES",
        tags=["nextgen_equities", "ai_agent_enabled"],
        group="nextgen_equities",
        snowflake_warehouse='EQUITIES_XS'
    )
}}

/*
    Canonical Line Items Dimension

    SINGLE SOURCE OF TRUTH for all financial statement line items.
    Income Statement (IS), Balance Sheet (BS) and Cash Flow Statement (CF).

*/

select
    metric_key as line_item_key,
    statement_type,
    display_name,
    section,
    parent_key,
    line_type,
    depth,
    sort_order
from {{ ref('artemis_equity_financial_statements_seed') }}
