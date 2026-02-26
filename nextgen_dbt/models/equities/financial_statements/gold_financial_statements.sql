{{
    config(
        materialized="table",
        database="GOLD",
        snowflake_warehouse="EQUITIES_XS",
        schema="EQUITIES",
        tags=["nextgen_equities", "ai_agent_enabled"]
    )
}}

/*
    GOLD layer: Unified Financial Statements

    Production-ready financial statements combining:
    - Income Statement (IS)
    - Balance Sheet (BS)
    - Cash Flow Statement (CF)

    All statements use standardized line_item_keys and structure.
    Filter by statement_type to get individual statements.

    Usage:
    - WHERE statement_type = 'IS' for Income Statement
    - WHERE statement_type = 'BS' for Balance Sheet
    - WHERE statement_type = 'CF' for Cash Flow Statement
*/

select
    -- Primary Key
    unique_id,

    -- Identifiers
    cik,
    ticker,
    spglobal_company_id,

    -- Time dimensions
    fiscal_year,
    fiscal_period,
    period_start_date,
    period_end_date,
    report_date,

    -- Line item identification
    line_item_key,
    display_name,
    original_line_item,
    line_item_description,
    capiq_data_item_id,

    -- Classification
    statement_type,
    source_section,

    -- Structure (for UI rendering and hierarchy)
    section,
    parent_key,
    line_type,
    depth,

    -- Value
    value,
    currency,

    -- Ordering
    sort_order,
    presentation_order,
    section_order,
    item_order,

    -- Flags
    is_gaap,
    is_not_meaningful,

    -- Metadata
    source_system,
    updated_at

from {{ ref('silver_financial_statements') }}
order by cik, fiscal_year desc, fiscal_period desc, statement_type, sort_order, item_order
