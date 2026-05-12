{{
    config(
        materialized="incremental",
        unique_key=["unique_id"],
        incremental_strategy="merge",
        cluster_by=["cik", "estimate_date"],
        database="SILVER",
        schema="VA",
        snowflake_warehouse="EQUITIES_XL",
        tags=["nextgen_equities_weekly"],
        group="nextgen_equities_weekly"
    )
}}

/*
    SILVER layer: Visible Alpha Consensus Estimates (SD + CD)

    Integrates consensus estimate data from Visible Alpha's standardized (SD)
    and company-specific (CD) datasets into a unified schema compatible with
    the Capital IQ estimates pipeline.

    Sources:
    - VACONSENSUSSDLATEST: Standardized consensus (latest revision per metric/period)
    - VACONSENSUSCDLATEST: Company-specific consensus (latest revision per metric/period)
    - VAMETASD / VAMETACD: Parameter metadata (names, currency, scale)
    - VACOMPANY: Company mapping (vacompanyid -> CIQ companyid -> CIK)
    - VASCALE: Scale reference

    Key join pattern: ALWAYS join metadata on (vacompanyid, parameterid) — NOT parameterid alone.
    VA values are already in raw units — do NOT multiply by scale factor.
*/

-- Visible Alpha SD (standardized metrics) consensus
with va_sd_source as (
    select
        vacompanyid,
        parameterid,
        revisiondate,
        period,
        calendarperiod,
        periodtype,
        mean,
        median,
        min,
        max,
        numberofbrokers,
        standarddeviation
    from {{ source('SPGLOBAL_XPRESSFEED', 'VACONSENSUSSDLATEST') }}
    where mean is not null
    {% if is_incremental() %}
      and revisiondate >= dateadd(day, -{{ var('lookback_days', 30) }}, current_date())
    {% endif %}
),

va_sd_params as (
    select vacompanyid, parameterid, parametername, currency, scaleid
    from {{ source('SPGLOBAL_XPRESSFEED', 'VAMETASD') }}
),

-- Visible Alpha CD (company-specific metrics) consensus
va_cd_source as (
    select
        vacompanyid,
        parameterid,
        revisiondate,
        period,
        calendarperiod,
        periodtype,
        mean,
        median,
        min,
        max,
        numberofbrokers,
        standarddeviation
    from {{ source('SPGLOBAL_XPRESSFEED', 'VACONSENSUSCDLATEST') }}
    where mean is not null
    {% if is_incremental() %}
      and revisiondate >= dateadd(day, -{{ var('lookback_days', 30) }}, current_date())
    {% endif %}
),

va_cd_params as (
    select vacompanyid, parameterid, parametername, currency, scaleid
    from {{ source('SPGLOBAL_XPRESSFEED', 'VAMETACD') }}
),

-- Company mapping: VA company -> CIK
-- INNER JOIN to dim_equity_companies eliminates wrong CIKs when
-- CIQSYMBOL maps one company to multiple CIKs (e.g. Alphabet, Broadcom).
va_companies as (
    select
        vc.vacompanyid,
        vc.companyid,
        vc.fiscalyearendmonth,
        vc.basecurrency,
        dim.cik
    from {{ source('SPGLOBAL_XPRESSFEED', 'VACOMPANY') }} vc
    inner join {{ source('SPGLOBAL_XPRESSFEED', 'CIQSYMBOL') }} sym
        on vc.companyid = sym.relatedcompanyid
        and sym.symboltypeid = 21
    inner join {{ ref('dim_equity_companies') }} dim
        on try_cast(sym.symbolvalue as integer) = dim.cik
),

-- Scale reference
scales as (
    select scaleid, scalename
    from {{ source('SPGLOBAL_XPRESSFEED', 'VASCALE') }}
),

-- SD transformed
va_sd_transformed as (
    select
        md5(concat_ws('|', 'va_sd', cast(s.vacompanyid as varchar), cast(s.parameterid as varchar), s.period)) as unique_id,
        c.cik,
        {{ extract_va_year('s.period') }} as fiscal_year,
        {{ parse_va_fiscal_period('s.period', 's.periodtype') }} as fiscal_period,
        date(s.revisiondate) as estimate_date,
        cast(null as integer) as days_to_report,
        p.parametername as metric_standardized,
        coalesce(p.currency, c.basecurrency) as currency,
        sc.scalename as scale,
        s.mean as value_mean,
        s.median as value_median,
        s.max as value_high,
        s.min as value_low,
        round(s.numberofbrokers)::integer as num_analysts,
        s.standarddeviation as std_dev,
        case
            when s.period like 'FY-%' then 'ANNUAL'
            when s.period like '_QFY-%' then 'QUARTERLY'
            when s.period like '_HFY-%' then 'SEMI_ANNUAL'
            when s.period like 'CY-%' then 'CALENDAR_YEAR'
            when s.period = 'LTM' then 'LTM'
            when s.period = 'NTM' then 'NTM'
            when s.period = 'STM' then 'STM'
            when s.period = 'NTMU' then 'NTMU'
            when s.period = 'STMU' then 'STMU'
            else 'OTHER'
        end as period_type,
        cast(null as boolean) as is_final,
        case
            when s.periodtype = 'RP' then cast(null as date)
            else {{ calc_va_period_end('s.period', 'c.fiscalyearendmonth') }}
        end as period_end_date,
        cast(null as date) as report_date,
        cast(null as date) as estimate_end_date,
        true as is_current,
        cast(null as number) as estimate_consensus_id,
        c.companyid as spglobal_company_id,
        'visible_alpha' as data_source,
        current_timestamp() as ingested_at,
        current_timestamp() as updated_at

    from va_sd_source s
    inner join va_sd_params p
        on s.vacompanyid = p.vacompanyid
        and s.parameterid = p.parameterid
    inner join va_companies c
        on s.vacompanyid = c.vacompanyid
    left join scales sc
        on p.scaleid = sc.scaleid
    where c.cik is not null
      and (
          s.periodtype = 'RP'  -- Always include rolling periods (LTM/NTM/etc.)
          or {{ extract_va_year('s.period') }} >= year(current_date()) - 5
      )
),

-- CD transformed
va_cd_transformed as (
    select
        md5(concat_ws('|', 'va_cd', cast(s.vacompanyid as varchar), cast(s.parameterid as varchar), s.period)) as unique_id,
        c.cik,
        {{ extract_va_year('s.period') }} as fiscal_year,
        {{ parse_va_fiscal_period('s.period', 's.periodtype') }} as fiscal_period,
        date(s.revisiondate) as estimate_date,
        cast(null as integer) as days_to_report,
        p.parametername as metric_standardized,
        coalesce(p.currency, c.basecurrency) as currency,
        sc.scalename as scale,
        s.mean as value_mean,
        s.median as value_median,
        s.max as value_high,
        s.min as value_low,
        round(s.numberofbrokers)::integer as num_analysts,
        s.standarddeviation as std_dev,
        case
            when s.period like 'FY-%' then 'ANNUAL'
            when s.period like '_QFY-%' then 'QUARTERLY'
            when s.period like '_HFY-%' then 'SEMI_ANNUAL'
            when s.period like 'CY-%' then 'CALENDAR_YEAR'
            when s.period = 'LTM' then 'LTM'
            when s.period = 'NTM' then 'NTM'
            when s.period = 'STM' then 'STM'
            when s.period = 'NTMU' then 'NTMU'
            when s.period = 'STMU' then 'STMU'
            else 'OTHER'
        end as period_type,
        cast(null as boolean) as is_final,
        case
            when s.periodtype = 'RP' then cast(null as date)
            else {{ calc_va_period_end('s.period', 'c.fiscalyearendmonth') }}
        end as period_end_date,
        cast(null as date) as report_date,
        cast(null as date) as estimate_end_date,
        true as is_current,
        cast(null as number) as estimate_consensus_id,
        c.companyid as spglobal_company_id,
        'visible_alpha' as data_source,
        current_timestamp() as ingested_at,
        current_timestamp() as updated_at

    from va_cd_source s
    inner join va_cd_params p
        on s.vacompanyid = p.vacompanyid
        and s.parameterid = p.parameterid
    inner join va_companies c
        on s.vacompanyid = c.vacompanyid
    left join scales sc
        on p.scaleid = sc.scaleid
    where c.cik is not null
      and (
          s.periodtype = 'RP'
          or {{ extract_va_year('s.period') }} >= year(current_date()) - 5
      )
)

select * from va_sd_transformed
union all
select * from va_cd_transformed
