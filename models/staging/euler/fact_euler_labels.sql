{{ config(snowflake_warehouse=var('snowflake_warehouse', default='EULER'), materialized="table") }}

select 
    f.value:name::string as vault_name
    , f.value:vault_address::string as vault_address
    , 'EULER' as application
from {{ source("PROD_LANDING", "raw_euler_labels") }},
lateral flatten(input => parse_json(source_json)) f
qualify row_number() over (partition by vault_address order by extraction_date desc) = 1