{#
    dim_stellar_contracts — incremental merge dim of every Stellar asset/
    contract observed in the token-transfers lookback window (default 30 days).

    Each row is one canonical contract_address with:
      - asset_code + asset_issuer + asset_type + contract_id (raw identity)
      - symbol ('XLM' for native; asset_code for classic credit assets)
      - labels from ARTEMIS_STELLAR_CONTRACTS.stellar_contracts_v2 seed
        (name, friendly_name, app, category, sub_category) — joined twice:
        once by contract_id (Soroban SAC match), once by asset_issuer
        (classic asset issuer match). coalesce prefers the contract_id match.
      - is_labeled flag (true iff any seed row matched)

    Strategy: merge on `contract_address`. The seed-join values can change
    over time as Joanna et al. add labels, so we recompute them on every run.

    !! FULL-REFRESH FOOTGUN !! `dbt run --full-refresh -s dim_stellar_contracts`
    by itself is NOT a full rebuild — the dim_lookback_days var is applied
    unconditionally, so a vanilla --full-refresh still only scans the last 30
    days of bronze. The correct full backfill is:
        dbt run --full-refresh -s dim_stellar_contracts --vars '{"dim_lookback_days": 365}'
    Same applies to dim_stellar_addresses.
#}

{% set lookback_days = var('dim_lookback_days', 30) %}

{{ config(
    materialized='incremental',
    incremental_strategy='merge',
    unique_key='contract_address',
    schema='gold_stellar',
    cluster_by=['contract_address'],
    tags=['stellar', 'nextgen-stellar', 'dim'],
    group='stellar',
    require_partition_filter=false,
    maximum_bytes_billed=21474836480
) }}

with observed as (
    select
        contract_address,
        any_value(asset_code) as asset_code,
        any_value(asset_issuer) as asset_issuer,
        any_value(asset_type) as asset_type,
        any_value(contract_id) as contract_id,
        any_value(symbol) as symbol,
        logical_or(is_soroban) as has_soroban_activity,
        max(closed_at_date) as last_seen_at_date
    from {{ ref('bronze_stellar_token_transfers') }}
    where closed_at_date >= date_sub(current_date(), interval {{ lookback_days }} day)
      and contract_address is not null
    group by contract_address
),
seed as (
    {#- Stellar StrKey IDs (G…, C…, asset issuers) are base32 — CASE SENSITIVE.
        Convention is all-uppercase; if a seed entry slips in mixed-case the
        join will (correctly) miss rather than silently normalizing. See
        memory feedback_case_sensitive_chain_addresses.md. -#}
    select
        address as seed_address,
        name,
        friendly_name,
        app,
        category,
        sub_category
    from {{ source('ARTEMIS_STELLAR_CONTRACTS', 'stellar_contracts_v2') }}
),
labeled as (
    select
        o.contract_address,
        o.asset_code,
        o.asset_issuer,
        o.asset_type,
        o.contract_id,
        o.symbol,
        o.has_soroban_activity,
        o.last_seen_at_date,
        coalesce(s_by_contract.name, s_by_issuer.name) as name,
        coalesce(s_by_contract.friendly_name, s_by_issuer.friendly_name) as friendly_name,
        coalesce(s_by_contract.app, s_by_issuer.app) as app,
        coalesce(s_by_contract.category, s_by_issuer.category) as category,
        coalesce(s_by_contract.sub_category, s_by_issuer.sub_category) as sub_category,
        (s_by_contract.seed_address is not null
            or s_by_issuer.seed_address is not null) as is_labeled
    from observed o
    left join seed s_by_contract on o.contract_id = s_by_contract.seed_address
    left join seed s_by_issuer on o.asset_issuer = s_by_issuer.seed_address
)
select
    contract_address,
    asset_code,
    asset_issuer,
    asset_type,
    contract_id,
    symbol,
    has_soroban_activity,
    last_seen_at_date,
    name,
    friendly_name,
    app,
    category,
    sub_category,
    is_labeled,
    'stellar' as chain,
    'stellar' as vm_type,
    to_hex(md5(concat('stellar', '|', 'stellar'))) as artemis_chain_id,
    'sdf_hubble' as source_system,
    current_timestamp() as ingested_at
from labeled
