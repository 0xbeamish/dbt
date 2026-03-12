{{
    config(
        severity='warn'
    )
}}

{#
    Validates that every non-amendment filing with Statement-category roles
    has at least one role classified as income_statement, balance_sheet,
    and cash_flow.

    Amendments (10-K/A, 10-Q/A, etc.) are excluded — they often have
    incomplete statement sets.
#}

with statement_coverage as (
    select
        p.accession_number,
        max(case when p.statement_type = 'income_statement' then 1 else 0 end) as has_is,
        max(case when p.statement_type = 'balance_sheet' then 1 else 0 end) as has_bs,
        max(case when p.statement_type = 'cash_flow' then 1 else 0 end) as has_cf
    from {{ ref('stg_presentation') }} p
    inner join {{ source('EDGAR_SEC_XBRL', 'raw_sec_xbrl_filing_metadata') }} fm
        on p.accession_number = fm.accession_number
    where p.category = 'Statement'
      and fm.form_type not like '%/A'
    group by p.accession_number
)

select accession_number, 'income_statement' as missing_type from statement_coverage where has_is = 0
union all
select accession_number, 'balance_sheet' as missing_type from statement_coverage where has_bs = 0
union all
select accession_number, 'cash_flow' as missing_type from statement_coverage where has_cf = 0
