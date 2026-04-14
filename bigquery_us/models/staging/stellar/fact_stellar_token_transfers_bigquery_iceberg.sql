{{
    config(
        materialized='incremental',
        catalog_name='artemis-biglake-us-iceberg-catalog',
        cluster_by='closed_at',
        tags=['stellar'],
        incremental_strategy='merge',
        unique_key='unique_key',
        post_hook="{{ export_iceberg_metadata() }}"
    )
}}

{% set max_closed_at = get_max_timestamp(this, 'closed_at') %}

select
    transaction_hash
    , transaction_id
    , operation_id
    , contract_id
    , closed_at
    , ledger_sequence
    , `to` as to_address
    , `from` as from_address
    , token_transfers.asset
    , token_transfers.asset_type
    , token_transfers.asset_code
    , token_transfers.asset_issuer
    , amount_raw
    , amount as amount_native
    , event_topic
    , event_type
    , is_soroban
    , TO_HEX(SHA256(unique_key)) as unique_key
from {{ source("STELLAR_TOKEN_TRANSFERS", "token_transfers") }} token_transfers
inner join {{ ref("stellar_token_contract_seed")}} token_contracts
    on lower(token_transfers.asset_code) = lower(token_contracts.asset_code)
    and lower(token_transfers.asset_issuer) = lower(token_contracts.asset_issuer)
{% if is_incremental() %}
where closed_at >= date_sub(timestamp('{{ max_closed_at }}'), interval 3 day)
{% endif %}
