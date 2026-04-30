{{ config(materialized="table", snowflake_warehouse='TRON') }}

-- SEI Flipside sources deprecated - migrated to Dune
-- This model preserves existing labels from the prod table
-- No new data will be added since Flipside is no longer available

select
    address,
    chain,
    name,
    namespace,
    category,
    sub_category,
    last_updated
from pc_dbt_db.prod.dim_flipside_sei_contracts
where address is not null
