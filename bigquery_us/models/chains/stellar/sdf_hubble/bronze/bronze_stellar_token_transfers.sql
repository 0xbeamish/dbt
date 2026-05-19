{#
    BRONZE: reads raw_stellar_token_transfers (view → hubble-261722.sdf_marts.token_transfers).
    Source partition: closed_at TIMESTAMP DAY (8 TB total).
    3-day filter on closed_at scans ~5.59 GB (verified via dry-run).

    Key transformations:
      - cast amount_raw (STRING) to NUMERIC for precise math
      - synthesize contract_address: 'native' for XLM; asset_code-asset_issuer
        for classic credit assets; contract_id for Soroban SAC (where asset
        is the SAC, populated for both classic + Soroban as the asset's SAC)
      - classify from_address / to_address prefixes into address_type columns
        per Stellar StrKey version bytes (SEP-23):
        https://github.com/stellar/stellar-protocol/blob/master/ecosystem/sep-0023.md
        G=STRKEY_PUBKEY (account), C=STRKEY_CONTRACT (Soroban),
        L=STRKEY_LIQUIDITY_POOL, M=STRKEY_MUXED, B=STRKEY_CLAIMABLE_BALANCE.
        T/X (pre-auth tx hash, hash-x signer) fall through to 'unclassified'.
      - propagate is_soroban from SDF's discriminator
#}

{% set lookback_days = get_lookback_days() %}
{% set bootstrap_days = var('bootstrap_days', 7) %}
{% set max_anchor = get_max_timestamp(this, 'closed_at_date', partition_filter_lookback_days=90) %}

{# unique_key is documentation-only — dbt-bigquery insert_overwrite replaces
   whole partitions and never consults the key. #}
{{ config(
    materialized="incremental",
    incremental_strategy="insert_overwrite",
    partition_by={"field": "closed_at_date", "data_type": "date"},
    cluster_by=["contract_address"],
    unique_key="unique_key",
    require_partition_filter=true,
    maximum_bytes_billed=21474836480
) }}

with src as (
    select
        {# Source unique_key is BYTES (per SDF Hubble's XDR-derived schema); we
           apply TO_HEX(SHA256(...)) at Bronze to convert to a deterministic STRING,
           mirroring the legacy fact_stellar_token_transfers_bigquery_iceberg.sql
           treatment so downstream consumers see the same value. #}
        to_hex(sha256(unique_key)) as unique_key,
        transaction_hash,
        transaction_id,
        operation_id,
        contract_id,
        closed_at,
        date(closed_at) as closed_at_date,
        ledger_sequence,
        from_address,
        to_address,
        to_muxed,
        to_muxed_id,
        asset,
        asset_type,
        asset_code,
        asset_issuer,
        amount_raw,
        amount,
        event_topic,
        event_type,
        is_soroban,
        current_timestamp() as ingested_at
    from {{ ref("raw_stellar_token_transfers") }}
    {% if max_anchor and is_incremental() %}
    where closed_at >= timestamp_sub(timestamp(date '{{ max_anchor }}'), interval {{ lookback_days }} day)
    {% else %}
    where closed_at >= timestamp_sub(current_timestamp(), interval {{ bootstrap_days }} day)
    {% endif %}
),
classified as (
    select
        unique_key,
        transaction_hash,
        transaction_id,
        operation_id,
        closed_at,
        closed_at_date,
        ledger_sequence,

        from_address,
        to_address,
        to_muxed,
        to_muxed_id,

        -- Stellar StrKey version-byte classification per SEP-23
        -- (https://github.com/stellar/stellar-protocol/blob/master/ecosystem/sep-0023.md).
        -- T (pre-auth tx hash) + X (hash-x signer) fall through to 'unclassified' —
        -- both are legitimate StrKey types but rare as origin/destination on token transfers.
        case substr(from_address, 1, 1)
            when 'G' then 'account'
            when 'C' then 'soroban_contract'
            when 'L' then 'liquidity_pool'
            when 'M' then 'muxed'
            when 'B' then 'claimable_balance'
            else 'unclassified'
        end as from_address_type,

        case substr(to_address, 1, 1)
            when 'G' then 'account'
            when 'C' then 'soroban_contract'
            when 'L' then 'liquidity_pool'
            when 'M' then 'muxed'
            when 'B' then 'claimable_balance'
            else 'unclassified'
        end as to_address_type,

        asset,
        asset_code,
        asset_issuer,
        asset_type,
        contract_id,

        case
            when asset_type = 'native' then 'native'
            when contract_id is not null then contract_id
            when asset_code is not null and asset_issuer is not null
                then concat(asset_code, '-', asset_issuer)
            else asset
        end as contract_address,

        case
            when asset_type = 'native' then 'XLM'
            else asset_code
        end as symbol,

        cast(amount_raw as numeric) as source_value,
        amount,
        event_topic,
        event_type,
        is_soroban,
        ingested_at
    from src
)
select
    unique_key,
    transaction_hash,
    transaction_id,
    operation_id,
    closed_at,
    closed_at_date,
    ledger_sequence,
    from_address,
    to_address,
    to_muxed,
    to_muxed_id,
    from_address_type,
    to_address_type,
    asset,
    asset_code,
    asset_issuer,
    asset_type,
    contract_id,
    contract_address,
    symbol,
    source_value,
    amount,
    event_topic,
    event_type,
    is_soroban,
    ingested_at,
    current_timestamp() as updated_at,

    case
        when is_soroban and event_topic in ('mint', 'burn', 'clawback') then event_topic
        when is_soroban then 'soroban_transfer'
        when event_topic = 'transfer' and event_type = 'payment' then 'payment'
        when event_topic = 'transfer' and event_type like 'path_payment%' then 'path_payment'
        when event_topic = 'transfer' and event_type like '%offer%' then 'dex_offer'
        when event_topic = 'transfer' and event_type like '%liquidity_pool%' then 'liquidity_pool'
        when event_topic in ('mint', 'burn', 'clawback') then event_topic
        else coalesce(event_topic, event_type)
    end as transfer_type,

    'stellar' as chain,
    'stellar' as vm_type,
    to_hex(md5(concat('stellar', '|', 'stellar'))) as artemis_chain_id,
    'sdf_hubble' as source_system,
    unique_key as source_unique_id,
    to_hex(md5(array_to_string([
        unique_key,
        transaction_hash,
        cast(operation_id as string),
        coalesce(from_address, ''),
        coalesce(to_address, ''),
        coalesce(contract_address, ''),
        cast(coalesce(source_value, 0) as string),
        coalesce(event_topic, ''),
        coalesce(event_type, '')
    ], '|'))) as source_row_hash
from classified
{# Hubble AVRO double-load dedup (reviewer flag PR #4498 A3; precedent:
   TON Jan-2025 incident). Keep latest by ingested_at per source unique_key —
   prevents iceberg-producer MERGE seeing duplicate keys when upstream
   re-emits a partition. #}
qualify row_number() over (
    partition by unique_key
    order by ingested_at desc
) = 1
