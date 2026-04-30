{{
    config(
        materialized="view",
        database="GOLD",
        schema="EQUITIES",
        tags=["nextgen_equities", "ai_agent_enabled"],
        group="nextgen_equities",
        snowflake_warehouse='EQUITIES_XS'
    )
}}

/*
    Vendor Translations - Unified metric mapping layer

    Combines ID-range and string-based vendor mappings with metadata from:
    - vendor_financial_statements_ranges_seed: ID-range based matches (primary)
    - vendor_metric_mapping_seed: String-based matches (fallback)
    - artemis_equity_financial_statements_seed: Statement structure metadata (statement_type, section, etc.)
    - dim_equity_metrics: Canonical metric metadata (friendly_name, unit, etc.)
*/

-- ID-based matches (primary)
select
    vir.metric_key,
    vir.statement_type,
    vir.vendor,
    'id_range' as match_type,
    vir.range_start,
    vir.range_end,
    null as match_string,
    vir.include_exclude,
    vir.display_name_override,
    vir.section,
    vir.parent_key,
    -- Additional metadata from dim_equity_metrics
    gem.metric_friendly_name,
    gem.unit,
    gem.description,
    -- Additional metadata from dim_equity_financial_statements
    dli.display_name as line_item_display_name,
    dli.line_type,
    dli.depth,
    dli.sort_order
from {{ ref('vendor_financial_statements_ranges_seed') }} vir
left join {{ ref('dim_equity_metrics') }} gem
    on vir.metric_key = gem.metric_key
left join {{ ref('artemis_equity_financial_statements_seed') }} dli
    on vir.metric_key = dli.metric_key
    and vir.statement_type = dli.statement_type

union all

-- String-based matches (fallback)
-- Gets statement_type from artemis_equity_financial_statements_seed via metric_key
select
    vmm.metric_key,
    dli.statement_type,
    vmm.source as vendor,
    'string' as match_type,
    null as range_start,
    null as range_end,
    lower(vmm.original_metric_name) as match_string,
    'include' as include_exclude,
    null as display_name_override,
    null as section,
    null as parent_key,
    -- Additional metadata from dim_equity_metrics
    gem.metric_friendly_name,
    gem.unit,
    gem.description,
    -- Additional metadata from dim_equity_financial_statements
    dli.display_name as line_item_display_name,
    dli.line_type,
    dli.depth,
    dli.sort_order
from {{ ref('vendor_metric_mapping_seed') }} vmm
inner join {{ ref('artemis_equity_financial_statements_seed') }} dli
    on vmm.metric_key = dli.metric_key
left join {{ ref('dim_equity_metrics') }} gem
    on vmm.metric_key = gem.metric_key
where vmm.company_ticker is null or vmm.company_ticker = ''
