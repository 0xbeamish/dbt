{{
    config(
        materialized="view",
        database="GOLD",
        schema="EQUITIES"
    )
}}

-- ID-based matches (primary)
select
    line_item_key,
    statement_type,
    vendor,
    'id_range' as match_type,
    range_start,
    range_end,
    null as match_string,
    include_exclude,
    display_name_override,
    section,
    parent_key
from {{ ref('vendor_id_ranges_seed') }}

union all

-- String-based matches (fallback)
select
    line_item_key,
    statement_type,
    vendor,
    'string' as match_type,
    null as range_start,
    null as range_end,
    lower(match_string) as match_string,
    'include' as include_exclude,
    null as display_name_override,
    null as section,
    null as parent_key
from {{ ref('vendor_string_matches_seed') }}
