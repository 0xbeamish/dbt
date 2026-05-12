{{
    config(
        materialized="view",
        database="GOLD",
        snowflake_warehouse="EQUITIES_S",
        schema="SEC_EDGAR",
        tags=["nextgen_equities_weekly"],
        group="nextgen_equities_weekly"
    )
}}

/*
    Gold layer: Representative Filings

    Maps each (cik, fiscal_year, fiscal_period) to the representative
    accession_number whose presentation tree should be used for statement
    rendering. Picks the original filing (earliest filing_date) with
    form_type 10-K, 10-Q, 20-F, or 40-F, excluding amendments
    which typically have incomplete presentation linkbases.

    Source: ref('silver_presentation_tree'), ref('silver_facts_final')
*/

with filing_metadata as (
    select distinct
        accession_number,
        cik,
        ticker,
        company_name,
        fiscal_year,
        fiscal_period,
        fiscal_year_end,
        form_type,
        filing_date
    from {{ ref('silver_facts_final') }}
    where form_type in ('10-K', '10-Q', '20-F', '40-F')
      and fiscal_year is not null
      and fiscal_period is not null
      and fiscal_period != 'OTHER'
)

select
    f.cik,
    f.ticker,
    f.company_name,
    f.fiscal_year,
    f.fiscal_period,
    f.fiscal_year_end,
    f.accession_number,
    f.form_type,
    f.filing_date
from filing_metadata f
where exists (
    select 1
    from {{ ref('silver_presentation_tree') }} t
    where t.accession_number = f.accession_number
      and t.statement_type is not null
)
qualify row_number() over (
    partition by f.cik, f.fiscal_year, f.fiscal_period
    order by f.filing_date asc
) = 1
