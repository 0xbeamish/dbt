{#
    dim_stellar_addresses — incremental merge dim of every address observed
    on Stellar in the lookback window (default 30 days).

    Sources: bronze_stellar_token_transfers (from/to addresses) +
             bronze_stellar_operations (source_account).

    Strategy: merge on `address`. Existing rows update `last_seen_at_date`,
    `address_type`, `ingested_at`. address_type is re-evaluated each run
    in case the prefix classification logic changes. The address-type
    aggregator is `max(address_type)` (deterministic, lex order) rather than
    `any_value()` so the same input always produces the same row — guards
    against silent flip-flop if a single address ever maps to multiple
    classifications under a future classifier change.

    Limitation: addresses NOT active in the lookback window won't appear.
    For comprehensive coverage, pass --vars '{"dim_lookback_days": 365}'
    on the first backfill; daily incremental adds new addresses + refreshes
    last_seen for active ones.

    !! FULL-REFRESH FOOTGUN !! `dbt run --full-refresh -s dim_stellar_addresses`
    by itself is NOT a full rebuild — the dim_lookback_days var is applied
    unconditionally, so a vanilla --full-refresh still only scans the last 30
    days of bronze and silently loses any address not seen in that window.
    The correct full backfill is:
        dbt run --full-refresh -s dim_stellar_addresses --vars '{"dim_lookback_days": 365}'
    Same applies to dim_stellar_contracts.
#}

{% set lookback_days = var('dim_lookback_days', 30) %}

{{ config(
    materialized='incremental',
    incremental_strategy='merge',
    unique_key='address',
    schema='gold_stellar',
    cluster_by=['address'],
    tags=['stellar', 'nextgen-stellar', 'dim'],
    group='stellar',
    require_partition_filter=false,
    maximum_bytes_billed=53687091200
) }}

with observed as (
    select from_address as address,
           from_address_type as address_type,
           closed_at_date
    from {{ ref('bronze_stellar_token_transfers') }}
    where closed_at_date >= date_sub(current_date(), interval {{ lookback_days }} day)
      and from_address is not null

    union all

    select to_address as address,
           to_address_type as address_type,
           closed_at_date
    from {{ ref('bronze_stellar_token_transfers') }}
    where closed_at_date >= date_sub(current_date(), interval {{ lookback_days }} day)
      and to_address is not null

    union all

    -- Stellar StrKey version-byte classification per SEP-23
    -- (https://github.com/stellar/stellar-protocol/blob/master/ecosystem/sep-0023.md).
    -- Mirrors the from_address_type / to_address_type CASE in
    -- bronze_stellar_token_transfers.sql; bronze_stellar_operations does not
    -- pre-classify source_account, so we inline the same logic here.
    select source_account as address,
           case substr(source_account, 1, 1)
               when 'G' then 'account'
               when 'C' then 'soroban_contract'
               when 'L' then 'liquidity_pool'
               when 'M' then 'muxed'
               when 'B' then 'claimable_balance'
               else 'unclassified'
           end as address_type,
           closed_at_date
    from {{ ref('bronze_stellar_operations') }}
    where closed_at_date >= date_sub(current_date(), interval {{ lookback_days }} day)
      and source_account is not null
),
collapsed as (
    select
        address,
        max(address_type) as address_type,
        max(closed_at_date) as last_seen_at_date
    from observed
    group by address
)
select
    address,
    address_type,
    last_seen_at_date,
    'stellar' as chain,
    'stellar' as vm_type,
    to_hex(md5(concat('stellar', '|', 'stellar'))) as artemis_chain_id,
    'sdf_hubble' as source_system,
    current_timestamp() as ingested_at
from collapsed
