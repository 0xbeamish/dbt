{{
    config(
        materialized="incremental",
        unique_key=["cik", "fiscal_year", "fiscal_period", "fiscal_year_end"],
        incremental_strategy="merge",
        cluster_by=["cik"],
        database="BRONZE",
        snowflake_warehouse="EQUITIES_XS",
        schema="SEC_EDGAR",
        tags=["nextgen_equities"]
    )
}}

{#
    Fiscal Calendar Dimension

    Discovers FYE regimes per company from DEI XBRL data, then generates
    a fiscal calendar (FY, Q1-Q4, YTD_Q2, YTD_Q3) for each regime.
    Single source of truth for fiscal period classification.

    Grain: (cik, fiscal_year, fiscal_period, fiscal_year_end)
    fiscal_year_end is 2-digit month (e.g. '04' for April, '12' for December).
    Both old and new calendar rows coexist during FYE transitions.

    Sources: DLT_LANDING.raw_sec_xbrl_filings (facts, filing_metadata)
#}

with filing_metadata as (
    select
        fm.accession_number,
        fm.cik,
        fm.ticker,
        fm.fiscal_year_end as metadata_fiscal_year_end,
        try_cast(fm.filing_date as date) as filing_date,
        try_cast(fm.report_date as date) as report_date,
        fm.extraction_timestamp
    from {{ source('EDGAR_SEC_XBRL', 'raw_sec_xbrl_filing_metadata') }} fm
    where fm.form_type in (
        '10-K', '10-K/A', '20-F', '20-F/A',
        '10-Q', '10-Q/A',
        'S-1', 'S-1/A',
        '40-F', '40-F/A'
    )
    {# -- Dedup re-extraction duplicates: one row per accession -- #}
    qualify row_number() over (
        partition by fm.accession_number order by fm.extraction_timestamp desc
    ) = 1
),

{# -- On incremental runs, identify CIKs with new filings.
     We reprocess ALL filings for affected CIKs (not just the new ones)
     because a new filing can introduce a regime change that shifts
     which fiscal years belong to which regime. -- #}
{% if is_incremental() %}
incremental_ciks as (
    select distinct cik
    from filing_metadata
    {# -- 3-day lookback buffer accounts for late-arriving extractions
         and re-parses. Matches the pattern used in stg_facts. -- #}
    where extraction_timestamp > (
        select coalesce(max(ingested_at), '1900-01-01'::timestamp_ntz) - interval '3 days'
        from {{ this }}
    )
),

incremental_filing_metadata as (
    select accession_number
    from filing_metadata
    where cik in (select cik from incremental_ciks)
),
{% endif %}

dei_fields as (
    select accession_number, max(value) as dei_fiscal_year_end
    from {{ source('EDGAR_SEC_XBRL', 'raw_sec_xbrl_facts') }}
    where concept = 'dei:CurrentFiscalYearEndDate'
    {% if is_incremental() %}
        and accession_number in (select accession_number from incremental_filing_metadata)
    {% endif %}
    group by accession_number
),

{# -- Raw DEI end dates: one per (cik, fiscal_period, actual_end_date).
     No fiscal_year used — we match to dim rows by date proximity
     and then chain within the dim's own fiscal_year structure.
     Latest filing wins when multiple filings report the same end date. -- #}
dei_period_end_dates as (
    select accession_number, max(value) as period_end_date_str
    from {{ source('EDGAR_SEC_XBRL', 'raw_sec_xbrl_facts') }}
    where concept = 'dei:DocumentPeriodEndDate'
    {% if is_incremental() %}
        and accession_number in (select accession_number from incremental_filing_metadata)
    {% endif %}
    group by accession_number
),

dei_period_focus as (
    select accession_number, max(value) as fiscal_period_focus
    from {{ source('EDGAR_SEC_XBRL', 'raw_sec_xbrl_facts') }}
    where concept = 'dei:DocumentFiscalPeriodFocus'
    {% if is_incremental() %}
        and accession_number in (select accession_number from incremental_filing_metadata)
    {% endif %}
    group by accession_number
),

dei_end_dates as (
    select
        fm.cik,
        dp.fiscal_period_focus as fiscal_period,
        try_cast(de.period_end_date_str as date) as actual_end_date
    from filing_metadata fm
    inner join dei_period_end_dates de on fm.accession_number = de.accession_number
    inner join dei_period_focus dp on fm.accession_number = dp.accession_number
    where dp.fiscal_period_focus in ('FY', 'Q1', 'Q2', 'Q3')
      and try_cast(de.period_end_date_str as date) is not null
    qualify row_number() over (
        partition by fm.cik, dp.fiscal_period_focus, try_cast(de.period_end_date_str as date)
        order by fm.filing_date desc
    ) = 1
),

{# -- One row per filing with normalized 2-digit FYE month.
     DEI preferred; metadata fallback. Normalized to month-only to
     collapse 52/53-week variance (AAPL --09-24/--09-28 → '09').
     For 52/53-week filers whose year-end lands in early days of the
     next month (e.g. TRMB --01-03), round to the previous month
     (day <= 7 → previous month). This prevents false regime changes
     at the Dec/Jan boundary. -- #}
dei_fye_raw as (
    select
        fm.cik,
        fm.ticker,
        fm.filing_date,
        fm.report_date,
        fm.extraction_timestamp,
        coalesce(
            case
                when dei.dei_fiscal_year_end regexp '^--[0-9]{2}-[0-9]{2}$'
                then
                    case
                        {# -- Day <= 7: round to previous month (52/53-week bleed) -- #}
                        when try_cast(substr(dei.dei_fiscal_year_end, 6, 2) as integer) <= 7
                        then lpad(mod(try_cast(substr(dei.dei_fiscal_year_end, 3, 2) as integer) - 2 + 12, 12) + 1, 2, '0')
                        else substr(dei.dei_fiscal_year_end, 3, 2)
                    end
            end,
            {# -- metadata fiscal_year_end is MMDD format (e.g. '1231') -- #}
            left(fm.metadata_fiscal_year_end, 2)
        ) as fye_month
    from filing_metadata fm
    left join dei_fields dei
        on fm.accession_number = dei.accession_number
    {% if is_incremental() %}
    where fm.cik in (select cik from incremental_ciks)
    {% endif %}
),

dei_fye_per_filing as (
    select * from dei_fye_raw where fye_month is not null
),

{# -- Detect FYE regime changes per company.
     Groups consecutive filings with the same fye_month into regimes.
     Computes the fiscal year range each regime covers.
     Adjacent months (diff <= 1, including 12↔01 wrap) are treated as
     the same regime to handle 52/53-week filers whose FYE straddles
     a month boundary (e.g. TRMB: --12-31 vs --01-03). -- #}
fye_regime_boundaries as (
    select
        *,
        case
            when lag(fye_month) over (partition by cik order by filing_date) is null
            then 1
            {# -- Adjacent months (diff=1) or 12↔01 wrap (diff=11) → same regime -- #}
            when abs(try_cast(fye_month as integer)
                     - try_cast(lag(fye_month) over (partition by cik order by filing_date) as integer)) <= 1
                or abs(try_cast(fye_month as integer)
                       - try_cast(lag(fye_month) over (partition by cik order by filing_date) as integer)) >= 11
            then 0
            else 1
        end as is_regime_start
    from dei_fye_per_filing
),

fye_regime_numbered as (
    select
        *,
        sum(is_regime_start) over (
            partition by cik order by filing_date
            rows unbounded preceding
        ) as regime_id
    from fye_regime_boundaries
),

{# -- First pass: compute canonical fye_month per regime using MODE
     to stabilize 52/53-week oscillation (e.g. TRMB: '12' vs '01').
     mode() is non-deterministic on ties, but the day-rounding
     normalization above (day <= 7 → previous month) collapses
     adjacent-month oscillation before it reaches this point. -- #}
fye_regimes_canonical as (
    select
        cik,
        regime_id,
        max_by(ticker, extraction_timestamp) as ticker,
        mode(fye_month) as fye_month,
        max(extraction_timestamp) as ingested_at
    from fye_regime_numbered
    group by cik, regime_id
),

{# -- Second pass: compute fiscal year range using the canonical fye_month -- #}
fye_regimes as (
    select
        r.cik,
        r.ticker,
        r.fye_month,
        {# -- Fiscal year from report_date: if report month > fye_month,
              the filing belongs to the next fiscal year.
              Pad back 3 years (covers comparative BS 2yr + IS 3yr)
              and forward 1 year (covers upcoming quarters before filed). -- #}
        min(
            case
                when month(n.report_date) > try_cast(r.fye_month as integer)
                then year(n.report_date) + 1
                else year(n.report_date)
            end
        ) - 3 as first_fiscal_year,
        max(
            case
                when month(n.report_date) > try_cast(r.fye_month as integer)
                then year(n.report_date) + 1
                else year(n.report_date)
            end
        ) + 1 as last_fiscal_year,
        r.ingested_at
    from fye_regimes_canonical r
    inner join fye_regime_numbered n
        on r.cik = n.cik and r.regime_id = n.regime_id
    group by r.cik, r.ticker, r.fye_month, r.ingested_at
),

{# -- Generate fiscal year sequence per regime -- #}
year_spine as (
    select row_number() over (order by seq4()) as n
    from table(generator(rowcount => 100))
),

regime_years as (
    select
        r.cik,
        r.ticker,
        r.fye_month,
        r.first_fiscal_year + y.n - 1 as fiscal_year,
        r.ingested_at
    from fye_regimes r
    inner join year_spine y
        on y.n <= (r.last_fiscal_year - r.first_fiscal_year + 1)
),

{# -- Period spine: 7 periods per fiscal year -- #}
period_spine as (
    select column1 as fiscal_period, column2 as quarter_number, column3 as period_months
    from values
        ('FY',   null, 12),
        ('Q1',   1,    3),
        ('Q2',   2,    3),
        ('Q3',   3,    3),
        ('Q4',   4,    3),
        ('YTD_Q2', null, 6),
        ('YTD_Q3', null, 9)
),

{# -- Compute fy_start_date once per regime-year: 1st of (fye_month + 1).
     For fye_month=12 that's Jan of fiscal_year; otherwise Jan of fiscal_year-1
     offset to the correct month. Referenced by calendar_expansion below. -- #}
regime_years_dated as (
    select
        ry.*,
        date_from_parts(
            case when try_cast(ry.fye_month as integer) = 12
                then ry.fiscal_year
                else ry.fiscal_year - 1
            end,
            mod(try_cast(ry.fye_month as integer), 12) + 1,
            1
        ) as fy_start_date
    from regime_years ry
),

calendar_expansion as (
    select
        rd.cik,
        rd.ticker,
        rd.fiscal_year,
        ps.fiscal_period,
        ps.quarter_number as fiscal_quarter_number,
        rd.fye_month as fiscal_year_end,
        ps.period_months,

        {# -- Period start date -- #}
        case
            when ps.fiscal_period in ('FY', 'YTD_Q2', 'YTD_Q3') then
                rd.fy_start_date
            when ps.fiscal_period in ('Q1', 'Q2', 'Q3', 'Q4') then
                dateadd('month', (ps.quarter_number - 1) * 3, rd.fy_start_date)
        end as period_start_date,

        {# -- Period end date (last day of the ending month) -- #}
        case
            when ps.fiscal_period = 'FY' then
                last_day(dateadd('month', 11, rd.fy_start_date))
            when ps.fiscal_period in ('Q1', 'Q2', 'Q3', 'Q4') then
                last_day(dateadd('month', ps.quarter_number * 3 - 1, rd.fy_start_date))
            when ps.fiscal_period = 'YTD_Q2' then
                last_day(dateadd('month', 5, rd.fy_start_date))
            when ps.fiscal_period = 'YTD_Q3' then
                last_day(dateadd('month', 8, rd.fy_start_date))
        end as period_end_date,

        rd.ingested_at

    from regime_years_dated rd
    cross join period_spine ps
),

{# -- Step 1: Match each DEI end date to a dim row by date proximity.
     Only match FY, Q1, Q2, Q3 — Q4/YTD derive from those.
     QUALIFY picks closest synthetic end when multiple candidates exist
     (e.g. near a regime boundary). 15-day window is generous for
     52/53-week variance (~7 days max) but tight enough to never
     false-match (next same-period end is ~365 days away). -- #}
dim_matched_ends as (
    select
        ce.cik,
        ce.fiscal_year,
        ce.fiscal_year_end,
        ce.fiscal_period,
        ded.actual_end_date
    from calendar_expansion ce
    inner join dei_end_dates ded
        on ce.cik = ded.cik
        and ce.fiscal_period = ded.fiscal_period
        and abs(datediff('day', ded.actual_end_date, ce.period_end_date)) <= 15
    where ce.fiscal_period in ('FY', 'Q1', 'Q2', 'Q3')
    qualify row_number() over (
        partition by ce.cik, ce.fiscal_year, ce.fiscal_period, ce.fiscal_year_end
        order by abs(datediff('day', ded.actual_end_date, ce.period_end_date))
    ) = 1
),

{# -- Step 2: Pivot actual end dates within dim's fiscal_year.
     One row per (cik, fiscal_year, fiscal_year_end) with up to 4 end dates. -- #}
dim_fy_actual_ends as (
    select
        cik,
        fiscal_year,
        fiscal_year_end,
        max(case when fiscal_period = 'Q1' then actual_end_date end) as q1_end,
        max(case when fiscal_period = 'Q2' then actual_end_date end) as q2_end,
        max(case when fiscal_period = 'Q3' then actual_end_date end) as q3_end,
        max(case when fiscal_period = 'FY' then actual_end_date end) as fy_end
    from dim_matched_ends
    group by cik, fiscal_year, fiscal_year_end
),

{# -- Step 3: Chain start dates from consecutive FY end dates.
     LAG operates within the dim's own fiscal_year ordering,
     partitioned by fiscal_year_end to separate regimes. -- #}
dim_fy_chained as (
    select
        f.*,
        lag(fy_end) over (
            partition by cik, fiscal_year_end order by fiscal_year
        ) as prior_fy_end
    from dim_fy_actual_ends f
),

{# -- Step 4: Expand to 7 period rows with actual start/end dates.
     Chaining in dim space guarantees start < end — no convention
     mismatch possible. Periods with missing chain links fall back
     to synthetic via the COALESCE in the final SELECT. -- #}
actual_period_dates as (
    select cik, fiscal_year, fiscal_year_end, 'FY' as fiscal_period,
        dateadd('day', 1, prior_fy_end) as actual_start, fy_end as actual_end
    from dim_fy_chained where prior_fy_end is not null and fy_end is not null
    union all
    select cik, fiscal_year, fiscal_year_end, 'Q1',
        dateadd('day', 1, prior_fy_end), q1_end
    from dim_fy_chained where prior_fy_end is not null and q1_end is not null
    union all
    select cik, fiscal_year, fiscal_year_end, 'Q2',
        dateadd('day', 1, q1_end), q2_end
    from dim_fy_chained where q1_end is not null and q2_end is not null
    union all
    select cik, fiscal_year, fiscal_year_end, 'Q3',
        dateadd('day', 1, q2_end), q3_end
    from dim_fy_chained where q2_end is not null and q3_end is not null
    union all
    select cik, fiscal_year, fiscal_year_end, 'Q4',
        dateadd('day', 1, q3_end), fy_end
    from dim_fy_chained where q3_end is not null and fy_end is not null
    union all
    select cik, fiscal_year, fiscal_year_end, 'YTD_Q2',
        dateadd('day', 1, prior_fy_end), q2_end
    from dim_fy_chained where prior_fy_end is not null and q2_end is not null
    union all
    select cik, fiscal_year, fiscal_year_end, 'YTD_Q3',
        dateadd('day', 1, prior_fy_end), q3_end
    from dim_fy_chained where prior_fy_end is not null and q3_end is not null
)

select
    ce.cik,
    ce.ticker,
    ce.fiscal_year,
    ce.fiscal_period,
    ce.fiscal_quarter_number,
    ce.fiscal_year_end,
    coalesce(ap.actual_start, ce.period_start_date) as period_start_date,
    coalesce(ap.actual_end,   ce.period_end_date)   as period_end_date,
    ce.period_months,
    case when ap.actual_end is not null then 'actual' else 'synthetic' end as dates_source,
    ce.ingested_at
from calendar_expansion ce
left join actual_period_dates ap
    on ce.cik = ap.cik
    and ce.fiscal_year = ap.fiscal_year
    and ce.fiscal_period = ap.fiscal_period
    and ce.fiscal_year_end = ap.fiscal_year_end
{# -- Two non-adjacent regimes can produce the same canonical fye_month
     (via mode()) with overlapping fiscal_year ranges, generating duplicate
     unique_key rows. Observed for CSGP (CIK 0001057352): three 2021 10-Qs
     misreported dei:CurrentFiscalYearEndDate as the period_end_date
     (--03-31, --06-30, --09-30) instead of --12-31, splitting one '12'
     regime into five (12 → 03 → 06 → 09 → 12), where the bookend regimes
     both canonicalize to '12' and overlap on FY 2018-2022.
     Most-recent regime wins (latest ingested_at). -- #}
qualify row_number() over (
    partition by ce.cik, ce.fiscal_year, ce.fiscal_period, ce.fiscal_year_end
    order by ce.ingested_at desc
) = 1
