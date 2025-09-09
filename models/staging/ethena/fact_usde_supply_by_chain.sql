{{config(materialized="table", snowflake_warehouse="ETHENA")}}

WITH 
    max_extraction as (
        select max(extraction_date) as max_date
        from {{ source("PROD_LANDING", "raw_ethena_usde_supply_by_chain_dune") }}
    )
SELECT 
    LEFT(f.value:day::string, 10)::date as date,
    f.value:chain::string as chain,
    f.value:supply::float as supply,
    f.value:total_supply::float as total_supply
from {{ source("PROD_LANDING", "raw_ethena_usde_supply_by_chain_dune") }}, lateral flatten(input => source_json) as f
where extraction_date = (select max_date from max_extraction)