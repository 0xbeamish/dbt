{{ config(materialized="table", snowflake_warehouse="QUICKNODE") }}
with
    seeds as (
        select *
        from {{ source("PROD_LANDING", "raw_quicknode_ethereum_geo_mapping") }}
    )
select
    lower(signer1) as address,
    replace(lower(geo_country), ' ', '_') as country,
    replace(lower(geo_region), ' ', '_') as city,
    *
from seeds
where country <> 'unknown' and stablecoin <> 'TEST' and country <> 'antarctica'
