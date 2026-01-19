{{
    config(
        materialized="table",
        database="GOLD",
        schema="EQUITIES",
    )
}}

/*
    Equity Companies Metadata

    This model creates a company master by joining our curated seed list
    with S&P Global Capital IQ data. The seed file is the source of truth
    for which companies to include.

    Data Sources:
    - equity_companies_seed: Curated list of companies (ticker, company_name, cik)
    - spglobal_trial.xpressfeed: S&P Global Capital IQ data
*/

with seed_companies as (
    select
        ticker as seed_ticker,
        company_name as seed_company_name,
        cik as seed_cik
    from {{ ref('equity_companies_seed') }}
),

-- Get companies from CapIQ
capiq_companies as (
    select
        c.companyid,
        c.companyname,
        c.city,
        c.zipcode,
        c.officephonevalue,
        c.yearfounded,
        c.companystatustypeid,
        c.companytypeid,
        c.simpleindustryid,
        c.stateid,
        c.incorporationstateid,
        c.countryid
    from {{ source('SPGLOBAL_XPRESSFEED', 'CIQCOMPANY') }} c
),

-- Get primary US trading item (ticker/exchange) for each company
-- Prioritize NYSE, NASDAQ, then others
trading_items as (
    select
        c.companyid,
        s.securityid,
        ti.tradingitemid,
        ti.tickersymbol,
        e.exchangename,
        e.exchangesymbol,
        row_number() over (
            partition by c.companyid
            order by
                case e.exchangesymbol
                    when 'NYSE' then 1
                    when 'NASD' then 2
                    when 'AMEX' then 3
                    else 99
                end,
                ti.primaryflag desc,
                ti.tradingitemid
        ) as exchange_priority
    from {{ source('SPGLOBAL_XPRESSFEED', 'CIQCOMPANY') }} c
    inner join {{ source('SPGLOBAL_XPRESSFEED', 'CIQSECURITY') }} s
        on c.companyid = s.companyid
    inner join {{ source('SPGLOBAL_XPRESSFEED', 'CIQTRADINGITEM') }} ti
        on s.securityid = ti.securityid
    inner join {{ source('SPGLOBAL_XPRESSFEED', 'REFEXCHANGE') }} e
        on ti.exchangeid = e.exchangeid
    where ti.tickersymbol is not null
),

primary_trading as (
    select *
    from trading_items
    where exchange_priority = 1
),

-- Get CIK from ciqSymbol (symbolTypeId = 21)
cik_symbols as (
    select
        s.relatedcompanyid as companyid,
        try_cast(s.symbolvalue as integer) as cik
    from {{ source('SPGLOBAL_XPRESSFEED', 'CIQSYMBOL') }} s
    where s.symboltypeid = 21  -- SEC CIK number
),

-- Reference tables
company_status as (
    select
        companystatustypeid,
        companystatustypename
    from {{ source('SPGLOBAL_XPRESSFEED', 'REFCOMPANYSTATUSTYPE') }}
),

company_type as (
    select
        companytypeid,
        companytypename
    from {{ source('SPGLOBAL_XPRESSFEED', 'REFCOMPANYTYPE') }}
),

industry as (
    select
        simpleindustryid,
        simpleindustrydescription
    from {{ source('SPGLOBAL_XPRESSFEED', 'REFSIMPLEINDUSTRY') }}
),

states as (
    select
        stateid,
        state,
        abbreviation
    from {{ source('SPGLOBAL_XPRESSFEED', 'REFSTATE') }}
),

countries as (
    select
        countryid,
        country,
        isocountry2
    from {{ source('SPGLOBAL_XPRESSFEED', 'REFCOUNTRYGEO') }}
),

-- Join CapIQ data with CIK and filter to active companies only
-- Also handle duplicate CIKs by prioritizing public companies
capiq_with_cik as (
    select
        c.*,
        cik.cik,
        pt.securityid,
        pt.tradingitemid,
        pt.tickersymbol,
        pt.exchangename,
        pt.exchangesymbol,
        cst.companystatustypename,
        cty.companytypename,
        -- Rank to handle duplicate CIKs: prefer public companies, then by companyid
        row_number() over (
            partition by cik.cik
            order by
                case cty.companytypename
                    when 'Public Company' then 1
                    else 2
                end,
                c.companyid
        ) as cik_priority
    from capiq_companies c
    inner join cik_symbols cik
        on c.companyid = cik.companyid
    left join primary_trading pt
        on c.companyid = pt.companyid
    left join company_status cst
        on c.companystatustypeid = cst.companystatustypeid
    left join company_type cty
        on c.companytypeid = cty.companytypeid
    where cik.cik is not null
      -- Filter to active companies only
      and cst.companystatustypename in ('Operating', 'Operating Subsidiary')
),

-- Select only the top-ranked company per CIK
capiq_deduplicated as (
    select *
    from capiq_with_cik
    where cik_priority = 1
)

select
    -- Identifiers (use seed values as source of truth for ticker and company name)
    md5(
        cast(sc.seed_cik as varchar)
        || '|'
        || sc.seed_ticker
    ) as artemis_company_id,
    sc.seed_company_name as company_name,
    sc.seed_cik as cik,
    sc.seed_ticker as ticker,
    cwc.exchangename as exchange,
    cwc.companyid as spglobal_company_id,

    -- Company classification
    ind.simpleindustrydescription as sector,
    cwc.companytypename as entity_type,

    -- Incorporation
    incs.abbreviation as state_of_incorporation,

    -- Business location
    cwc.city as business_city,
    bs.abbreviation as business_state,
    cwc.zipcode as business_zip,
    cwc.officephonevalue as business_phone,
    cnt.isocountry2 as country_code,

    -- Other attributes
    cwc.yearfounded as year_founded,

    -- Status (always true since we filter to active companies)
    true as is_active

from seed_companies sc

-- Inner join to CapIQ data on CIK (seed is source of truth)
inner join capiq_deduplicated cwc
    on sc.seed_cik = cwc.cik

-- Join reference tables
left join industry ind
    on cwc.simpleindustryid = ind.simpleindustryid
left join states bs
    on cwc.stateid = bs.stateid
left join states incs
    on cwc.incorporationstateid = incs.stateid
left join countries cnt
    on cwc.countryid = cnt.countryid

order by sc.seed_company_name
