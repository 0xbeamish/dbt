{% set lookback_days = get_lookback_days() %}

-- Append-only audit log of PROD_LANDING_DUNE.raw_dune_contracts.
-- Source rows are content-hashed; identical re-extractions are deduped via
-- NOT EXISTS, but any genuine content change (e.g., Dune reclassifies an
-- address from uniswap_v2 to uniswap_v3) is preserved as a new row with a
-- fresh ingested_at. BRONZE handles dedup to the latest version per address.
{{ config(
    alias="dune_application",
    materialized="incremental",
    incremental_strategy="append",
    pre_hook=[dynamic_warehouse_prehook('NEXTGEN_EVM_LARGE', 'NEXTGEN_EVM_2XL')],
    post_hook=["{{ set_clustering_key(['source_row_hash']) }}"],
    database="RAW",
    schema="PROVIDER_LABELS",
    group="address_label_sources",
    snowflake_warehouse='LABELING'
) }}

with source as (
    select
        source_json:address::varchar as address,
        source_json:namespace::varchar as namespace,
        source_json:name::varchar as name,
        source_json:chain::varchar as chain,
        extraction_date::timestamp_ntz as extraction_date,
        source_url::varchar as source_url,
        md5(concat_ws('|',
            coalesce(source_json:address::varchar, ''),
            coalesce(source_json:namespace::varchar, ''),
            coalesce(source_json:name::varchar, ''),
            coalesce(source_json:chain::varchar, ''),
            coalesce(source_url::varchar, '')
        )) as source_row_hash,
        current_timestamp::timestamp_ntz as ingested_at,
        current_timestamp::timestamp_ntz as updated_at
    from {{ source("PROD_LANDING_DUNE", "raw_dune_contracts") }}
    where {{ build_date_cte_filter(
        date_column='extraction_date',
        lookback_days=lookback_days
    ) }}
)

select * from source
{{ capture_upstream_changes('source_row_hash') }}
