{{
    config(
        materialized="table",
        database="GOLD",
        snowflake_warehouse="EQUITIES_XS",
        schema="EQUITIES",
        tags=["nextgen_equities"]
    )
}}

/*
    Equity Companies Metadata

    This model creates a company master by joining our curated seed list
    with S&P Global Capital IQ data. The seed file is the source of truth
    for which companies to include.

    Join Strategy: Uses CIK (SEC identifier) as the primary join key to CapIQ.
    This makes the model vendor-agnostic - if we switch data providers, we only
    need to change how we look up CIK, not the seed file.

    Data Sources:
    - equity_companies_seed: Curated list of companies (ticker, company_name, cik)
    - spglobal_trial.xpressfeed: S&P Global Capital IQ data for enrichment (joined via CIK)
*/

with seed_companies as (
    select
        ticker,
        company_name,
        cik,
        spglobal_company_id,
        currency_type,
        exchange,
        sector,
        entity_type,
        state_of_incorporation,
        business_city,
        business_state,
        business_zip,
        business_phone,
        country_code,
        year_founded
    from {{ ref('artemis_equity_companies_seed') }}
),

-- Get CIK to companyid mapping from CapIQ
cik_mapping as (
    select
        relatedcompanyid as companyid,
        symbolvalue as cik
    from {{ source('SPGLOBAL_XPRESSFEED', 'CIQSYMBOL') }}
    where symboltypeid = 21  -- CIK symbol type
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
        c.countryid,
        cm.cik
    from {{ source('SPGLOBAL_XPRESSFEED', 'CIQCOMPANY') }} c
    left join cik_mapping cm
        on c.companyid = cm.companyid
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

-- Enrich CapIQ companies with all reference data
capiq_enriched as (
    select
        c.*,
        pt.securityid,
        pt.tradingitemid,
        pt.tickersymbol,
        pt.exchangename,
        pt.exchangesymbol,
        cst.companystatustypename,
        cty.companytypename
    from capiq_companies c
    left join primary_trading pt
        on c.companyid = pt.companyid
    left join company_status cst
        on c.companystatustypeid = cst.companystatustypeid
    left join company_type cty
        on c.companytypeid = cty.companytypeid
)

select
    -- Identifiers (seed is source of truth for CIK)
    md5(
        cast(sc.cik as varchar)
        || '|'
        || sc.ticker
    ) as artemis_company_id,
    sc.company_name,
    sc.cik,
    sc.ticker,

    -- Seed values take priority, CapIQ as fallback
    coalesce(nullif(sc.exchange, ''), ce.exchangename) as exchange,
    coalesce(nullif(sc.spglobal_company_id, -1), ce.companyid) as spglobal_company_id,
    sc.currency_type,

    -- Company classification
    coalesce(nullif(sc.sector, ''), ind.simpleindustrydescription) as sector,
    coalesce(nullif(sc.entity_type, ''), ce.companytypename) as entity_type,

    -- Incorporation
    coalesce(nullif(sc.state_of_incorporation, ''), incs.abbreviation) as state_of_incorporation,

    -- Business location
    coalesce(nullif(sc.business_city, ''), ce.city) as business_city,
    coalesce(nullif(sc.business_state, ''), bs.abbreviation) as business_state,
    coalesce(nullif(sc.business_zip, ''), ce.zipcode) as business_zip,
    coalesce(nullif(sc.business_phone, ''), ce.officephonevalue) as business_phone,
    coalesce(nullif(sc.country_code, ''), cnt.isocountry2) as country_code,

    -- Other attributes
    coalesce(sc.year_founded, ce.yearfounded) as year_founded,

    -- Status (active if Operating or Operating Subsidiary, or if seed has entity_type filled in)
    case
        when ce.companystatustypename in ('Operating', 'Operating Subsidiary') then true
        when sc.entity_type is not null and sc.entity_type != '' then true
        else false
    end as is_active

from seed_companies sc

-- Join to CapIQ data using CIK (vendor-agnostic identifier)
left join capiq_enriched ce
    on sc.cik = try_cast(ce.cik as integer)

-- Join reference tables
left join industry ind
    on ce.simpleindustryid = ind.simpleindustryid
left join states bs
    on ce.stateid = bs.stateid
left join states incs
    on ce.incorporationstateid = incs.stateid
left join countries cnt
    on ce.countryid = cnt.countryid

order by sc.company_name
