{{
    config(
        materialized="table",
        database="GOLD",
        snowflake_warehouse="EQUITIES_XS",
        schema="EQUITIES",
        tags=["nextgen_equities_weekly", "ai_agent_enabled"],
        group="nextgen_equities_weekly"
    )
}}

/*
    Equity Companies Metadata

    This model creates a company master by joining our curated seed list
    with S&P Global Capital IQ data and DLT-pipeline AI-generated company
    profiles. The seed file is the source of truth for which companies to
    include.

    Join Strategy: Uses CIK (SEC identifier) as the primary join key to CapIQ,
    and ticker as the join key to DLT profiles.
    This makes the model vendor-agnostic - if we switch data providers, we only
    need to change how we look up CIK, not the seed file.

    Data Sources:
    - equity_companies_seed: Curated list of companies (ticker, company_name, cik)
    - spglobal_trial.xpressfeed: S&P Global Capital IQ data for enrichment (joined via CIK)
    - DLT_COMPS_PIPELINE: AI-generated company profiles with rich structured research (joined via ticker)

    Coalesce Priority: seed > CapIQ > DLT (for overlapping fields)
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
        year_founded,
        lower(trim(price_only)) = 'true' as price_only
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
    {# Dedup to one row per CIK: many CIKs map to multiple companyids
       (e.g., HIMS shares CIK 1773751 with its former SPAC Oaktree Acquisition Corp).
       Prefer Operating companies over Acquired/Inactive, then newest companyid. #}
    qualify row_number() over (
        partition by cm.cik
        order by
            case c.companystatustypeid
                when 1 then 1  -- Operating
                when 2 then 2  -- Operating Subsidiary
                else 99
            end,
            c.companyid desc
    ) = 1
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

capiq_enriched as (
    select
        c.companyid,
        c.companyname,
        c.city,
        c.zipcode,
        c.officephonevalue,
        c.yearfounded,
        c.cik,
        pt.securityid,
        pt.tradingitemid,
        pt.tickersymbol,
        pt.exchangename,
        pt.exchangesymbol,
        cst.companystatustypename,
        cty.companytypename,
        ind.simpleindustrydescription,
        bs.abbreviation as business_state_abbr,
        incs.abbreviation as incorporation_state_abbr,
        cnt.isocountry2
    from capiq_companies c
    left join primary_trading pt
        on c.companyid = pt.companyid
    left join company_status cst
        on c.companystatustypeid = cst.companystatustypeid
    left join company_type cty
        on c.companytypeid = cty.companytypeid
    left join industry ind
        on c.simpleindustryid = ind.simpleindustryid
    left join states bs
        on c.stateid = bs.stateid
    left join states incs
        on c.incorporationstateid = incs.stateid
    left join countries cnt
        on c.countryid = cnt.countryid
),

dlt_profiles as (
    select
        upper(ticker) as ticker,

        parse_json(profile_json):overview:description::varchar as description,
        parse_json(profile_json):comparability_tags:sector::varchar as sector,
        parse_json(profile_json):comparability_tags:sub_sector::varchar as sub_sector,
        try_to_number(parse_json(profile_json):overview:founded::varchar) as year_founded,
        try_to_number(parse_json(profile_json):overview:employee_count::varchar) as employee_count,

        parse_json(profile_json):business_model as profile_business_model,
        parse_json(profile_json):growth_narrative as profile_growth_narrative,
        parse_json(profile_json):competitive_position as profile_competitive_position,
        parse_json(profile_json):risk_factors as profile_risk_factors,
        parse_json(profile_json):ownership as profile_ownership,
        parse_json(profile_json):comparability_tags as profile_comparability_tags,
        parse_json(profile_json):data_quality as profile_data_quality

    from {{ source('DLT_COMPS_PIPELINE', 'RAW_ARTEMIS_COMPS_COMPANY_PROFILES') }}
    qualify row_number() over (
        partition by upper(ticker)
        order by updated_at desc
    ) = 1
),

ticker_branding as (
    select
        upper(ticker) as ticker,
        try_cast(cik as integer) as cik,
        coalesce(nullif(branding_icon_url, ''), branding_logo_url) as branding_icon_url
    from {{ source('MASSIVE_PIPELINE', 'RAW_MASSIVE_TICKER_OVERVIEW') }}
    qualify row_number() over (
        partition by upper(ticker), try_cast(cik as integer)
        order by load_timestamp desc
    ) = 1
)

select
    md5(
        coalesce(cast(sc.cik as varchar), '__null__')
        || '|'
        || sc.ticker
    ) as artemis_company_id,
    sc.ticker,
    sc.company_name,
    sc.cik,
    coalesce(nullif(sc.spglobal_company_id, -1), ce.companyid) as spglobal_company_id,

    coalesce(nullif(sc.sector, ''), ce.simpleindustrydescription, dp.sector) as sector,
    dp.sub_sector,
    coalesce(nullif(sc.entity_type, ''), ce.companytypename) as entity_type,
    case
        when ce.companystatustypename in ('Operating', 'Operating Subsidiary') then true
        when sc.entity_type is not null and sc.entity_type != '' then true
        else false
    end as is_active,

    dp.description as company_description,
    coalesce(sc.year_founded, ce.yearfounded, dp.year_founded) as year_founded,
    dp.employee_count,
    coalesce(nullif(sc.exchange, ''), ce.exchangename) as exchange,
    sc.currency_type,

    coalesce(nullif(sc.business_city, ''), ce.city) as business_city,
    coalesce(nullif(sc.business_state, ''), ce.business_state_abbr) as business_state,
    coalesce(nullif(sc.business_zip, ''), ce.zipcode) as business_zip,
    coalesce(nullif(sc.country_code, ''), ce.isocountry2) as country_code,
    coalesce(nullif(sc.state_of_incorporation, ''), ce.incorporation_state_abbr) as state_of_incorporation,
    coalesce(nullif(sc.business_phone, ''), ce.officephonevalue) as business_phone,

    tb.branding_icon_url,

    dp.profile_business_model,
    dp.profile_growth_narrative,
    dp.profile_competitive_position,
    dp.profile_risk_factors,
    dp.profile_ownership,
    dp.profile_comparability_tags,
    dp.profile_data_quality,

    sc.price_only

from seed_companies sc

left join capiq_enriched ce
    on sc.cik = try_cast(ce.cik as integer)

left join dlt_profiles dp
    on upper(sc.ticker) = dp.ticker

left join ticker_branding tb
    on upper(sc.ticker) = tb.ticker
    and sc.cik = tb.cik
