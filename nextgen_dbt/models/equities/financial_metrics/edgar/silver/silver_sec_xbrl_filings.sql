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
    SILVER layer: SEC EDGAR Financial Metrics

    Transforms bronze XBRL facts into standardized financial metrics.

    Key transformations:
      1. Statement type codes (income_statement → IS, etc.)
      2. Fiscal year/period derivation from period dates + fiscal_year_end
         (midpoint for duration periods handles exclusive dates and 52/53-week calendars;
          day-1 adjustment for instant/BS periods)
      3. Currency extraction from unit_ref
      4. Dedup by latest filing per (company, concept, fiscal year/period, statement)
      5. YTD-to-standalone quarter derivation (CF, CI):
         10-Q cash flow and comprehensive income report YTD cumulative periods,
         not standalone quarters. Derives standalone Q2/Q3 from YTD values:
         a. Q2 = YTD_Q2 - Q1 (6-month cumulative minus Q1)
         b. Q3 = YTD_Q3 - YTD_Q2 (9-month minus 6-month cumulative)
            Fallback: Q3 = YTD_Q3 - Q1 - Q2 (when YTD_Q2 converted in prior batch)
         - Only additive flow metrics (is_q4_derivable = true)
      6. Q4 derivation (four-stage):
         a. Additive flow metrics (IS, CF, CI): Q4 = FY - (Q1 + Q2 + Q3)
         b. Weighted avg shares (WASO): Q4 = 4*FY - Q1 - Q2 - Q3
            (weighted-average identity, assumes equal quarter lengths)
         c. Per-share metrics (EPS): Q4 = Q4_NetIncome / Q4_WASO
            (computed from derived components via explicit concept mapping)
         d. Point-in-time statements (BS, SE): Q4 = FY value (copy, no subtraction)
         - Ratios/percentages (unit=pure) are not derived
      7. is_derived flag to distinguish derived values from as-reported
         derivation_method classifies the calculation type (e.g. q4_flow_subtraction)
         derivation_inputs captures the component values as VARIANT JSON for traceability

    Source: bronze_sec_xbrl_filings
*/

with bronze as (
    select *
    from {{ ref('bronze_sec_xbrl_filings') }}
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

        {# -- Statement type codes -- #}
        case statement_type
            when 'income_statement' then 'IS'
            when 'balance_sheet' then 'BS'
            when 'cashflow_statement' then 'CF'
            when 'stockholders_equity' then 'SE'
            when 'comprehensive_income_statement' then 'CI'
            else 'OTHER'
        end as stmt_type,

        {# -- Parse fiscal_year_end MMDD string into month number -- #}
        try_cast(left(fiscal_year_end, 2) as integer) as fy_end_month,

        {# -- Duration in months for period classification -- #}
        case
            when period_type = 'duration'
            then datediff('month', period_start_date, period_end_date)
            else null
        end as period_months,

        {# -- Currency from unit_ref -- #}
        case
            when unit_ref ilike '%usd%' then 'USD'
            when unit_ref ilike '%eur%' then 'EUR'
            when unit_ref ilike '%gbp%' then 'GBP'
            when unit_ref ilike '%jpy%' then 'JPY'
            when unit_ref ilike '%cny%' or unit_ref ilike '%cnh%' then 'CNY'
            else upper(replace(replace(unit_ref, 'iso4217:', ''), 'ISO4217:', ''))
        end as currency,

        {# -- Reference date for fiscal year classification.
              Duration periods use the midpoint to avoid both exclusive-date and
              52/53-week bleed issues. Instant (BS) periods use day-1 adjustment
              for the common exclusive-date convention. -- #}
        case
            when period_type = 'duration'
            then dateadd('day',
                datediff('day', period_start_date, period_end_date) / 2,
                period_start_date)
            when day(period_end_date) = 1
            then dateadd('day', -1, period_end_date)
            else period_end_date
        end as fiscal_ref_date,

        {# -- Reference month for fiscal quarter classification.
              For duration periods, midpoint month handles everything.
              For instant (BS) periods, 52/53-week calendars can push dates
              up to ~5 days into the next month (e.g. GD BS at Apr 3 for Q1,
              ADBE BS at Mar 4 for Q1). Snapping day<=5 to the previous month
              end gives the correct quarter. This is safe for fiscal_year because
              fiscal_year uses fiscal_ref_date (day-1 only), not this value. -- #}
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
    where statement_type in (
        'income_statement', 'balance_sheet', 'cashflow_statement',
        'stockholders_equity', 'comprehensive_income_statement'
    )
),

with_periods as (
    select
        *,

        {# -- Fiscal year: if fiscal_ref_date month is past FY-end month, it belongs to next FY.
              Uses midpoint (duration) or day-1 adjusted date (instant) for correct month. -- #}
        case
            when fy_end_month is null then year(fiscal_ref_date)
            when month(fiscal_ref_date) <= fy_end_month then year(fiscal_ref_date)
            else year(fiscal_ref_date) + 1
        end as fiscal_year,

        {# -- Which quarter of the fiscal year does the period fall in?
              Uses quarter_ref_month (midpoint for duration, day≤5 snap for instant)
              to handle both exclusive dates and 52/53-week calendar bleed. -- #}
        case
            when fy_end_month is null then ceil(quarter_ref_month / 3.0)
            else floor(
                mod(quarter_ref_month - fy_end_month - 1 + 12, 12) / 3
            ) + 1
        end as fiscal_quarter_number,

        {# -- Fiscal period for duration facts -- #}
        case
            when period_type = 'duration' then
                case
                    when period_months between 11 and 13 then 'FY'
                    when period_months between 2 and 4 then 'Q'
                    when period_months between 5 and 7 then 'YTD_Q2'
                    when period_months between 8 and 10 then 'YTD_Q3'
                    else 'OTHER'
                end
            {# -- Instant facts (balance sheet): infer from form_type -- #}
            when period_type = 'instant' then
                case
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
        stmt_type as statement_type,
        statement_description,
        presentation_order,
        parent_concept,
        role_uri,
        is_gaap,
        balance,
        currency,
        fiscal_year,
        fiscal_quarter_number,

        {# -- Full fiscal period string -- #}
        case
            when period_class = 'FY' then 'FY'
            when period_class = 'Q' then 'Q' || cast(fiscal_quarter_number as varchar)
            when period_class in ('YTD_Q2', 'YTD_Q3') then period_class
            else 'OTHER'
        end as fiscal_period,

        {# -- Is this a duration metric (IS, CF, CI) vs point-in-time (BS, SE)? -- #}
        stmt_type in ('IS', 'CF', 'CI') as is_duration_statement,

        {# -- Is this metric safe to derive Q4 via FY - (Q1+Q2+Q3)?
              Only additive monetary flow metrics qualify. Excluded:
              - Per-share metrics (EPS, DPS): different weighted-avg denominators each quarter
              - Weighted average shares: time-weighted averages are not additive
              - Ratios/percentages (unit=pure): not additive across periods -- #}
        stmt_type in ('IS', 'CF', 'CI')
            and concept_name not like '%PerShare%'
            and concept_name not like '%PerBasicShare%'
            and concept_name not like '%PerDilutedShare%'
            and concept_name not ilike '%WeightedAverageNumber%Share%'
            and unit_ref not ilike '%/shares%'
            and unit_ref not ilike '%pure%'
        as is_q4_derivable,

        form_type like '%/A' as is_amendment,
        source_system,
        ingested_at

    from with_periods
    where fiscal_year is not null
),

{# -- Reported: keep latest filing per (company, concept, fiscal year/period, statement).
     Only as-reported standalone periods (FY, Q1-Q4). YTD rows are excluded here
     and handled by the YTD derivation stage below. -- #}
reported as (
    select
        *,
        false as is_derived,
        null::varchar as derivation_method,
        null::variant as derivation_inputs
    from standardized
    where fiscal_period in ('FY', 'Q1', 'Q2', 'Q3', 'Q4')
    qualify row_number() over (
        partition by cik, concept, fiscal_year, fiscal_period, statement_type, currency
        order by filing_date desc, report_date desc
    ) = 1
),

{# -- ytd_pool: union of current-batch Q1/Q2/Q3/YTD values from standardized with
     prior-ingested Q1/Q2/Q3 from this table. Enables YTD-to-standalone derivation
     on incremental runs when Q1 arrived in an earlier batch. -- #}
ytd_pool as (
    select cik, concept, concept_name, fiscal_year, fiscal_period,
           statement_type, value, currency, period_start_date, period_end_date, filing_date
    from (
        select cik, concept, concept_name, fiscal_year, fiscal_period,
               statement_type, value, currency, period_start_date, period_end_date, filing_date
        from standardized
        where fiscal_period in ('Q1', 'Q2', 'Q3', 'YTD_Q2', 'YTD_Q3')

        {% if is_incremental() %}
        union all

        select
            cik, concept, concept_name,
            fiscal_year, fiscal_period, statement_type, value, currency,
            period_start_date, period_end_date, filing_date
        from {{ this }}
        where fiscal_period in ('Q1', 'Q2', 'Q3')
          and cik in (select distinct cik from standardized)
        {% endif %}
    )
    qualify row_number() over (
        partition by cik, concept, fiscal_year, fiscal_period, statement_type, currency
        order by filing_date desc
    ) = 1
),

{# -- YTD Q2 derivation: Q2 = YTD_Q2 - Q1
     Cash flow / comprehensive income 10-Q filings report 6-month YTD cumulative
     periods. Subtract Q1 to recover standalone Q2.
     Scaffold columns from YTD_Q2 row (standardized), Q1 value from ytd_pool.
     Skipped if as-reported Q2 already exists. -- #}
ytd_q2_derived as (
    select
        ytd.accession_number,
        ytd.cik,
        ytd.ticker,
        ytd.company_name,
        null as primary_document_url,
        null as xbrl_instance_url,
        ytd.form_type,
        ytd.filing_date,
        ytd.report_date,
        ytd.fiscal_year_end,
        null as html_anchor_id,
        null as source_line,
        ytd.concept,
        ytd.concept_name,
        ytd.label,
        ytd.terse_label,
        ytd.value - q1.value as value,
        ytd.unit_ref,
        ytd.decimals,
        ytd.period_type,
        dateadd('day', 1, q1.period_end_date) as period_start_date,
        ytd.period_end_date,
        ytd.statement_type,
        ytd.statement_description,
        ytd.presentation_order,
        ytd.parent_concept,
        ytd.role_uri,
        ytd.is_gaap,
        ytd.balance,
        ytd.currency,
        ytd.fiscal_year,
        ytd.fiscal_quarter_number,
        'Q2' as fiscal_period,
        ytd.is_duration_statement,
        ytd.is_q4_derivable,
        ytd.is_amendment,
        ytd.source_system,
        ytd.ingested_at,
        true as is_derived,
        'ytd_to_q2' as derivation_method,
        object_construct(
            'ytd_q2', ytd.value,
            'q1', q1.value
        ) as derivation_inputs
    from standardized ytd
    inner join ytd_pool q1
        on ytd.cik = q1.cik
        and ytd.concept = q1.concept
        and ytd.fiscal_year = q1.fiscal_year
        and ytd.statement_type = q1.statement_type
        and ytd.currency = q1.currency
        and q1.fiscal_period = 'Q1'
    where ytd.fiscal_period = 'YTD_Q2'
      and ytd.is_q4_derivable = true
      and not exists (
          select 1 from ytd_pool d
          where d.cik = ytd.cik
            and d.concept = ytd.concept
            and d.fiscal_year = ytd.fiscal_year
            and d.statement_type = ytd.statement_type
            and d.fiscal_period = 'Q2'
      )
    qualify row_number() over (
        partition by ytd.cik, ytd.concept, ytd.fiscal_year, ytd.statement_type
        order by ytd.filing_date desc, ytd.report_date desc
    ) = 1
),

{# -- YTD Q3 derivation: Q3 = YTD_Q3 - YTD_Q2 (or Q3 = YTD_Q3 - Q1 - Q2 as fallback)
     Primary path uses 9-month minus 6-month cumulative. Fallback path subtracts
     individual Q1 + Q2 when YTD_Q2 was already converted in a prior batch.
     At least one derivation path must have all components. -- #}
ytd_q3_derived as (
    select
        ytd.accession_number,
        ytd.cik,
        ytd.ticker,
        ytd.company_name,
        null as primary_document_url,
        null as xbrl_instance_url,
        ytd.form_type,
        ytd.filing_date,
        ytd.report_date,
        ytd.fiscal_year_end,
        null as html_anchor_id,
        null as source_line,
        ytd.concept,
        ytd.concept_name,
        ytd.label,
        ytd.terse_label,
        case
            when ytd_q2.value is not null then ytd.value - ytd_q2.value
            else ytd.value - q1.value - q2.value
        end as value,
        ytd.unit_ref,
        ytd.decimals,
        ytd.period_type,
        case
            when ytd_q2.value is not null then dateadd('day', 1, ytd_q2.period_end_date)
            else dateadd('day', 1, q2.period_end_date)
        end as period_start_date,
        ytd.period_end_date,
        ytd.statement_type,
        ytd.statement_description,
        ytd.presentation_order,
        ytd.parent_concept,
        ytd.role_uri,
        ytd.is_gaap,
        ytd.balance,
        ytd.currency,
        ytd.fiscal_year,
        ytd.fiscal_quarter_number,
        'Q3' as fiscal_period,
        ytd.is_duration_statement,
        ytd.is_q4_derivable,
        ytd.is_amendment,
        ytd.source_system,
        ytd.ingested_at,
        true as is_derived,
        case
            when ytd_q2.value is not null then 'ytd_to_q3'
            else 'ytd_to_q3_fallback'
        end as derivation_method,
        case
            when ytd_q2.value is not null then object_construct(
                'ytd_q3', ytd.value,
                'ytd_q2', ytd_q2.value
            )
            else object_construct(
                'ytd_q3', ytd.value,
                'q1', q1.value,
                'q2', q2.value
            )
        end as derivation_inputs
    from standardized ytd
    left join ytd_pool ytd_q2
        on ytd.cik = ytd_q2.cik
        and ytd.concept = ytd_q2.concept
        and ytd.fiscal_year = ytd_q2.fiscal_year
        and ytd.statement_type = ytd_q2.statement_type
        and ytd.currency = ytd_q2.currency
        and ytd_q2.fiscal_period = 'YTD_Q2'
    left join ytd_pool q1
        on ytd.cik = q1.cik
        and ytd.concept = q1.concept
        and ytd.fiscal_year = q1.fiscal_year
        and ytd.statement_type = q1.statement_type
        and ytd.currency = q1.currency
        and q1.fiscal_period = 'Q1'
    left join ytd_pool q2
        on ytd.cik = q2.cik
        and ytd.concept = q2.concept
        and ytd.fiscal_year = q2.fiscal_year
        and ytd.statement_type = q2.statement_type
        and ytd.currency = q2.currency
        and q2.fiscal_period = 'Q2'
    where ytd.fiscal_period = 'YTD_Q3'
      and ytd.is_q4_derivable = true
      and (ytd_q2.value is not null or (q1.value is not null and q2.value is not null))
      and not exists (
          select 1 from ytd_pool d
          where d.cik = ytd.cik
            and d.concept = ytd.concept
            and d.fiscal_year = ytd.fiscal_year
            and d.statement_type = ytd.statement_type
            and d.fiscal_period = 'Q3'
      )
    qualify row_number() over (
        partition by ytd.cik, ytd.concept, ytd.fiscal_year, ytd.statement_type
        order by ytd.filing_date desc, ytd.report_date desc
    ) = 1
),

{# -- Dedup: union of as-reported rows and YTD-derived Q2/Q3.
     As-reported (is_derived=false) always wins over YTD-derived as a safety net. -- #}
deduped as (
    select *
    from (
        select * from reported
        union all
        select * from ytd_q2_derived
        union all
        select * from ytd_q3_derived
    )
    qualify row_number() over (
        partition by cik, concept, fiscal_year, fiscal_period, statement_type, currency
        order by is_derived asc, filing_date desc, report_date desc
    ) = 1
),

{# -- q4_base: union of current-batch deduped rows with previously-ingested
     rows from this table. Ensures Q4 derivation works on incremental runs
     when FY arrives in a later batch than Q1-Q3.
     Allows YTD-derived Q2/Q3 to participate in Q4 derivation, but excludes
     derived Q4 to prevent re-derivation. -- #}
q4_base as (
    select cik, concept, concept_name, fiscal_year, fiscal_period,
           statement_type, value, currency, period_end_date, filing_date
    from (
        select cik, concept, concept_name, fiscal_year, fiscal_period,
               statement_type, value, currency, period_end_date, filing_date
        from deduped

        {% if is_incremental() %}
        union all

        select
            cik, concept, concept_name,
            fiscal_year, fiscal_period, statement_type, value, currency,
            period_end_date, filing_date
        from {{ this }}
        where not (is_derived = true and fiscal_period = 'Q4')
          and fiscal_period in ('FY', 'Q1', 'Q2', 'Q3', 'Q4')
          and cik in (select distinct cik from standardized)
        {% endif %}
    )
    qualify row_number() over (
        partition by cik, concept, fiscal_year, fiscal_period, statement_type, currency
        order by filing_date desc
    ) = 1
),

{# -- Q4 derivation for additive duration metrics (IS, CF, CI).
     Companies file 10-K (FY annual), not a separate Q4.
     Q4 = FY - (Q1 + Q2 + Q3) when all three quarters exist and currencies match.
     Skipped when the company already reported Q4 directly.
     BS/SE are point-in-time — handled separately in q4_bs_derived (copy, not subtract).
     Non-additive metrics (EPS, weighted avg shares, ratios) are excluded via
     concept_name patterns — subtraction is invalid for metrics with different quarterly
     denominators or that represent weighted averages / rates.
     Single-scan pivot instead of three self-joins. -- #}
quarterly_sums as (
    select
        cik,
        concept,
        fiscal_year,
        statement_type,
        currency,
        sum(case when fiscal_period = 'Q1' then value end) as q1_value,
        sum(case when fiscal_period = 'Q2' then value end) as q2_value,
        sum(case when fiscal_period = 'Q3' then value end) as q3_value,
        max(case when fiscal_period = 'Q3' then period_end_date end) as q3_period_end_date
    from q4_base
    where fiscal_period in ('Q1', 'Q2', 'Q3')
      and statement_type in ('IS', 'CF', 'CI')
      and concept_name not like '%PerShare%'
      and concept_name not like '%PerBasicShare%'
      and concept_name not like '%PerDilutedShare%'
      and concept_name not ilike '%WeightedAverageNumber%Share%'
    group by 1, 2, 3, 4, 5
    having q1_value is not null
       and q2_value is not null
       and q3_value is not null
),

q4_derived as (
    select
        fy.accession_number,
        fy.cik,
        fy.ticker,
        fy.company_name,
        null as primary_document_url,
        null as xbrl_instance_url,
        fy.form_type,
        fy.filing_date,
        fy.report_date,
        fy.fiscal_year_end,
        null as html_anchor_id,
        null as source_line,
        fy.concept,
        fy.concept_name,
        fy.label,
        fy.terse_label,
        fy.value - (qs.q1_value + qs.q2_value + qs.q3_value) as value,
        fy.unit_ref,
        fy.decimals,
        fy.period_type,
        dateadd('day', 1, qs.q3_period_end_date) as period_start_date,
        fy.period_end_date,
        fy.statement_type,
        fy.statement_description,
        fy.presentation_order,
        fy.parent_concept,
        fy.role_uri,
        fy.is_gaap,
        fy.balance,
        fy.currency,
        fy.fiscal_year,
        fy.fiscal_quarter_number,
        'Q4' as fiscal_period,
        fy.is_duration_statement,
        fy.is_q4_derivable,
        fy.is_amendment,
        fy.source_system,
        fy.ingested_at,
        true as is_derived,
        'q4_flow_subtraction' as derivation_method,
        object_construct(
            'fy', fy.value,
            'q1', qs.q1_value,
            'q2', qs.q2_value,
            'q3', qs.q3_value
        ) as derivation_inputs
    from deduped fy
    inner join quarterly_sums qs
        on fy.cik = qs.cik
        and fy.concept = qs.concept
        and fy.fiscal_year = qs.fiscal_year
        and fy.statement_type = qs.statement_type
        and fy.currency = qs.currency
    where fy.fiscal_period = 'FY'
      and fy.is_q4_derivable = true
      {# -- Skip derivation if company already reported Q4 directly -- #}
      and not exists (
          select 1 from q4_base d
          where d.cik = fy.cik
            and d.concept = fy.concept
            and d.fiscal_year = fy.fiscal_year
            and d.statement_type = fy.statement_type
            and d.fiscal_period = 'Q4'
      )
),

{# -- Q4 derivation for weighted average shares outstanding (WASO).
     WASO is a time-weighted average, not a cumulative flow, so simple
     subtraction (FY - Q1 - Q2 - Q3) is invalid. Instead we use the
     weighted-average identity: FY_WASO = mean(Q1_WASO, Q2_WASO, Q3_WASO, Q4_WASO)
     weighted by quarter length. Assuming equal quarters (~91 days each):
       Q4_WASO = 4 * FY_WASO - Q1_WASO - Q2_WASO - Q3_WASO
     This introduces < 0.1% error vs actual day-count weighting. -- #}
waso_quarterly_sums as (
    select
        cik,
        concept,
        fiscal_year,
        statement_type,
        currency,
        sum(case when fiscal_period = 'Q1' then value end) as q1_value,
        sum(case when fiscal_period = 'Q2' then value end) as q2_value,
        sum(case when fiscal_period = 'Q3' then value end) as q3_value,
        max(case when fiscal_period = 'Q3' then period_end_date end) as q3_period_end_date
    from q4_base
    where fiscal_period in ('Q1', 'Q2', 'Q3')
      and concept_name ilike '%WeightedAverageNumber%Share%'
    group by 1, 2, 3, 4, 5
    having q1_value is not null
       and q2_value is not null
       and q3_value is not null
),

q4_waso_derived as (
    select
        fy.accession_number,
        fy.cik,
        fy.ticker,
        fy.company_name,
        null as primary_document_url,
        null as xbrl_instance_url,
        fy.form_type,
        fy.filing_date,
        fy.report_date,
        fy.fiscal_year_end,
        null as html_anchor_id,
        null as source_line,
        fy.concept,
        fy.concept_name,
        fy.label,
        fy.terse_label,
        4.0 * fy.value - (qs.q1_value + qs.q2_value + qs.q3_value) as value,
        fy.unit_ref,
        fy.decimals,
        fy.period_type,
        dateadd('day', 1, qs.q3_period_end_date) as period_start_date,
        fy.period_end_date,
        fy.statement_type,
        fy.statement_description,
        fy.presentation_order,
        fy.parent_concept,
        fy.role_uri,
        fy.is_gaap,
        fy.balance,
        fy.currency,
        fy.fiscal_year,
        fy.fiscal_quarter_number,
        'Q4' as fiscal_period,
        fy.is_duration_statement,
        fy.is_q4_derivable,
        fy.is_amendment,
        fy.source_system,
        fy.ingested_at,
        true as is_derived,
        'q4_waso_weighted' as derivation_method,
        object_construct(
            'formula', '4*fy - q1 - q2 - q3',
            'fy', fy.value,
            'q1', qs.q1_value,
            'q2', qs.q2_value,
            'q3', qs.q3_value
        ) as derivation_inputs
    from deduped fy
    inner join waso_quarterly_sums qs
        on fy.cik = qs.cik
        and fy.concept = qs.concept
        and fy.fiscal_year = qs.fiscal_year
        and fy.statement_type = qs.statement_type
        and fy.currency = qs.currency
    where fy.fiscal_period = 'FY'
      and fy.concept_name ilike '%WeightedAverageNumber%Share%'
      {# -- Guard against negative WASO from data quality issues -- #}
      and (4.0 * fy.value - (qs.q1_value + qs.q2_value + qs.q3_value)) > 0
      and not exists (
          select 1 from q4_base d
          where d.cik = fy.cik
            and d.concept = fy.concept
            and d.fiscal_year = fy.fiscal_year
            and d.statement_type = fy.statement_type
            and d.fiscal_period = 'Q4'
      )
),

{# -- Q4 derivation for per-share metrics (EPS) from component parts.
     EPS = Net Income / Weighted Average Shares. Since each quarter has a
     different share denominator, quarterly EPS values are NOT additive.
     Instead we compute: Q4 EPS = Q4 Net Income / Q4 WASO
     where Q4 Net Income comes from additive derivation (q4_derived) and
     Q4 WASO comes from weighted-average derivation (q4_waso_derived).
     Uses explicit concept mappings for common US-GAAP EPS line items. -- #}
eps_component_map as (
    select eps_concept_name, numerator_concept_name, denominator_concept_name, priority
    from (values
        ('EarningsPerShareBasic', 'NetIncomeLossAvailableToCommonStockholdersBasic', 'WeightedAverageNumberOfSharesOutstandingBasic', 1),
        ('EarningsPerShareBasic', 'NetIncomeLoss', 'WeightedAverageNumberOfSharesOutstandingBasic', 2),
        ('EarningsPerShareDiluted', 'NetIncomeLossAvailableToCommonStockholdersDiluted', 'WeightedAverageNumberOfDilutedSharesOutstanding', 1),
        ('EarningsPerShareDiluted', 'NetIncomeLoss', 'WeightedAverageNumberOfDilutedSharesOutstanding', 2),
        ('EarningsPerShareBasicAndDiluted', 'NetIncomeLoss', 'WeightedAverageNumberOfShareOutstandingBasicAndDiluted', 1),
        ('IncomeLossFromContinuingOperationsPerBasicShare', 'IncomeLossFromContinuingOperations', 'WeightedAverageNumberOfSharesOutstandingBasic', 1),
        ('IncomeLossFromContinuingOperationsPerDilutedShare', 'IncomeLossFromContinuingOperations', 'WeightedAverageNumberOfDilutedSharesOutstanding', 1),
        ('IncomeLossFromDiscontinuedOperationsNetOfTaxPerBasicShare', 'IncomeLossFromDiscontinuedOperationsNetOfTax', 'WeightedAverageNumberOfSharesOutstandingBasic', 1),
        ('IncomeLossFromDiscontinuedOperationsNetOfTaxPerDilutedShare', 'IncomeLossFromDiscontinuedOperationsNetOfTax', 'WeightedAverageNumberOfDilutedSharesOutstanding', 1)
    ) as t(eps_concept_name, numerator_concept_name, denominator_concept_name, priority)
),

{# -- Pool of all Q4 values (as-reported + derived) available as EPS components.
     Deduped to one value per (cik, concept_name, fiscal_year) since the same
     concept may appear on multiple statements with the same value. -- #}
q4_components as (
    select
        cik,
        concept_name,
        fiscal_year,
        any_value(value) as value
    from (
        select cik, concept_name, fiscal_year, value
        from deduped
        where fiscal_period = 'Q4'

        union all

        select cik, concept_name, fiscal_year, value
        from q4_derived

        union all

        select cik, concept_name, fiscal_year, value
        from q4_waso_derived

        {% if is_incremental() %}
        union all

        {# -- Include previously-derived Q4 values so EPS can be computed
             when FY EPS row arrives in a later batch than net income/WASO -- #}
        select
            cik, concept_name, fiscal_year, value
        from {{ this }}
        where is_derived = true
          and fiscal_period = 'Q4'
          and cik in (select distinct cik from standardized)
        {% endif %}
    )
    group by 1, 2, 3
),

q4_eps_derived as (
    select
        eps_fy.accession_number,
        eps_fy.cik,
        eps_fy.ticker,
        eps_fy.company_name,
        null as primary_document_url,
        null as xbrl_instance_url,
        eps_fy.form_type,
        eps_fy.filing_date,
        eps_fy.report_date,
        eps_fy.fiscal_year_end,
        null as html_anchor_id,
        null as source_line,
        eps_fy.concept,
        eps_fy.concept_name,
        eps_fy.label,
        eps_fy.terse_label,
        num.value / denom.value as value,
        eps_fy.unit_ref,
        eps_fy.decimals,
        eps_fy.period_type,
        dateadd('day', 1, q3_ref.q3_period_end_date) as period_start_date,
        eps_fy.period_end_date,
        eps_fy.statement_type,
        eps_fy.statement_description,
        eps_fy.presentation_order,
        eps_fy.parent_concept,
        eps_fy.role_uri,
        eps_fy.is_gaap,
        eps_fy.balance,
        eps_fy.currency,
        eps_fy.fiscal_year,
        eps_fy.fiscal_quarter_number,
        'Q4' as fiscal_period,
        eps_fy.is_duration_statement,
        eps_fy.is_q4_derivable,
        eps_fy.is_amendment,
        eps_fy.source_system,
        eps_fy.ingested_at,
        true as is_derived,
        'q4_eps_division' as derivation_method,
        object_construct(
            'numerator_concept', ecm.numerator_concept_name,
            'numerator_value', num.value,
            'denominator_concept', ecm.denominator_concept_name,
            'denominator_value', denom.value
        ) as derivation_inputs
    from deduped eps_fy
    inner join eps_component_map ecm
        on eps_fy.concept_name = ecm.eps_concept_name
    inner join q4_components num
        on eps_fy.cik = num.cik
        and num.concept_name = ecm.numerator_concept_name
        and eps_fy.fiscal_year = num.fiscal_year
    inner join q4_components denom
        on eps_fy.cik = denom.cik
        and denom.concept_name = ecm.denominator_concept_name
        and eps_fy.fiscal_year = denom.fiscal_year
    inner join (
        select cik, fiscal_year, max(period_end_date) as q3_period_end_date
        from q4_base
        where fiscal_period = 'Q3'
        group by 1, 2
    ) q3_ref
        on eps_fy.cik = q3_ref.cik
        and eps_fy.fiscal_year = q3_ref.fiscal_year
    where eps_fy.fiscal_period = 'FY'
      and denom.value != 0
      {# -- Skip if company already reported Q4 EPS directly -- #}
      and not exists (
          select 1 from q4_base d
          where d.cik = eps_fy.cik
            and d.concept = eps_fy.concept
            and d.fiscal_year = eps_fy.fiscal_year
            and d.statement_type = eps_fy.statement_type
            and d.fiscal_period = 'Q4'
      )
    {# -- Dedup: prefer most specific numerator (lowest priority), then latest filing -- #}
    qualify row_number() over (
        partition by eps_fy.cik, eps_fy.concept, eps_fy.fiscal_year, eps_fy.statement_type
        order by ecm.priority asc, eps_fy.filing_date desc
    ) = 1
),

{# -- Q4 for point-in-time statements (BS, SE).
     Balance sheet and stockholders' equity are snapshots, not flows.
     The 10-K (FY) value IS the Q4 value — no subtraction needed, just relabel.
     Skipped when the company already reported Q4 directly. -- #}
q4_bs_derived as (
    select
        fy.accession_number,
        fy.cik,
        fy.ticker,
        fy.company_name,
        null as primary_document_url,
        null as xbrl_instance_url,
        fy.form_type,
        fy.filing_date,
        fy.report_date,
        fy.fiscal_year_end,
        null as html_anchor_id,
        null as source_line,
        fy.concept,
        fy.concept_name,
        fy.label,
        fy.terse_label,
        fy.value,
        fy.unit_ref,
        fy.decimals,
        fy.period_type,
        fy.period_start_date,
        fy.period_end_date,
        fy.statement_type,
        fy.statement_description,
        fy.presentation_order,
        fy.parent_concept,
        fy.role_uri,
        fy.is_gaap,
        fy.balance,
        fy.currency,
        fy.fiscal_year,
        fy.fiscal_quarter_number,
        'Q4' as fiscal_period,
        fy.is_duration_statement,
        fy.is_q4_derivable,
        fy.is_amendment,
        fy.source_system,
        fy.ingested_at,
        true as is_derived,
        'q4_point_in_time' as derivation_method,
        object_construct(
            'fy', fy.value
        ) as derivation_inputs
    from deduped fy
    where fy.fiscal_period = 'FY'
      and fy.statement_type in ('BS', 'SE')
      and not exists (
          select 1 from q4_base d
          where d.cik = fy.cik
            and d.concept = fy.concept
            and d.fiscal_year = fy.fiscal_year
            and d.statement_type = fy.statement_type
            and d.fiscal_period = 'Q4'
      )
),

combined as (
    select * from deduped
    union all
    select * from q4_derived
    union all
    select * from q4_waso_derived
    union all
    select * from q4_eps_derived
    union all
    select * from q4_bs_derived
),

final as (
    select
        md5(
            'edgar' || '|' || cast(cik as varchar) || '|'
            || concept || '|' || cast(fiscal_year as varchar) || '|'
            || fiscal_period || '|' || statement_type || '|'
            || currency
        ) as unique_id,
        accession_number,
        cik,
        ticker,
        company_name,
        fiscal_year,
        fiscal_period,
        period_start_date,
        period_end_date,
        filing_date,
        report_date,
        concept,
        concept_name,
        label,
        terse_label,
        value,
        currency,
        statement_type,
        statement_description,
        presentation_order,
        parent_concept,
        balance,
        is_gaap,
        is_derived,
        derivation_method,
        derivation_inputs,
        is_amendment,
        form_type,
        primary_document_url,
        xbrl_instance_url,
        html_anchor_id,
        source_line,
        source_system,
        ingested_at
    from combined
)

select * from final
