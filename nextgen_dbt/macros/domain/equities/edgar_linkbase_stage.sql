{% macro edgar_linkbase_stage(
    raw_source_name,
    surrogate_key_name,
    surrogate_key_columns,
    select_columns,
    extra_ctes='',
    extra_joins=''
) %}
{#-
    Shared staging skeleton for SEC EDGAR XBRL linkbase models
    (stg_definitions, stg_presentation).

    Emits three CTEs (no leading `with`):
        1. filing_metadata — 3-day extraction_timestamp lookback on incremental
        2. <extra_ctes>     — caller-supplied CTEs (no trailing comma; macro adds)
        3. raw_rows         — `select * from raw_source` with incremental filter
        4. enriched         — MD5 surrogate key + caller's explicit projection,
                              INNER JOIN to filing_metadata for ingested_at.

    Caller is responsible for:
        - Wrapping in `with`
        - Writing the final `select … from enriched qualify …` (partition columns
          differ across linkbase models)
        - Supplying any classification or downstream CTEs after `enriched`

    Args:
        raw_source_name        Source table name in EDGAR_SEC_XBRL (e.g. 'raw_sec_xbrl_definition_relationships').
        surrogate_key_name     Output column name for the MD5 hash (e.g. 'definition_id').
        surrogate_key_columns  List of raw column names hashed into the surrogate key.
                               Hash is `coalesce(col, '') || '|' || …` matching prior inline form;
                               byte-stable with previously-materialized rows.
        select_columns         List of SQL expressions for enriched's projection.
                               Use `r.` prefix for raw columns and `r."ORDER" as <alias>` for renames.
        extra_ctes             Optional CTE definitions slotted between filing_metadata and raw_rows.
                               Use when an auxiliary table needs filing_metadata's incremental scope
                               (e.g. statement_roles in stg_presentation). No trailing comma.
        extra_joins            Optional join clauses appended to enriched's FROM.
                               Outer alias is `r`; reference filing_metadata as `fm`.

    Usage (stg_definitions):
        with {{ edgar_linkbase_stage(
            raw_source_name='raw_sec_xbrl_definition_relationships',
            surrogate_key_name='definition_id',
            surrogate_key_columns=['accession_number', 'role_uri', 'from_concept', 'to_concept', 'relationship_type'],
            select_columns=['r.accession_number', 'r.role_uri', ..., 'r."ORDER" as definition_order', ...]
        ) }}

        select * from enriched
        qualify row_number() over (partition by … order by ingested_at desc) = 1
-#}
{%- set lookback_days = get_lookback_days() -%}
filing_metadata as (
    select
        fm.accession_number,
        fm.extraction_timestamp
    from {{ source('EDGAR_SEC_XBRL', 'raw_sec_xbrl_filing_metadata') }} fm
    {% if is_incremental() %}
    where fm.extraction_timestamp > (
        select coalesce(max(ingested_at), '1900-01-01'::timestamp_ntz) - interval '{{ lookback_days }} days'
        from {{ this }}
    )
    {% endif %}
),
{%- if extra_ctes %}

{{ extra_ctes }},
{%- endif %}

raw_rows as (
    select *
    from {{ source('EDGAR_SEC_XBRL', raw_source_name) }} r
    {% if is_incremental() %}
    where r.accession_number in (select accession_number from filing_metadata)
    {% endif %}
),

enriched as (
    select
        md5(
            {%- for c in surrogate_key_columns %}
            coalesce(r.{{ c }}, ''){% if not loop.last %} || '|'{% endif %}
            {%- if not loop.last %} ||{% endif %}
            {%- endfor %}
        ) as {{ surrogate_key_name }},

        {%- for c in select_columns %}
        {{ c }},
        {%- endfor %}

        fm.extraction_timestamp as ingested_at
    from raw_rows r
    inner join filing_metadata fm
        on r.accession_number = fm.accession_number
    {{ extra_joins }}
)
{% endmacro %}
