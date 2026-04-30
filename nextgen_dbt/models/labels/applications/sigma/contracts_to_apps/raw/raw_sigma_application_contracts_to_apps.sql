{{ config(
    alias="sigma_application_contracts_to_apps",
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
        app::varchar as app,
        chain::varchar as chain,
        md5(concat_ws('|',
            coalesce(address, ''),
            coalesce(name, ''),
            coalesce(app, ''),
            coalesce(chain, '')
        )) as row_hash,
        current_timestamp::timestamp_ntz as ingested_at
    from {{ source("SIGMA", "sigma_contracts_to_apps") }}
)

{# Sigma source has no timestamp column, so the NOT EXISTS subquery full-scans the
   target table. Acceptable: source is ~2K rows, target stays small. #}
select * from source
{{ capture_upstream_changes('row_hash') }}
