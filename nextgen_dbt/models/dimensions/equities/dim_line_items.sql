{{
    config(
        materialized="table",
        database="GOLD",
        schema="EQUITIES"
    )
}}

/*
    Canonical Line Items Dimension

    SINGLE SOURCE OF TRUTH for all financial statement line items.
    Income Statement (IS), Balance Sheet (BS) and Cash Flow Statement (CF).

*/

select
    line_item_key,
    statement_type,
    display_name,
    section,
    parent_key,
    line_type,
    depth,
    sort_order
from {{ ref('dim_line_items_seed') }}
