{{
    config(
        materialized='view',
        database='SILVER',
        schema='QUARTR',
        tags=['nextgen_equities'],
        snowflake_warehouse='EQUITIES_XS'
    )
}}

{# Bridge from quartr company_id to artemis CIK via ticker match.
   raw_quartr_companies.tickers is ARRAY of {ticker, exchange}.

   Pure ticker match is broken: e.g. META exists on Quartr as both id=4109
   (Meta Platforms / NasdaqGS) AND id=13554 (Metacon / OM Stockholm). Without
   exchange filtering, the Stockholm hydrogen company won arbitrarily and
   Meta's 121 transcripts disappeared from silver. Same pattern for ~30 other
   tickers (AU, GENI, KLAR, NIO, OS, TER, ...).

   Solution: only consider US primary exchanges in the natural ticker match.
   Our universe (dim_equity_companies) is overwhelmingly US listings + ADRs;
   any foreign-listed name we care about (LSEG.L, FIGM, ADYEY) goes through
   the quartr_ticker_overrides seed which always wins over natural matches. #}

{% set us_exchanges = [
    'NasdaqGS', 'NasdaqGM', 'NasdaqCM',
    'NYSE', 'NYSEAM', 'BATS'
] %}

with quartr_companies_flat as (
    select
        c.id as quartr_company_id,
        c.name as quartr_company_name,
        upper(trim(t.value:ticker::varchar)) as ticker,
        t.value:exchange::varchar as exchange,
        t.index as ticker_position
    from {{ source('QUARTR_LANDING', 'RAW_QUARTR_COMPANIES') }} c,
    lateral flatten(input => c.tickers) t
    where t.value:exchange::varchar in (
        {%- for ex in us_exchanges %}'{{ ex }}'{% if not loop.last %}, {% endif %}{% endfor -%}
    )
),

artemis_universe as (
    select
        upper(trim(ticker)) as ticker,
        cik,
        company_name
    from {{ ref('dim_equity_companies') }}
    where cik is not null
),

natural_matches as (
    select
        qcf.quartr_company_id,
        qcf.quartr_company_name,
        qcf.ticker,
        qcf.exchange,
        qcf.ticker_position,
        au.cik,
        au.company_name as artemis_company_name
    from quartr_companies_flat qcf
    inner join artemis_universe au on qcf.ticker = au.ticker
),

override_matches as (
    select
        ov.quartr_company_id,
        c.name as quartr_company_name,
        upper(trim(ov.artemis_ticker)) as ticker,
        cast(null as varchar) as exchange,
        cast(-1 as int) as ticker_position,  -- overrides always win
        au.cik,
        au.company_name as artemis_company_name
    from {{ ref('quartr_ticker_overrides') }} ov
    inner join {{ source('QUARTR_LANDING', 'RAW_QUARTR_COMPANIES') }} c
        on c.id = ov.quartr_company_id
    inner join artemis_universe au
        on au.ticker = upper(trim(ov.artemis_ticker))
),

joined as (
    select * from natural_matches
    union all
    select * from override_matches
)

select
    quartr_company_id,
    ticker,
    cik,
    exchange,
    quartr_company_name,
    artemis_company_name
from joined
qualify row_number() over (
    partition by ticker, cik
    order by ticker_position asc
) = 1
