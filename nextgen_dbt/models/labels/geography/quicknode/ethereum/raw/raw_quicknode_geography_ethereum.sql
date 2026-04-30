{% set lookback_days = get_lookback_days() %}

-- Append-only audit log of PROD_LANDING_QUICKNODE.raw_quicknode_ethereum_geo_mapping.
-- Source rows are content-hashed; identical re-loads are deduped via NOT EXISTS,
-- but any genuine content change (e.g., a signer's geo_country flips) is preserved
-- as a new row with a fresh ingested_at. BRONZE handles dedup to the latest version.
{{ config(
    alias="quicknode_geography_ethereum",
    materialized="incremental",
    incremental_strategy="append",
    pre_hook=[dynamic_warehouse_prehook('NEXTGEN_EVM_LARGE', 'NEXTGEN_EVM_2XL')],
    database="RAW",
    schema="PROVIDER_LABELS",
    group="address_label_sources",
    snowflake_warehouse='QUICKNODE'
) }}

with source as (
    select
        signer1::varchar as signer1,
        signer2::varchar as signer2,
        signer3::varchar as signer3,
        chain::varchar as chain,
        network::varchar as network,
        stablecoin::varchar as stablecoin,
        geo_country::varchar as geo_country,
        geo_region::varchar as geo_region,
        isp_name::varchar as isp_name,
        last_loaded_timestamp::timestamp_ntz as last_loaded_timestamp,
        md5(concat_ws('|',
            coalesce(signer1, ''),
            coalesce(signer2, ''),
            coalesce(signer3, ''),
            coalesce(chain, ''),
            coalesce(network, ''),
            coalesce(stablecoin, ''),
            coalesce(geo_country, ''),
            coalesce(geo_region, ''),
            coalesce(isp_name, '')
        )) as source_row_hash,
        current_timestamp::timestamp_ntz as ingested_at,
        current_timestamp::timestamp_ntz as updated_at
    from {{ source("PROD_LANDING_QUICKNODE", "raw_quicknode_ethereum_geo_mapping") }}
    where {{ build_date_cte_filter(
        date_column='last_loaded_timestamp',
        lookback_days=lookback_days
    ) }}
)

select * from source
{{ capture_upstream_changes('source_row_hash') }}
