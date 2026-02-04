{{
    config(
        materialized="incremental",
        unique_key=["unique_id"],
        incremental_strategy="merge",
        cluster_by=["cik", "period_end_date"],
        database="SILVER",
        snowflake_warehouse="SOLANA_2XLG",
        schema="CAPIQ",
        tags=["nextgen_equities"]
    )
}}

/*
    SILVER layer: S&P Global Capital IQ Financial Metrics
    Sources: Capital IQ financials, Visible Alpha SD/CD, Capital IQ Segments
*/

with source_data as (
    select
        fd.financialperiodid as financial_period_id,
        fd.dataitemid as data_item_id,
        fd.dataitemvalue as data_item_value,
        fd.unittypeid as unit_type_id,
        fd.nmflag as nm_flag,
        fp.companyid as company_id,
        fp.periodtypeid as period_type_id,
        fp.fiscalyear as fiscal_year,
        fp.fiscalquarter as fiscal_quarter,
        fi.financialinstanceid as financial_instance_id,
        fi.periodenddate as period_end_date,
        fi.filingdate as filing_date,
        fi.amendmentflag as is_amendment,
        fi.currencyid as currency_id,
        fi.accessionnumber as accession_number,
        fi.formtype as form_type,
        fi.restatementtypeid as restatement_type_id
    from {{ source('SPG_CLONE_XPRESSFEED', 'CIQFINANCIALDATA') }} fd
    inner join {{ source('SPG_CLONE_XPRESSFEED', 'CIQFINPERIOD') }} fp on fd.financialperiodid = fp.financialperiodid
    inner join {{ source('SPG_CLONE_XPRESSFEED', 'CIQFININSTANCE') }} fi on fp.financialperiodid = fi.financialperiodid
    where fi.latestforfinancialperiodflag = 1
      and fi.formtype in ('10-K', '10-K/A', '10-K405', '10KSB', '10KSB/A', '20-F', '20-F/A', 'K', 'Annual',
                          '10-Q', '10-Q/A', '10QSB', '10QSB/A', '6-K', 'Q', 'Quarterly',
                          'S-1', 'S-1/A', 'S-11', 'S-11/A', '8-K', '8-K/A')
    {% if is_incremental() %}
      and fi.filingdate >= dateadd(day, -{{ var('lookback_days', 30) }}, current_date())
    {% endif %}
),

companies as (
    select c.companyid, c.companyname, sym.symbolvalue as cik
    from {{ source('SPGLOBAL_XPRESSFEED', 'CIQCOMPANY') }} c
    left join {{ source('SPGLOBAL_XPRESSFEED', 'CIQSYMBOL') }} sym
        on c.companyid = sym.relatedcompanyid and sym.symboltypeid = 21
),

data_items as (
    select dataitemid, dataitemname, dataitemdescription
    from {{ source('SPGLOBAL_XPRESSFEED', 'CIQDATAITEM') }}
),

period_types as (
    select periodtypeid, periodtypename, periodtypeabbreviation
    from {{ source('SPG_CLONE_XPRESSFEED', 'CIQPERIODTYPE') }}
),

unit_types as (
    select unittypeid, unittypename, unittypevalue
    from {{ source('SPG_CLONE_XPRESSFEED', 'CIQFINUNITTYPE') }}
),

currencies as (
    select currencyid, isocode, currencyname
    from {{ source('SPGLOBAL_XPRESSFEED', 'REFCURRENCY') }}
),

restatement_types as (
    select restatementtypeid, restatementtypename
    from {{ source('SPG_CLONE_XPRESSFEED', 'CIQRESTATEMENTTYPE') }}
),

display_info as (
    select
        did.dataitemid,
        ds.displaysectionname,
        did.displaysectionsortorder,
        did.dataitemsortorder,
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
    from {{ source('SPG_CLONE_XPRESSFEED', 'CIQFINDATAITEMDISPLAY') }} did
    inner join {{ source('SPG_CLONE_XPRESSFEED', 'CIQFINDISPLAYTYPE') }} dt on did.displaytypeid = dt.displaytypeid
    inner join {{ source('SPG_CLONE_XPRESSFEED', 'CIQFINDISPLAYSECTION') }} ds on did.displaysectionid = ds.displaysectionid
    where dt.displaytypeid in (35, 37, 39, 41, 42, 43)
    qualify row_number() over (partition by did.dataitemid order by dt.displaytypeid) = 1
),

transformed as (
    select
        md5(concat_ws('|', cast(s.financial_instance_id as varchar), cast(s.data_item_id as varchar))) as unique_id,
        s.accession_number as filing_id,
        try_cast(c.cik as integer) as cik,
        s.company_id as spglobal_company_id,
        s.fiscal_year,
        {{ parse_capiq_fiscal_period('pt.periodtypeabbreviation', 's.fiscal_quarter') }} as fiscal_period,
        {{ calc_capiq_period_start('pt.periodtypeabbreviation', 's.period_end_date') }} as period_start_date,
        date(s.period_end_date) as period_end_date,
        date(s.filing_date) as report_date,
        cast(s.data_item_id as varchar) as capiq_data_item_id,
        di.dataitemname as metric_name,
        di.dataitemdescription as metric_description,
        s.data_item_value * coalesce(ut.unittypevalue, 1) as value,
        cur.isocode as currency,
        disp.statement_type,
        disp.displaysectionname as section_name,
        coalesce(disp.displaysectionsortorder, 9999) * 10000 + coalesce(disp.dataitemsortorder, 9999) as presentation_order,
        case when lower(di.dataitemname) like '%non%gaap%' or lower(di.dataitemname) like '%normaliz%'
             or lower(di.dataitemname) like '%adjusted%' or lower(di.dataitemname) like '%excl%' then false else true end as is_gaap,
        rst.restatementtypename = 'Restated' as is_restated,
        s.nm_flag = 1 as is_not_meaningful,
        s.is_amendment = 1 as is_amendment,
        s.form_type,
        rst.restatementtypename as restatement_type_name,
        s.financial_instance_id,
        s.financial_period_id,
        'spglobal_capiq' as source_system,
        current_timestamp() as ingested_at,
        current_timestamp() as updated_at
    from source_data s
    left join companies c on s.company_id = c.companyid
    left join data_items di on s.data_item_id = di.dataitemid
    left join period_types pt on s.period_type_id = pt.periodtypeid
    left join unit_types ut on s.unit_type_id = ut.unittypeid
    left join currencies cur on s.currency_id = cur.currencyid
    left join restatement_types rst on s.restatement_type_id = rst.restatementtypeid
    left join display_info disp on s.data_item_id = disp.dataitemid
    where c.cik is not null
),

-- Visible Alpha sources
va_source_data as (
    select vacompanyid, parameterid, revisiondate, period, periodtype, value, modeofcalculation
    from {{ source('SPGLOBAL_XPRESSFEED', 'VAACTUALSSDLATEST') }}
    where modeofcalculation = 'FILINGS' and value is not null
    {% if is_incremental() %}
      and revisiondate >= dateadd(day, -{{ var('lookback_days', 30) }}, current_date())
    {% endif %}
),

va_parameters as (
    select vacompanyid, parameterid, parametername, displayparametername, currency, scaleid, accountingbasistype
    from {{ source('SPGLOBAL_XPRESSFEED', 'VAMETASD') }}
),

va_companies as (
    select vc.vacompanyid, vc.companyid, vc.fiscalyearendmonth, vc.basecurrency, sym.symbolvalue as cik
    from {{ source('SPGLOBAL_XPRESSFEED', 'VACOMPANY') }} vc
    left join {{ source('SPG_CLONE_XPRESSFEED', 'CIQSYMBOL') }} sym
        on vc.companyid = sym.relatedcompanyid and sym.symboltypeid = 21
),

va_transformed as (
    select
        md5(concat_ws('|', 'va', cast(s.vacompanyid as varchar), cast(s.parameterid as varchar), s.period)) as unique_id,
        null as filing_id,
        try_cast(c.cik as integer) as cik,
        c.companyid as spglobal_company_id,
        {{ extract_va_year('s.period') }} as fiscal_year,
        {{ parse_va_fiscal_period('s.period', 's.periodtype') }} as fiscal_period,
        {{ calc_va_period_start('s.period', 'c.fiscalyearendmonth') }} as period_start_date,
        {{ calc_va_period_end('s.period', 'c.fiscalyearendmonth') }} as period_end_date,
        date(s.revisiondate) as report_date,
        concat('va_', cast(p.parameterid as varchar)) as capiq_data_item_id,
        p.parametername as metric_name,
        p.displayparametername as metric_description,
        s.value as value,  -- VA data is already in actual values, do NOT multiply by scale factor
        coalesce(p.currency, c.basecurrency) as currency,
        {{ derive_statement_type('p.parametername', 'OTHER') }} as statement_type,
        null as section_name,
        null as presentation_order,
        case when p.accountingbasistype = 'GAAP' then true when p.accountingbasistype = 'Operating' then false else null end as is_gaap,
        false as is_restated,
        false as is_not_meaningful,
        false as is_amendment,
        null as form_type,
        null as restatement_type_name,
        null as financial_instance_id,
        null as financial_period_id,
        'visible_alpha' as source_system,
        current_timestamp() as ingested_at,
        current_timestamp() as updated_at
    from va_source_data s
    inner join va_parameters p on s.vacompanyid = p.vacompanyid and s.parameterid = p.parameterid
    inner join va_companies c on s.vacompanyid = c.vacompanyid
    where c.cik is not null and {{ extract_va_year('s.period') }} is not null
),

-- Visible Alpha CD (company-specific metrics)
va_cd_source_data as (
    select vacompanyid, parameterid, revisiondate, period, periodtype, value
    from {{ source('SPGLOBAL_XPRESSFEED', 'VAACTUALSCDLATEST') }}
    where value is not null
    {% if is_incremental() %}
      and revisiondate >= dateadd(day, -{{ var('lookback_days', 30) }}, current_date())
    {% endif %}
),

va_cd_parameters as (
    select vacompanyid, parameterid, parametername, displayparametername, currency, scaleid
    from {{ source('SPGLOBAL_XPRESSFEED', 'VAMETACD') }}
),

va_cd_transformed as (
    select
        md5(concat_ws('|', 'va_cd', cast(s.vacompanyid as varchar), cast(s.parameterid as varchar), s.period)) as unique_id,
        null as filing_id,
        try_cast(c.cik as integer) as cik,
        c.companyid as spglobal_company_id,
        {{ extract_va_year('s.period') }} as fiscal_year,
        {{ parse_va_fiscal_period('s.period', 's.periodtype') }} as fiscal_period,
        {{ calc_va_period_start('s.period', 'c.fiscalyearendmonth') }} as period_start_date,
        {{ calc_va_period_end('s.period', 'c.fiscalyearendmonth') }} as period_end_date,
        date(s.revisiondate) as report_date,
        concat('va_cd_', cast(p.parameterid as varchar)) as capiq_data_item_id,
        p.parametername as metric_name,
        p.displayparametername as metric_description,
        s.value as value,  -- VA data is already in actual values, do NOT multiply by scale factor
        coalesce(p.currency, c.basecurrency) as currency,
        {{ derive_statement_type('p.parametername', 'SEGMENT') }} as statement_type,
        null as section_name,
        null as presentation_order,
        false as is_gaap,
        false as is_restated,
        false as is_not_meaningful,
        false as is_amendment,
        null as form_type,
        null as restatement_type_name,
        null as financial_instance_id,
        null as financial_period_id,
        'visible_alpha' as source_system,
        current_timestamp() as ingested_at,
        current_timestamp() as updated_at
    from va_cd_source_data s
    inner join va_cd_parameters p on s.vacompanyid = p.vacompanyid and s.parameterid = p.parameterid
    inner join va_companies c on s.vacompanyid = c.vacompanyid
    where c.cik is not null and {{ extract_va_year('s.period') }} is not null
),

-- Capital IQ Segments
segment_source_data as (
    select
        d.financialcollectionid, d.segmentid, d.dataitemid, d.dataitemvalue, d.unittypeid,
        s.companyid, s.segmentname,
        fc.financialinstanceid, fc.currencyid,
        fi.periodenddate, fi.filingdate, fi.accessionnumber, fi.formtype, fi.restatementtypeid,
        fp.periodtypeid, fp.fiscalyear, fp.fiscalquarter
    from {{ source('SPG_CLONE_XPRESSFEED', 'CIQSEGCOLLECTIONASRPTDDATA') }} d
    inner join {{ source('SPG_CLONE_XPRESSFEED', 'CIQSEGMENT') }} s on d.segmentid = s.segmentid
    inner join {{ source('SPG_CLONE_XPRESSFEED', 'CIQFINCOLLECTION') }} fc on d.financialcollectionid = fc.financialcollectionid
    inner join {{ source('SPG_CLONE_XPRESSFEED', 'CIQFININSTANCE') }} fi on fc.financialinstanceid = fi.financialinstanceid
    inner join {{ source('SPG_CLONE_XPRESSFEED', 'CIQFINPERIOD') }} fp on fi.financialperiodid = fp.financialperiodid
    where fi.latestforfinancialperiodflag = 1 and s.segmenttypeid = 1
    {% if is_incremental() %}
      and fi.filingdate >= dateadd(day, -{{ var('lookback_days', 30) }}, current_date())
    {% endif %}
),

segment_transformed as (
    select
        md5(concat_ws('|', 'seg', cast(s.financialcollectionid as varchar), cast(s.segmentid as varchar), cast(s.dataitemid as varchar))) as unique_id,
        s.accessionnumber as filing_id,
        try_cast(c.cik as integer) as cik,
        s.companyid as spglobal_company_id,
        s.fiscalyear as fiscal_year,
        {{ parse_capiq_fiscal_period('pt.periodtypeabbreviation', 's.fiscalquarter') }} as fiscal_period,
        {{ calc_capiq_period_start('pt.periodtypeabbreviation', 's.periodenddate') }} as period_start_date,
        date(s.periodenddate) as period_end_date,
        date(s.filingdate) as report_date,
        concat('seg_', cast(s.segmentid as varchar), '_', cast(s.dataitemid as varchar)) as capiq_data_item_id,
        concat(s.segmentname, ' - ', di.dataitemname) as metric_name,
        concat('Segment: ', s.segmentname, ' | ', di.dataitemdescription) as metric_description,
        s.dataitemvalue * coalesce(ut.unittypevalue, 1) as value,
        cur.isocode as currency,
        {{ derive_segment_statement_type('di.dataitemname') }} as statement_type,
        'Business Segments' as section_name,
        null as presentation_order,
        true as is_gaap,
        rst.restatementtypename = 'Restated' as is_restated,
        false as is_not_meaningful,
        false as is_amendment,
        s.formtype as form_type,
        rst.restatementtypename as restatement_type_name,
        s.financialinstanceid as financial_instance_id,
        null as financial_period_id,
        'spglobal_capiq' as source_system,
        current_timestamp() as ingested_at,
        current_timestamp() as updated_at
    from segment_source_data s
    left join companies c on s.companyid = c.companyid
    left join data_items di on s.dataitemid = di.dataitemid
    left join period_types pt on s.periodtypeid = pt.periodtypeid
    left join unit_types ut on s.unittypeid = ut.unittypeid
    left join currencies cur on s.currencyid = cur.currencyid
    left join restatement_types rst on s.restatementtypeid = rst.restatementtypeid
    where c.cik is not null
),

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
where unique_id not in (select unique_id from {{ this }})
{% endif %}
