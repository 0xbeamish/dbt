{{
    config(
        materialized="table",
        snowflake_warehouse="LISTA"
    )
}}

-- Extracts Lista CDP Vault addresses from raw API response
-- Must conform to dim_global_labeled_addresses required columns:
-- address, name, artemis_application_id, chain, is_token, is_fungible, type, last_updated

with raw_data as (
    select
        SOURCE_JSON,
        EXTRACTION_DATE
    from {{ source('PROD_LANDING', 'RAW_LISTA_CDP_VAULT_LIST') }}
),

-- Flatten the data array which contains pairs of addresses
flattened_pairs as (
    select
        f.value as address_pair,
        r.EXTRACTION_DATE
    from raw_data r,
    lateral flatten(input => r.SOURCE_JSON:data) f
),

-- Extract both addresses from each pair
all_addresses as (
    -- First address in the pair
    select
        f.value::string as address,
        fp.EXTRACTION_DATE
    from flattened_pairs fp,
    lateral flatten(input => fp.address_pair) f

    union all

    -- Deduplicate is handled at the dim_global_labeled_addresses level
    select
        f.value::string as address,
        fp.EXTRACTION_DATE
    from flattened_pairs fp,
    lateral flatten(input => fp.address_pair) f
)

select distinct
    lower(address) as address,
    'Lista CDP Vault' as name,
    'listadao' as artemis_application_id,
    'bsc' as chain,
    null as is_token,
    null as is_fungible,
    'pool' as type,
    max(EXTRACTION_DATE) over () as last_updated
from all_addresses
where address is not null
  and address != '0x0000000000000000000000000000000000000000'
