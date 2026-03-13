{{
    config(
        materialized="incremental",
        incremental_strategy="merge",
        unique_key=["date", "from_address"],
        cluster_by=["date"],
        snowflake_warehouse="ANALYTICS_MED",
    )
}}

select distinct
    block_timestamp::date as date,
    value:scriptPubKey:address::string as from_address
from {{ source('BITCOIN_FLIPSIDE', 'fact_transactions') }},
lateral flatten(input => outputs)
where value:scriptPubKey:address::string is not null
{% if is_incremental() %}
    and block_timestamp::date > (select dateadd('day', -1, max(date)) from {{ this }})
{% endif %}
