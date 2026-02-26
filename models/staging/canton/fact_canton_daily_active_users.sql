{{ config(materialized="table", snowflake_warehouse="CANTON") }}

with
    flattened as (
        select
            extraction_date
            , a.value:round_date::date as date
            , a.value:daily_active_users::number as dau
            , row_number() over (partition by a.value:round_date::date order by extraction_date desc) as rn
        from
            {{ source("PROD_LANDING", "raw_canton_daily_active_users") }}
            , lateral flatten(input => parse_json(source_json):data) a
    )
select date, dau
from flattened
where rn = 1 and date is not null
