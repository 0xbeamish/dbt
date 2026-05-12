{{
    config(
        materialized="table",
        cluster_by=["cik", "estimate_date"],
        database="SILVER",
        schema="CAPIQ",
        snowflake_warehouse="EQUITIES_XL",
        tags=["nextgen_equities_weekly"],
        group="nextgen_equities_weekly"
    )
}}

/*
    SILVER layer: S&P Global Capital IQ Consensus Estimates

    This model extracts and transforms consensus estimate data into a pivoted,
    standardized schema for downstream consumption.

    Transformations:
    - Join source tables (CIQESTIMATECONSENSUS, CIQESTIMATEPERIOD, CIQESTIMATENUMERICDATA)
    - Enrich with reference data (company, data item, period type, currency, scale)
    - Extract base metric name and statistic type from data item names
    - Pivot from long format (one row per stat) to wide format (mean, median, high, low per row)
    - Add computed fields (days_to_report, is_final)
    - Filter to primary trading item and annual/quarterly periods

    Source: spglobal_trial.xpressfeed
*/

with source_data as (
    select
        -- Consensus link
        ec.estimateconsensusid as estimate_consensus_id,
        ec.estimateperiodid as estimate_period_id,
        ec.tradingitemid as trading_item_id,
        ec.accountingstandardid as accounting_standard_id,
        ec.primaryparentconsolflag as is_primary_parent_consol,

        -- Period info
        ep.companyid as company_id,
        ep.periodtypeid as period_type_id,
        ep.fiscalyear as fiscal_year,
        ep.fiscalquarter as fiscal_quarter,
        ep.periodenddate as period_end_date,
        ep.advancedate as advance_date,

        -- Numeric data
        en.dataitemid as data_item_id,
        en.dataitemvalue as data_item_value,
        en.effectivedate as effective_date,
        en.todate as to_date,
        en.currencyid as currency_id,
        en.estimatescaleid as estimate_scale_id

    from {{ source('SPGLOBAL_XPRESSFEED', 'CIQESTIMATECONSENSUS') }} ec

    inner join {{ source('SPGLOBAL_XPRESSFEED', 'CIQESTIMATEPERIOD') }} ep
        on ec.estimateperiodid = ep.estimateperiodid

    inner join {{ source('SPGLOBAL_XPRESSFEED', 'CIQESTIMATENUMERICDATA') }} en
        on ec.estimateconsensusid = en.estimateconsensusid

    inner join {{ source('SPGLOBAL_XPRESSFEED', 'CIQTRADINGITEM') }} ti
        on ec.tradingitemid = ti.tradingitemid

    inner join {{ source('SPGLOBAL_XPRESSFEED', 'CIQSECURITY') }} s
        on ti.securityid = s.securityid

    where ti.primaryflag = 1  -- Primary trading item only
      and ec.primaryparentconsolflag = 1  -- Primary parent consolidated
      and ep.periodtypeid in (1, 2, 8)  -- Annual, Quarterly, and Non-Periodic (target price)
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
        periodtypename
    from {{ source('SPGLOBAL_XPRESSFEED', 'CIQESTIMATEPERIODTYPE') }}
),

-- Scale types
scale_types as (
    select
        estimatescaleid,
        estimatescalename
    from {{ source('SPGLOBAL_XPRESSFEED', 'CIQESTIMATESCALETYPE') }}
),

-- Currencies
currencies as (
    select
        currencyid,
        isocode,
        currencyname
    from {{ source('SPGLOBAL_XPRESSFEED', 'REFCURRENCY') }}
),

-- Enrich and extract metric/statistic types
enriched as (
    select
        s.*,
        c.companyname as company_name,
        try_cast(c.cik as integer) as cik,
        di.dataitemname as data_item_name,
        pt.periodtypename as period_type_name,
        cur.isocode as currency,
        st.estimatescalename as scale_name,

        -- Extract base metric name from data item name
        case
            when di.dataitemname like 'Revenue %' then 'REVENUE'
            when di.dataitemname like 'EPS (GAAP) %' then 'EPS_GAAP'
            when di.dataitemname like 'EPS Normalized %' then 'EPS_NORMALIZED'
            when di.dataitemname like 'EBITDA %' then 'EBITDA'
            when di.dataitemname like 'EBIT %' then 'EBIT'
            when di.dataitemname like 'Net Income (GAAP) %' then 'NET_INCOME_GAAP'
            when di.dataitemname like 'Net Income Normalized %' then 'NET_INCOME_NORMALIZED'
            when di.dataitemname like 'EBT (GAAP) %' then 'EBT_GAAP'
            when di.dataitemname like 'EBT Normalized %' then 'EBT_NORMALIZED'
            when di.dataitemname like 'Gross Profit %' then 'GROSS_PROFIT'
            when di.dataitemname like 'Operating Income %' then 'OPERATING_INCOME'
            when di.dataitemname like 'Free Cash Flow %' then 'FREE_CASH_FLOW'
            when di.dataitemname like 'Cash Flow Operations %' then 'CFO'
            when di.dataitemname like 'Capital Expenditure %' then 'CAPEX'
            when di.dataitemname like 'DPS %' then 'DPS'
            when di.dataitemname like 'Book Value Per Share %' then 'BVPS'
            when di.dataitemname like 'Target Price %' then 'TARGET_PRICE'
            else regexp_replace(
                split_part(di.dataitemname, ' Consensus', 1),
                ' - # of Estimates| - Standard Deviation',
                ''
            )
        end as base_metric_name,

        -- Extract statistic type from data item name
        case
            when di.dataitemname like '% Consensus Mean' then 'MEAN'
            when di.dataitemname like '% Consensus Median' then 'MEDIAN'
            when di.dataitemname like '% Consensus High' then 'HIGH'
            when di.dataitemname like '% Consensus Low' then 'LOW'
            when di.dataitemname like '% - # of Estimates%' then 'NUM_ESTIMATES'
            when di.dataitemname like '% - Standard Deviation%' then 'STD_DEV'
            else 'OTHER'
        end as statistic_type,

        -- Convert scale to log10 format
        case st.estimatescalename
            when 'Millions' then -6
            when 'Billions' then -9
            when 'Thousands' then -3
            when 'Absolute' then 0
            when 'Percentage' then 0
            else 0
        end as scale

    from source_data s
    left join companies c on s.company_id = c.companyid
    left join data_items di on s.data_item_id = di.dataitemid
    left join period_types pt on s.period_type_id = pt.periodtypeid
    left join scale_types st on s.estimate_scale_id = st.estimatescaleid
    left join currencies cur on s.currency_id = cur.currencyid
),

-- Pivot to wide format
-- NOTE: currency and scale use conditional aggregation from the MEAN row because
-- # of Estimates rows have NULL currency and different scale (Absolute),
-- which would create separate groups and leave num_analysts always NULL.
pivoted as (
    select
        -- Group by keys
        estimate_consensus_id,
        company_id,
        company_name,
        cik,
        base_metric_name,
        period_type_id,
        period_type_name,
        fiscal_year,
        fiscal_quarter,
        date(period_end_date) as period_end_date,
        date(advance_date) as report_date,
        date(effective_date) as estimate_date,
        date(to_date) as estimate_end_date,
        case when to_date > current_timestamp() then true else false end as is_current,

        -- Currency/scale from MEAN row (# of Estimates has NULL currency and Absolute scale)
        max(case when statistic_type = 'MEAN' then currency end) as currency,
        max(case when statistic_type = 'MEAN' then scale end) as scale,

        -- Pivoted values
        max(case when statistic_type = 'MEAN' then data_item_value end) as value_mean,
        max(case when statistic_type = 'MEDIAN' then data_item_value end) as value_median,
        max(case when statistic_type = 'HIGH' then data_item_value end) as value_high,
        max(case when statistic_type = 'LOW' then data_item_value end) as value_low,
        max(case when statistic_type = 'NUM_ESTIMATES' then data_item_value end) as num_analysts,
        max(case when statistic_type = 'STD_DEV' then data_item_value end) as std_dev

    from enriched
    where statistic_type in ('MEAN', 'MEDIAN', 'HIGH', 'LOW', 'NUM_ESTIMATES', 'STD_DEV')
      and cik is not null  -- Only companies with CIK (SEC filers)
    group by
        estimate_consensus_id,
        company_id,
        company_name,
        cik,
        base_metric_name,
        period_type_id,
        period_type_name,
        fiscal_year,
        fiscal_quarter,
        date(period_end_date),
        date(advance_date),
        date(effective_date),
        date(to_date),
        case when to_date > current_timestamp() then true else false end
),

-- Add computed fields and identify final estimates
with_computed as (
    select
        *,

        -- Unique ID
        md5(concat_ws('|',
            cast(cik as varchar),
            base_metric_name,
            cast(fiscal_year as varchar),
            cast(fiscal_quarter as varchar),
            period_type_name,
            cast(estimate_date as varchar)
        )) as unique_id,

        -- Days to report (negative means estimate is before report)
        case
            when report_date is not null
            then datediff(day, estimate_date, report_date)
            else null
        end as days_to_report,

        -- Fiscal period formatted
        case
            when period_type_name = 'Annual' then 'FY'
            when period_type_name = 'Quarterly' then 'Q' || cast(fiscal_quarter as varchar)
            when period_type_name = 'Non-Periodic' then 'NP'
            else period_type_name
        end as fiscal_period,

        -- Period type for filtering
        case
            when period_type_name = 'Annual' then 'ANNUAL'
            when period_type_name = 'Quarterly' then 'QUARTERLY'
            when period_type_name = 'Non-Periodic' then 'NON_PERIODIC'
            else 'OTHER'
        end as period_type,

        -- Is this the last estimate before the report date?
        case
            when report_date is not null
                 and estimate_date <= report_date
                 and row_number() over (
                     partition by cik, base_metric_name, fiscal_year, fiscal_quarter, period_type_name
                     order by estimate_date desc
                 ) = 1
            then true
            else false
        end as is_final

    from pivoted
    where value_mean is not null  -- Must have at least mean
)

select
    -- Primary Keys
    unique_id,
    cik,

    -- Time (The Target)
    fiscal_year,
    fiscal_period,

    -- Time (The Snapshot)
    estimate_date,
    days_to_report,

    -- The Metric
    base_metric_name as metric_standardized,
    currency,
    scale,

    -- The Values
    value_mean,
    value_median,
    value_high,
    value_low,
    round(num_analysts)::integer as num_analysts,
    std_dev,

    -- Metadata
    period_type,
    'spglobal_capiq' as data_source,
    is_final,

    -- Additional context
    company_id as spglobal_company_id,
    period_end_date,
    report_date,
    estimate_end_date,
    is_current,
    estimate_consensus_id,

    -- Metadata
    current_timestamp() as ingested_at,
    current_timestamp() as updated_at

from with_computed
