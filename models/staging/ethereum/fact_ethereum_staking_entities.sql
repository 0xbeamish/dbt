{{
    config(
        materialized="table",
        snowflake_warehouse="ETHEREUM",
    )
}}

with raw_data as (
    select
        source_json
        , extraction_date
    from {{ source("PROD_LANDING", "raw_ethereum_staking_entities") }}
    where extraction_date = (
        select max(extraction_date)
        from {{ source("PROD_LANDING", "raw_ethereum_staking_entities") }}
    )
),

flattened as (
    select
        lower(f.value:depositor_address::string) as depositor_address
        , f.value:entity::string as entity
        , raw_data.extraction_date
    from raw_data,
    lateral flatten(input => try_parse_json(raw_data.source_json)) f
),

deduplicated as (
    select
        depositor_address
        , entity
        , extraction_date
    from flattened
    where depositor_address is not null
    qualify row_number() over (
        partition by depositor_address
        order by extraction_date desc
    ) = 1
)

select
    depositor_address
    , entity
from deduplicated
