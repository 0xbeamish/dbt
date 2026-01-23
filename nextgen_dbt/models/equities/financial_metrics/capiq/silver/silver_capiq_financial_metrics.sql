{{
    config(
        materialized="incremental",
        unique_key=["unique_id"],
        incremental_strategy="merge",
        cluster_by=["cik", "period_end_date"],
        database="SILVER",
        snowflake_warehouse="SOLANA_2XLG",
        schema="CAPIQ"
    )
}}

/*
    SILVER layer: S&P Global Capital IQ Financial Metrics

    This model extracts and transforms financial data from SEC filings (10-K, 10-Q, etc.)
    into a standardized schema for downstream consumption.

    Data Sources:
    1. Capital IQ (CIQFINANCIALDATA) - GAAP financial statement data from SEC filings
    2. Visible Alpha SD (VAACTUALSSDLATEST) - Standard/normalized metrics from company filings
    3. Visible Alpha CD (VAACTUALSCDLATEST) - Company-specific granular metrics
       (e.g., Revenue - Data center, Revenue - Gaming, Revenue - H100/H200/H800)
    4. Capital IQ Segments (CIQSEGCOLLECTIONASRPTDDATA) - Segment-level financial data
       (e.g., Google Cloud revenue, Intelligent Cloud revenue, Compute & Networking revenue)

    Transformations:
    - Join source tables (CIQFINANCIALDATA, CIQFINPERIOD, CIQFININSTANCE)
    - Enrich with reference data (company, data item, period type, currency, etc.)
    - Standardize column names and values
    - Scale values to actual numbers
    - Filter to latest filing per period and standard SEC forms
    - UNION with Visible Alpha SD metrics (standardized)
    - UNION with Visible Alpha CD metrics (company-specific granular breakdowns)
    - UNION with segment-level metrics from CIQSEGCOLLECTIONASRPTDDATA

    Source: spglobal_trial.xpressfeed
*/

with source_data as (
    select
        -- Financial data core
        fd.financialperiodid as financial_period_id,
        fd.dataitemid as data_item_id,
        fd.dataitemvalue as data_item_value,
        fd.unittypeid as unit_type_id,
        fd.nmflag as nm_flag,

        -- Period info
        fp.companyid as company_id,
        fp.periodtypeid as period_type_id,
        fp.calendaryear as calendar_year,
        fp.calendarquarter as calendar_quarter,
        fp.fiscalyear as fiscal_year,
        fp.fiscalquarter as fiscal_quarter,

        -- Filing/instance info
        fi.financialinstanceid as financial_instance_id,
        fi.periodenddate as period_end_date,
        fi.filingdate as filing_date,
        fi.latestforfinancialperiodflag as is_latest_for_period,
        fi.latestfilingforinstanceflag as is_latest_filing_version,
        fi.amendmentflag as is_amendment,
        fi.currencyid as currency_id,
        fi.accessionnumber as accession_number,
        fi.formtype as form_type,
        fi.restatementtypeid as restatement_type_id,
        fi.documentid as document_id

    from {{ source('SPGLOBAL_XPRESSFEED', 'CIQFINANCIALDATA') }} fd

    inner join {{ source('SPGLOBAL_XPRESSFEED', 'CIQFINPERIOD') }} fp
        on fd.financialperiodid = fp.financialperiodid

    inner join {{ source('SPGLOBAL_XPRESSFEED', 'CIQFININSTANCE') }} fi
        on fp.financialperiodid = fi.financialperiodid

    where fi.latestforfinancialperiodflag = 1  -- Only latest filing for each period
      and fi.formtype in (
          -- Annual filings
          '10-K', '10-K/A', '10-K405', '10KSB', '10KSB/A', '20-F', '20-F/A',
          'K', 'Annual',
          -- Quarterly filings
          '10-Q', '10-Q/A', '10QSB', '10QSB/A', '6-K',
          'Q', 'Quarterly',
          -- Registration statements
          'S-1', 'S-1/A', 'S-11', 'S-11/A',
          -- Other periodic reports
          '8-K', '8-K/A'
      )
    {% if is_incremental() %}
      and fi.filingdate >= dateadd(day, -{{ var('lookback_days', 30) }}, current_date())
    {% endif %}
),

-- Company info with CIK
companies as (
    select
        c.companyid,
        c.companyname,
        sym.symbolvalue as cik
    from {{ source('SPGLOBAL_XPRESSFEED', 'CIQCOMPANY') }} c
    left join {{ source('SPGLOBAL_XPRESSFEED', 'CIQSYMBOL') }} sym
        on c.companyid = sym.relatedcompanyid
        and sym.symboltypeid = 21  -- CIK
),

-- Data item definitions
data_items as (
    select
        dataitemid,
        dataitemname,
        dataitemdescription
    from {{ source('SPGLOBAL_XPRESSFEED', 'CIQDATAITEM') }}
),

-- Period types
period_types as (
    select
        periodtypeid,
        periodtypename,
        periodtypeabbreviation
    from {{ source('SPGLOBAL_XPRESSFEED', 'CIQPERIODTYPE') }}
),

-- Unit types (scale)
unit_types as (
    select
        unittypeid,
        unittypename,
        unittypevalue
    from {{ source('SPGLOBAL_XPRESSFEED', 'CIQFINUNITTYPE') }}
),

-- Currencies
currencies as (
    select
        currencyid,
        isocode,
        currencyname
    from {{ source('SPGLOBAL_XPRESSFEED', 'REFCURRENCY') }}
),

-- Restatement types
restatement_types as (
    select
        restatementtypeid,
        restatementtypename
    from {{ source('SPGLOBAL_XPRESSFEED', 'CIQRESTATEMENTTYPE') }}
),

-- Display hierarchy info (for statement type classification)
-- We pick the "Industrial" templates (35=IS, 37=BS, 39=CF) as the standard
display_info as (
    select
        did.dataitemid,
        dt.displaytypeid,
        dt.descriptivedisplaytypename,
        ds.displaysectionid,
        ds.displaysectionname,
        did.displaysectionsortorder,
        did.dataitemsortorder,
        -- Derive statement type from displaytypeid
        case
            when dt.displaytypeid in (2, 13, 24, 35, 46, 57, 79) then 'IS'
            when dt.displaytypeid in (4, 15, 26, 37, 48, 59, 81) then 'BS'
            when dt.displaytypeid in (6, 17, 28, 39, 50, 61, 83) then 'CF'
            when dt.descriptivedisplaytypename like '%Ratios%' then 'RATIO'
            when dt.descriptivedisplaytypename like '%Key Stats%' then 'KS'
            when dt.descriptivedisplaytypename like '%Supplemental%' then 'SUPP'
            when dt.descriptivedisplaytypename like '%Pension%' then 'PENSION'
            when dt.descriptivedisplaytypename like '%Capitalization%' then 'CAP'
            else 'OTHER'
        end as statement_type
    from {{ source('SPGLOBAL_XPRESSFEED', 'CIQFINDATAITEMDISPLAY') }} did
    inner join {{ source('SPGLOBAL_XPRESSFEED', 'CIQFINDISPLAYTYPE') }} dt
        on did.displaytypeid = dt.displaytypeid
    inner join {{ source('SPGLOBAL_XPRESSFEED', 'CIQFINDISPLAYSECTION') }} ds
        on did.displaysectionid = ds.displaysectionid
    -- Prefer Industrial templates (most common for standard companies)
    where dt.displaytypeid in (35, 37, 39, 41, 42, 43)
    qualify row_number() over (
        partition by did.dataitemid
        order by dt.displaytypeid
    ) = 1
),

transformed as (
    select
        -- Primary Key
        md5(concat_ws('|',
            cast(s.financial_instance_id as varchar),
            cast(s.data_item_id as varchar)
        )) as unique_id,

        -- Identifiers
        s.accession_number as filing_id,
        try_cast(c.cik as integer) as cik,
        s.company_id as spglobal_company_id,

        -- Time dimensions
        s.fiscal_year,
        case
            when pt.periodtypeabbreviation = 'Q' then 'Q' || cast(s.fiscal_quarter as varchar)
            when pt.periodtypeabbreviation in ('A', 'K') then 'FY'
            when pt.periodtypeabbreviation = 'YTD' then 'YTD'
            when pt.periodtypeabbreviation = 'LTM' then 'LTM'
            when pt.periodtypeabbreviation = 'SA' then 'H' || cast(floor(s.fiscal_quarter / 2) as integer)::varchar
            else pt.periodtypeabbreviation
        end as fiscal_period,
        -- Derive period_start_date from period_end_date and period type
        date(case
            when pt.periodtypeabbreviation = 'A' then dateadd(year, -1, s.period_end_date) + interval '1 day'
            when pt.periodtypeabbreviation = 'Q' then dateadd(month, -3, s.period_end_date) + interval '1 day'
            when pt.periodtypeabbreviation = 'SA' then dateadd(month, -6, s.period_end_date) + interval '1 day'
            when pt.periodtypeabbreviation = 'YTD' then date_trunc('year', s.period_end_date)
            when pt.periodtypeabbreviation = 'LTM' then dateadd(year, -1, s.period_end_date) + interval '1 day'
            else dateadd(year, -1, s.period_end_date) + interval '1 day'
        end) as period_start_date,
        date(s.period_end_date) as period_end_date,
        date(s.filing_date) as report_date,

        -- The Metric
        cast(s.data_item_id as varchar) as capiq_data_item_id,
        di.dataitemname as metric_name,
        di.dataitemdescription as metric_description,

        -- The Value (scaled to actual numbers)
        s.data_item_value * coalesce(ut.unittypevalue, 1) as value,
        cur.isocode as currency,

        -- Classification
        disp.statement_type,
        disp.displaysectionname as section_name,
        coalesce(disp.displaysectionsortorder, 9999) * 10000 + coalesce(disp.dataitemsortorder, 9999) as presentation_order,

        -- Attributes
        case
            when lower(di.dataitemname) like '%non%gaap%' then false
            when lower(di.dataitemname) like '%normaliz%' then false
            when lower(di.dataitemname) like '%adjusted%' then false
            when lower(di.dataitemname) like '%excl%' then false
            else true
        end as is_gaap,
        case when rst.restatementtypename = 'Restated' then true else false end as is_restated,
        case when s.nm_flag = 1 then true else false end as is_not_meaningful,
        case when s.is_amendment = 1 then true else false end as is_amendment,

        -- Filing context
        s.form_type,
        rst.restatementtypename as restatement_type_name,
        s.financial_instance_id,
        s.financial_period_id,

        -- Metadata
        'spglobal_capiq' as source_system,
        current_timestamp() as ingested_at,
        current_timestamp() as updated_at

    from source_data s

    -- Join reference tables
    left join companies c on s.company_id = c.companyid
    left join data_items di on s.data_item_id = di.dataitemid
    left join period_types pt on s.period_type_id = pt.periodtypeid
    left join unit_types ut on s.unit_type_id = ut.unittypeid
    left join currencies cur on s.currency_id = cur.currencyid
    left join restatement_types rst on s.restatement_type_id = rst.restatementtypeid
    left join display_info disp on s.data_item_id = disp.dataitemid

    where c.cik is not null  -- Only companies with CIK (SEC filers)
),

-- =============================================================================
-- VISIBLE ALPHA: Non-GAAP / Adjusted Metrics
-- =============================================================================

va_source_data as (
    select
        a.vacompanyid,
        a.parameterid,
        a.revisiondate,
        a.period,
        a.calendarperiod,
        a.periodtype,
        a.value,
        a.modeofcalculation,
        a.isindustrymetric

    from {{ source('SPGLOBAL_XPRESSFEED', 'VAACTUALSSDLATEST') }} a

    where a.modeofcalculation = 'FILINGS'  -- Company-reported values only
      and a.value is not null
    {% if is_incremental() %}
      and a.revisiondate >= dateadd(day, -{{ var('lookback_days', 30) }}, current_date())
    {% endif %}
),

-- Parameter metadata (metric definitions)
va_parameters as (
    select
        vacompanyid,
        parameterid,
        parametername,
        displayparametername,
        currency,
        scaleid,
        unitid,
        accountingbasistype,
        isprimary,
        isindustrymetric
    from {{ source('SPGLOBAL_XPRESSFEED', 'VAMETASD') }}
),

-- Scale factors
va_scales as (
    select
        scaleid,
        scalename,
        multiplicationfactor
    from {{ source('SPGLOBAL_XPRESSFEED', 'VASCALE') }}
),

-- Company info with CIK linkage
va_companies as (
    select
        vc.vacompanyid,
        vc.companyid,
        vc.companyname,
        vc.vaticker,
        vc.bloombergticker,
        vc.fiscalyearendmonth,
        vc.basecurrency,
        sym.symbolvalue as cik
    from {{ source('SPGLOBAL_XPRESSFEED', 'VACOMPANY') }} vc
    left join {{ source('SPGLOBAL_XPRESSFEED', 'CIQSYMBOL') }} sym
        on vc.companyid = sym.relatedcompanyid
        and sym.symboltypeid = 21  -- CIK
),

va_transformed as (
    select
        -- Primary Key (prefixed with 'va_' to avoid collision with capiq)
        md5(concat_ws('|',
            'va',
            cast(s.vacompanyid as varchar),
            cast(s.parameterid as varchar),
            s.period
        )) as unique_id,

        -- Identifiers (no filing_id for VA data)
        null as filing_id,
        try_cast(c.cik as integer) as cik,
        c.companyid as spglobal_company_id,

        -- Time dimensions - parse from period string
        try_cast(regexp_substr(s.period, '\\d{4}') as integer) as fiscal_year,
        case
            when s.period like 'FY-%' then 'FY'
            when s.period like '1QFY-%' or s.period like '1QCY-%' then 'Q1'
            when s.period like '2QFY-%' or s.period like '2QCY-%' then 'Q2'
            when s.period like '3QFY-%' or s.period like '3QCY-%' then 'Q3'
            when s.period like '4QFY-%' or s.period like '4QCY-%' then 'Q4'
            when s.period like '1HFY-%' or s.period like '1HCY-%' then 'H1'
            when s.period like '2HFY-%' or s.period like '2HCY-%' then 'H2'
            when s.period like 'CY-%' then 'CY'
            else s.periodtype
        end as fiscal_period,
        -- Approximate period dates from fiscal year and period
        date(case
            when s.period like 'FY-%' then
                date_from_parts(try_cast(regexp_substr(s.period, '\\d{4}') as integer), coalesce(c.fiscalyearendmonth, 12), 1) - interval '1 year' + interval '1 day'
            when s.period like '%Q1%' then
                date_from_parts(try_cast(regexp_substr(s.period, '\\d{4}') as integer), coalesce(c.fiscalyearendmonth, 12), 1) - interval '1 year' + interval '1 day'
            when s.period like '%Q2%' then
                date_from_parts(try_cast(regexp_substr(s.period, '\\d{4}') as integer), coalesce(c.fiscalyearendmonth, 12), 1) - interval '9 months' + interval '1 day'
            when s.period like '%Q3%' then
                date_from_parts(try_cast(regexp_substr(s.period, '\\d{4}') as integer), coalesce(c.fiscalyearendmonth, 12), 1) - interval '6 months' + interval '1 day'
            when s.period like '%Q4%' then
                date_from_parts(try_cast(regexp_substr(s.period, '\\d{4}') as integer), coalesce(c.fiscalyearendmonth, 12), 1) - interval '3 months' + interval '1 day'
            else date_from_parts(try_cast(regexp_substr(s.period, '\\d{4}') as integer), 1, 1)
        end) as period_start_date,
        date(case
            when s.period like 'FY-%' then
                last_day(date_from_parts(try_cast(regexp_substr(s.period, '\\d{4}') as integer), coalesce(c.fiscalyearendmonth, 12), 1))
            when s.period like '%Q1%' then
                last_day(date_from_parts(try_cast(regexp_substr(s.period, '\\d{4}') as integer), coalesce(c.fiscalyearendmonth, 12), 1) - interval '9 months')
            when s.period like '%Q2%' then
                last_day(date_from_parts(try_cast(regexp_substr(s.period, '\\d{4}') as integer), coalesce(c.fiscalyearendmonth, 12), 1) - interval '6 months')
            when s.period like '%Q3%' then
                last_day(date_from_parts(try_cast(regexp_substr(s.period, '\\d{4}') as integer), coalesce(c.fiscalyearendmonth, 12), 1) - interval '3 months')
            when s.period like '%Q4%' then
                last_day(date_from_parts(try_cast(regexp_substr(s.period, '\\d{4}') as integer), coalesce(c.fiscalyearendmonth, 12), 1))
            else last_day(date_from_parts(try_cast(regexp_substr(s.period, '\\d{4}') as integer), 12, 1))
        end) as period_end_date,
        date(s.revisiondate) as report_date,

        -- The Metric
        concat('va_', cast(p.parameterid as varchar)) as capiq_data_item_id,
        p.parametername as metric_name,
        p.displayparametername as metric_description,

        -- The Value (scaled to actual numbers)
        s.value * coalesce(sc.multiplicationfactor, 1) as value,
        coalesce(p.currency, c.basecurrency) as currency,

        -- Classification - derive statement type from metric name
        case
            when lower(p.parametername) like '%revenue%' then 'IS'
            when lower(p.parametername) like '%income%' then 'IS'
            when lower(p.parametername) like '%ebitda%' then 'IS'
            when lower(p.parametername) like '%eps%' then 'IS'
            when lower(p.parametername) like '%operating%' then 'IS'
            when lower(p.parametername) like '%margin%' then 'IS'
            when lower(p.parametername) like '%asset%' then 'BS'
            when lower(p.parametername) like '%liability%' then 'BS'
            when lower(p.parametername) like '%equity%' then 'BS'
            when lower(p.parametername) like '%debt%' then 'BS'
            when lower(p.parametername) like '%cash flow%' then 'CF'
            when lower(p.parametername) like '%capex%' then 'CF'
            when lower(p.parametername) like '%free cash%' then 'CF'
            else 'OTHER'
        end as statement_type,
        null as section_name,
        null as presentation_order,

        -- Attributes
        case
            when p.accountingbasistype = 'GAAP' then true
            when p.accountingbasistype = 'Operating' then false
            else null  -- 'All' can be either
        end as is_gaap,
        false as is_restated,
        false as is_not_meaningful,
        false as is_amendment,

        -- Filing context (VA doesn't have SEC filing info)
        null as form_type,
        null as restatement_type_name,
        null as financial_instance_id,
        null as financial_period_id,

        -- Metadata
        'visible_alpha' as source_system,
        current_timestamp() as ingested_at,
        current_timestamp() as updated_at

    from va_source_data s

    inner join va_parameters p
        on s.vacompanyid = p.vacompanyid
        and s.parameterid = p.parameterid

    left join va_scales sc
        on p.scaleid = sc.scaleid

    inner join va_companies c
        on s.vacompanyid = c.vacompanyid

    where c.cik is not null  -- Only companies with CIK (SEC filers)
      and try_cast(regexp_substr(s.period, '\\d{4}') as integer) is not null
),

-- =============================================================================
-- VISIBLE ALPHA CD (Company Default): Granular company-specific metrics
-- (e.g., Revenue - Data center, Revenue - Gaming, Revenue - H100/H200/H800)
-- This is where detailed segment/product/geographic breakdowns live
-- =============================================================================

va_cd_source_data as (
    select
        a.vacompanyid,
        a.parameterid,
        a.revisiondate,
        a.period,
        a.calendarperiod,
        a.periodtype,
        a.value,
        a.modeofcalculation

    from {{ source('SPGLOBAL_XPRESSFEED', 'VAACTUALSCDLATEST') }} a

    where a.value is not null
    {% if is_incremental() %}
      and a.revisiondate >= dateadd(day, -{{ var('lookback_days', 30) }}, current_date())
    {% endif %}
),

-- CD Parameter metadata (company-specific metric definitions)
va_cd_parameters as (
    select
        vacompanyid,
        parameterid,
        parametername,
        displayparametername,
        currency,
        scaleid,
        unitid
    from {{ source('SPGLOBAL_XPRESSFEED', 'VAMETACD') }}
),

va_cd_transformed as (
    select
        -- Primary Key (prefixed with 'va_cd_' to avoid collision)
        md5(concat_ws('|',
            'va_cd',
            cast(s.vacompanyid as varchar),
            cast(s.parameterid as varchar),
            s.period
        )) as unique_id,

        -- Identifiers (no filing_id for VA data)
        null as filing_id,
        try_cast(c.cik as integer) as cik,
        c.companyid as spglobal_company_id,

        -- Time dimensions - parse from period string
        try_cast(regexp_substr(s.period, '\\d{4}') as integer) as fiscal_year,
        case
            when s.period like 'FY-%' then 'FY'
            when s.period like '1QFY-%' or s.period like '1QCY-%' then 'Q1'
            when s.period like '2QFY-%' or s.period like '2QCY-%' then 'Q2'
            when s.period like '3QFY-%' or s.period like '3QCY-%' then 'Q3'
            when s.period like '4QFY-%' or s.period like '4QCY-%' then 'Q4'
            when s.period like '1HFY-%' or s.period like '1HCY-%' then 'H1'
            when s.period like '2HFY-%' or s.period like '2HCY-%' then 'H2'
            when s.period like 'CY-%' then 'CY'
            else s.periodtype
        end as fiscal_period,
        -- Approximate period dates from fiscal year and period
        date(case
            when s.period like 'FY-%' then
                date_from_parts(try_cast(regexp_substr(s.period, '\\d{4}') as integer), coalesce(c.fiscalyearendmonth, 12), 1) - interval '1 year' + interval '1 day'
            when s.period like '%Q1%' then
                date_from_parts(try_cast(regexp_substr(s.period, '\\d{4}') as integer), coalesce(c.fiscalyearendmonth, 12), 1) - interval '1 year' + interval '1 day'
            when s.period like '%Q2%' then
                date_from_parts(try_cast(regexp_substr(s.period, '\\d{4}') as integer), coalesce(c.fiscalyearendmonth, 12), 1) - interval '9 months' + interval '1 day'
            when s.period like '%Q3%' then
                date_from_parts(try_cast(regexp_substr(s.period, '\\d{4}') as integer), coalesce(c.fiscalyearendmonth, 12), 1) - interval '6 months' + interval '1 day'
            when s.period like '%Q4%' then
                date_from_parts(try_cast(regexp_substr(s.period, '\\d{4}') as integer), coalesce(c.fiscalyearendmonth, 12), 1) - interval '3 months' + interval '1 day'
            else date_from_parts(try_cast(regexp_substr(s.period, '\\d{4}') as integer), 1, 1)
        end) as period_start_date,
        date(case
            when s.period like 'FY-%' then
                last_day(date_from_parts(try_cast(regexp_substr(s.period, '\\d{4}') as integer), coalesce(c.fiscalyearendmonth, 12), 1))
            when s.period like '%Q1%' then
                last_day(date_from_parts(try_cast(regexp_substr(s.period, '\\d{4}') as integer), coalesce(c.fiscalyearendmonth, 12), 1) - interval '9 months')
            when s.period like '%Q2%' then
                last_day(date_from_parts(try_cast(regexp_substr(s.period, '\\d{4}') as integer), coalesce(c.fiscalyearendmonth, 12), 1) - interval '6 months')
            when s.period like '%Q3%' then
                last_day(date_from_parts(try_cast(regexp_substr(s.period, '\\d{4}') as integer), coalesce(c.fiscalyearendmonth, 12), 1) - interval '3 months')
            when s.period like '%Q4%' then
                last_day(date_from_parts(try_cast(regexp_substr(s.period, '\\d{4}') as integer), coalesce(c.fiscalyearendmonth, 12), 1))
            else last_day(date_from_parts(try_cast(regexp_substr(s.period, '\\d{4}') as integer), 12, 1))
        end) as period_end_date,
        date(s.revisiondate) as report_date,

        -- The Metric
        concat('va_cd_', cast(p.parameterid as varchar)) as capiq_data_item_id,
        p.parametername as metric_name,
        p.displayparametername as metric_description,

        -- The Value (scaled to actual numbers)
        s.value * coalesce(sc.multiplicationfactor, 1) as value,
        coalesce(p.currency, c.basecurrency) as currency,

        -- Classification - derive statement type from metric name
        case
            when lower(p.parametername) like '%revenue%' then 'IS'
            when lower(p.parametername) like '%income%' then 'IS'
            when lower(p.parametername) like '%ebitda%' then 'IS'
            when lower(p.parametername) like '%eps%' then 'IS'
            when lower(p.parametername) like '%operating%' then 'IS'
            when lower(p.parametername) like '%margin%' then 'IS'
            when lower(p.parametername) like '%asset%' then 'BS'
            when lower(p.parametername) like '%liability%' then 'BS'
            when lower(p.parametername) like '%equity%' then 'BS'
            when lower(p.parametername) like '%debt%' then 'BS'
            when lower(p.parametername) like '%cash flow%' then 'CF'
            when lower(p.parametername) like '%capex%' then 'CF'
            when lower(p.parametername) like '%free cash%' then 'CF'
            else 'SEGMENT'
        end as statement_type,
        null as section_name,
        null as presentation_order,

        -- Attributes (CD data is typically non-GAAP/segment level)
        false as is_gaap,
        false as is_restated,
        false as is_not_meaningful,
        false as is_amendment,

        -- Filing context (VA doesn't have SEC filing info)
        null as form_type,
        null as restatement_type_name,
        null as financial_instance_id,
        null as financial_period_id,

        -- Metadata
        'visible_alpha_cd' as source_system,
        current_timestamp() as ingested_at,
        current_timestamp() as updated_at

    from va_cd_source_data s

    inner join va_cd_parameters p
        on s.vacompanyid = p.vacompanyid
        and s.parameterid = p.parameterid

    left join va_scales sc
        on p.scaleid = sc.scaleid

    inner join va_companies c
        on s.vacompanyid = c.vacompanyid

    where c.cik is not null  -- Only companies with CIK (SEC filers)
      and try_cast(regexp_substr(s.period, '\\d{4}') as integer) is not null
),

-- =============================================================================
-- CAPITAL IQ SEGMENTS: Segment-level financial data
-- (e.g., Google Cloud, Intelligent Cloud, Compute & Networking)
-- =============================================================================

segment_source_data as (
    select
        d.financialcollectionid,
        d.segmentid,
        d.dataitemid,
        d.dataitemvalue,
        d.unittypeid,
        d.audittypeid,
        -- Segment info
        s.companyid,
        s.segmentname,
        s.segmenttypeid,
        -- Filing/instance info via collection
        fc.financialinstanceid,
        fc.currencyid,
        fi.periodenddate,
        fi.filingdate,
        fi.latestforfinancialperiodflag,
        fi.accessionnumber,
        fi.formtype,
        fi.restatementtypeid,
        -- Period info
        fp.periodtypeid,
        fp.fiscalyear,
        fp.fiscalquarter

    from {{ source('SPGLOBAL_XPRESSFEED', 'CIQSEGCOLLECTIONASRPTDDATA') }} d

    inner join {{ source('SPGLOBAL_XPRESSFEED', 'CIQSEGMENT') }} s
        on d.segmentid = s.segmentid

    inner join {{ source('SPGLOBAL_XPRESSFEED', 'CIQFINCOLLECTION') }} fc
        on d.financialcollectionid = fc.financialcollectionid

    inner join {{ source('SPGLOBAL_XPRESSFEED', 'CIQFININSTANCE') }} fi
        on fc.financialinstanceid = fi.financialinstanceid

    inner join {{ source('SPGLOBAL_XPRESSFEED', 'CIQFINPERIOD') }} fp
        on fi.financialperiodid = fp.financialperiodid

    where fi.latestforfinancialperiodflag = 1  -- Only latest filing for each period
      and s.segmenttypeid = 1  -- Business segments only (not geographic)
    {% if is_incremental() %}
      and fi.filingdate >= dateadd(day, -{{ var('lookback_days', 30) }}, current_date())
    {% endif %}
),

segment_transformed as (
    select
        -- Primary Key (prefixed with 'seg_' to avoid collision)
        md5(concat_ws('|',
            'seg',
            cast(s.financialcollectionid as varchar),
            cast(s.segmentid as varchar),
            cast(s.dataitemid as varchar)
        )) as unique_id,

        -- Identifiers
        s.accessionnumber as filing_id,
        try_cast(c.cik as integer) as cik,
        s.companyid as spglobal_company_id,

        -- Time dimensions
        s.fiscalyear as fiscal_year,
        case
            when pt.periodtypeabbreviation = 'Q' then 'Q' || cast(s.fiscalquarter as varchar)
            when pt.periodtypeabbreviation in ('A', 'K') then 'FY'
            when pt.periodtypeabbreviation = 'YTD' then 'YTD'
            when pt.periodtypeabbreviation = 'LTM' then 'LTM'
            when pt.periodtypeabbreviation = 'SA' then 'H' || cast(s.fiscalquarter / 2 as varchar)
            else pt.periodtypeabbreviation
        end as fiscal_period,
        -- Derive period_start_date from period_end_date and period type
        date(case
            when pt.periodtypeabbreviation = 'A' then dateadd(year, -1, s.periodenddate) + interval '1 day'
            when pt.periodtypeabbreviation = 'Q' then dateadd(month, -3, s.periodenddate) + interval '1 day'
            when pt.periodtypeabbreviation = 'SA' then dateadd(month, -6, s.periodenddate) + interval '1 day'
            when pt.periodtypeabbreviation = 'YTD' then date_trunc('year', s.periodenddate)
            when pt.periodtypeabbreviation = 'LTM' then dateadd(year, -1, s.periodenddate) + interval '1 day'
            else dateadd(year, -1, s.periodenddate) + interval '1 day'
        end) as period_start_date,
        date(s.periodenddate) as period_end_date,
        date(s.filingdate) as report_date,

        -- The Metric (combine segment name with data item for unique metric name)
        concat('seg_', cast(s.segmentid as varchar), '_', cast(s.dataitemid as varchar)) as capiq_data_item_id,
        concat(s.segmentname, ' - ', di.dataitemname) as metric_name,
        concat('Segment: ', s.segmentname, ' | ', di.dataitemdescription) as metric_description,

        -- The Value (scaled to actual numbers)
        s.dataitemvalue * coalesce(ut.unittypevalue, 1) as value,
        cur.isocode as currency,

        -- Classification - segment data is typically IS or BS
        case
            when di.dataitemname like '%Revenue%' then 'IS'
            when di.dataitemname like '%Operating Income%' then 'IS'
            when di.dataitemname like '%Net Income%' then 'IS'
            when di.dataitemname like '%Gross Profit%' then 'IS'
            when di.dataitemname like '%EBT%' then 'IS'
            when di.dataitemname like '%Assets%' then 'BS'
            when di.dataitemname like '%CAPEX%' then 'CF'
            when di.dataitemname like '%D&A%' then 'CF'
            else 'SEGMENT'
        end as statement_type,
        'Business Segments' as section_name,
        null as presentation_order,

        -- Attributes
        true as is_gaap,  -- Segment data from filings is GAAP
        case when rst.restatementtypename = 'Restated' then true else false end as is_restated,
        false as is_not_meaningful,
        false as is_amendment,

        -- Filing context
        s.formtype as form_type,
        rst.restatementtypename as restatement_type_name,
        s.financialinstanceid as financial_instance_id,
        null as financial_period_id,

        -- Metadata
        'spglobal_capiq_segment' as source_system,
        current_timestamp() as ingested_at,
        current_timestamp() as updated_at

    from segment_source_data s

    -- Join reference tables
    left join companies c on s.companyid = c.companyid
    left join data_items di on s.dataitemid = di.dataitemid
    left join period_types pt on s.periodtypeid = pt.periodtypeid
    left join unit_types ut on s.unittypeid = ut.unittypeid
    left join currencies cur on s.currencyid = cur.currencyid
    left join restatement_types rst on s.restatementtypeid = rst.restatementtypeid

    where c.cik is not null  -- Only companies with CIK (SEC filers)
),

-- Combine all four sources
combined as (
    select * from transformed
    union all
    select * from va_transformed
    union all
    select * from va_cd_transformed
    union all
    select * from segment_transformed
)

select * from combined

{% if is_incremental() %}
where unique_id not in (
    select unique_id from {{ this }}
)
{% endif %}
