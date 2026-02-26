{{ config(materialized="table", snowflake_warehouse="CANTON") }}

with
    flattened as (
        select
            extraction_date
            , a.value:round_date::date as date
            , a.value:txn_count::number as txns
            , row_number() over (partition by a.value:round_date::date order by extraction_date desc) as rn
        from
            {{ source("PROD_LANDING", "raw_canton_transaction_count") }}
            , lateral flatten(input => parse_json(source_json):data) a
    )
select date, txns
from flattened
where rn = 1 and date is not null
