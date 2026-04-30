{{ config(materialized="table", snowflake_warehouse='EQUITIES_XS') }}
with
    data as (
        select 
            company_name
            , file_name
            , fiscal_quarter
            , fiscal_year
            , metric
            , metric_full_name
            , value
            , period
            , period_end
            , ticker
            , url
            , press_release
            , presentation
        from {{ source("DLT_LANDING", "raw_publiccomps_equities") }}
    )
select 
    concat(
        coalesce(cast(ticker as string), '_this_is_null_'),
        '|',
        coalesce(cast(fiscal_year as string), '_this_is_null_'),
        '|',
        coalesce(cast(fiscal_quarter as string), '_this_is_null_'),
        '|',
        coalesce(cast(metric as string), '_this_is_null_')
    ) as unique_id,
    * 
from data