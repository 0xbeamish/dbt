{{
    config(
        materialized="incremental",
        unique_key=["unique_id"],
        incremental_strategy="merge",
        cluster_by=["cik", "period_end_date"],
        database="SILVER",
        snowflake_warehouse="EQUITIES_XL",
        schema="SEC_EDGAR",
        tags=["nextgen_equities"]
    )
}}

/*
    SILVER layer: SEC EDGAR Dimensional Financial Metrics

    Transforms bronze dimensional facts into standardized metrics with fiscal
    period derivation and deduplication.

    Key transformations:
      1. Fiscal year/period derivation from period dates + fiscal_year_end
      2. Currency extraction from unit_ref
      3. Dedup by latest filing per (cik, concept, fiscal year/period,
         dimension_axis, dimension_member/typed_member_value, currency)

    No YTD-to-standalone or Q4 derivation in v1 — dimensional breakdowns often
    lack complete quarterly coverage needed for derivation. YTD rows are retained
    as-is. Can be added in v2 if needed.

    Source: bronze_sec_xbrl_dimensional_facts
*/

with bronze as (
    select *
    from {{ ref('bronze_sec_xbrl_dimensional_facts') }}
    {% if is_incremental() %}
    where ingested_at > (
        select coalesce(max(ingested_at), '1900-01-01'::timestamp_ntz) - interval '3 days'
        from {{ this }}
    )
    {% endif %}
),

with_fiscal as (
    select
        *,

        {# Parse fiscal_year_end MMDD string into month number #}
        try_cast(left(fiscal_year_end, 2) as integer) as fy_end_month,

        {# Duration in months for period classification #}
        case
            when period_type = 'duration'
            then datediff('month', period_start_date, period_end_date)
            else null
        end as period_months,

        {# Currency from unit_ref #}
        case
            when unit_ref ilike '%usd%' then 'USD'
            when unit_ref ilike '%eur%' then 'EUR'
            when unit_ref ilike '%gbp%' then 'GBP'
            when unit_ref ilike '%jpy%' then 'JPY'
            when unit_ref ilike '%cny%' or unit_ref ilike '%cnh%' then 'CNY'
            else upper(replace(replace(unit_ref, 'iso4217:', ''), 'ISO4217:', ''))
        end as currency,

        {# Reference date for fiscal year classification #}
        case
            when period_type = 'duration'
            then dateadd('day',
                datediff('day', period_start_date, period_end_date) / 2,
                period_start_date)
            when day(period_end_date) <= 5
            then dateadd('day', -day(period_end_date), period_end_date)
            else period_end_date
        end as fiscal_ref_date,

        {# Reference month for fiscal quarter classification #}
        case
            when period_type = 'duration'
            then month(dateadd('day',
                datediff('day', period_start_date, period_end_date) / 2,
                period_start_date))
            when day(period_end_date) <= 5
            then month(dateadd('day', -day(period_end_date), period_end_date))
            else month(period_end_date)
        end as quarter_ref_month

    from bronze
),

with_periods as (
    select
        *,

        {# Fiscal year #}
        case
            when fy_end_month is null then year(fiscal_ref_date)
            when month(fiscal_ref_date) <= fy_end_month then year(fiscal_ref_date)
            else year(fiscal_ref_date) + 1
        end as fiscal_year,

        {# Fiscal quarter number #}
        case
            when fy_end_month is null then ceil(quarter_ref_month / 3.0)
            else floor(
                mod(quarter_ref_month - fy_end_month - 1 + 12, 12) / 3
            ) + 1
        end as fiscal_quarter_number,

        {# Fiscal period class #}
        case
            when period_type = 'duration' then
                case
                    when period_months between 11 and 13 then 'FY'
                    when period_months between 2 and 4 then 'Q'
                    when period_months between 5 and 7 then 'YTD_Q2'
                    when period_months between 8 and 10 then 'YTD_Q3'
                    else 'OTHER'
                end
            when period_type = 'instant' then
                case
                    when fy_end_month is not null
                         and month(fiscal_ref_date) = fy_end_month then 'FY'
                    when form_type in ('10-K', '10-K/A', '20-F', '20-F/A') then 'FY'
                    when form_type in ('10-Q', '10-Q/A') then 'Q'
                    else 'OTHER'
                end
            else 'OTHER'
        end as period_class

    from with_fiscal
),

standardized as (
    select
        accession_number,
        cik,
        ticker,
        company_name,
        primary_document_url,
        xbrl_instance_url,
        form_type,
        filing_date,
        report_date,
        fiscal_year_end,
        html_anchor_id,
        source_file,
        source_line,
        concept,
        concept_name,
        label,
        terse_label,
        value,
        unit_ref,
        decimals,
        period_type,
        period_start_date,
        period_end_date,
        is_gaap,
        balance,
        currency,
        fiscal_year,
        fiscal_quarter_number,

        {# Dimension columns #}
        dimension_axis,
        dimension_axis_name,
        dimension_member,
        dimension_member_name,
        dimension_member_label,
        dimension_type,
        typed_member_value,
        dimension_count,
        dimension_hash,

        {# Full fiscal period string #}
        case
            when period_class = 'FY' then 'FY'
            when period_class = 'Q' then 'Q' || cast(fiscal_quarter_number as varchar)
            when period_class in ('YTD_Q2', 'YTD_Q3') then period_class
            else 'OTHER'
        end as fiscal_period,

        form_type like '%/A' as is_amendment,
        source_system,
        ingested_at

    from with_periods
    where fiscal_year is not null
),

{# Dedup: latest filing per logical grain. dimension_hash is excluded
   because the same fact reported in two filings (e.g. prior-period comp)
   can produce different hashes from different context_refs. #}
deduped as (
    select *
    from standardized
    qualify row_number() over (
        partition by cik, concept, fiscal_year, fiscal_period,
                     dimension_axis,
                     coalesce(dimension_member, typed_member_value, ''),
                     currency
        order by filing_date desc, report_date desc
    ) = 1
),

final as (
    select
        md5(
            'edgar_dim' || '|' || cast(cik as varchar) || '|'
            || concept || '|' || cast(fiscal_year as varchar) || '|'
            || fiscal_period || '|' || currency || '|'
            || dimension_axis || '|'
            || coalesce(dimension_member, typed_member_value, '')
        ) as unique_id,
        *
    from deduped
)

select * from final
