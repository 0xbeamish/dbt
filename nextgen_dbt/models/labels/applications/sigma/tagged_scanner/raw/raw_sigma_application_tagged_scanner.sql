{{ config(
    alias="sigma_application_tagged_scanner",
    materialized="incremental",
    incremental_strategy="append",
    pre_hook=[dynamic_warehouse_prehook('NEXTGEN_EVM_LARGE', 'NEXTGEN_EVM_2XL')],
    database="RAW",
    schema="PROVIDER_LABELS",
    group="address_label_sources",
    snowflake_warehouse='LABELING'
) }}

with source as (
    select
        address::varchar as address,
        name::varchar as name,
        namespace::varchar as namespace,
        chain::varchar as chain,
        new_namespace::varchar as new_namespace,
        md5(concat_ws('|',
            coalesce(address, ''),
            coalesce(name, ''),
            coalesce(namespace, ''),
            coalesce(chain, ''),
            coalesce(new_namespace, '')
        )) as row_hash,
        current_timestamp::timestamp_ntz as ingested_at
    from {{ source("SIGMA", "sigma_tagged_scanner_contracts") }}
)

{# Sigma source has no timestamp column, so the NOT EXISTS subquery full-scans the
   target table. Acceptable: source is ~3K rows, target stays small. #}
select * from source
{{ capture_upstream_changes('row_hash') }}
