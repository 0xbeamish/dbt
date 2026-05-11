{% set lookback_days = get_lookback_days() %}

-- on_schema_change=append_new_columns set globally in dbt_project.yml (dimensions:)
{{ config(
    alias="chain_contract_addresses_map",
    materialized="incremental",
    unique_key=["chain", "contract_address"],
    incremental_strategy="delete+insert",
    snowflake_warehouse="NEXT_GEN_XL",
    database="SILVER",
    schema="COINGECKO_TOKEN_CONTRACTS"
) }}

-- Silver layer: Combine metadata and seed sources, then deduplicate
-- Stellar normalization and address lowercasing are handled in Bronze layer
-- Matches legacy dim_coingecko_token_map logic
--
-- LEGACY MAPPING:
--   - Maps to: dim_coingecko_token_map.sql
--   - CTE: token_metadata UNION (lines 7-42) - combines CoinGecko metadata and seed
--   - Final SELECT: deduplication with QUALIFY (lines 70-78)
--   - Legacy: UNION of token_metadata (lines 7-32) and manually_added_tokens_seed (lines 33-42)
--   - Legacy: QUALIFY row_number() over (partition by lower(chain), lower(address) order by priority) = 1 (line 78)
--   - NextGen: UNION happens here in Silver (bronze models are already normalized)
--
-- INCREMENTAL PROCESSING (post-fix per Bolton silver first-principles audit Section 6):
--   - `unique_key=[chain, contract_address]` (was 3-col `[coingecko_token_id, chain, contract_address]`).
--     The downstream join surface is `(chain, contract_address)`; that's the
--     invariant this silver enforces.
--   - `incremental_strategy='delete+insert'` (was `merge`). With the 2-col unique_key, every run
--     DELETEs the staging set's (chain, contract_address) keys from target and INSERTs the
--     freshly QUALIFY-collapsed staging — guarantees one row per (chain, contract) per run.
--   - NOT-IN incremental filter REMOVED. The filter previously skipped (cg_id, chain, contract)
--     already in target — but with the 3-col unique_key + tied-priority QUALIFY, different cg_id
--     winners across runs ACCUMULATED as separate rows for the same (chain, contract). Without the
--     filter (and with delete+insert), the merge re-evaluates the (chain, contract) winner every
--     run and can't carry stale picks forward.
--   - QUALIFY ORDER BY adds `recomputed_attribute_hash asc` as tertiary tiebreak — matches the
--     Fix A pattern from PR #4411 (deterministic-by-hash winner when priority ties, e.g., the
--     16 known multi-cg-id-per-contract pairs where both rows are CG-API source priority=1).
--
-- VULNERABILITY CLASSIFICATION: non-SCD2 mapping helper. Vulnerable PRE-FIX to tied-priority
--   QUALIFY (no tertiary tiebreaker) + 3-col unique_key + NOT-IN incremental filter →
--   silent accumulation of multi-cg-id rows per (chain, contract) across runs in this legacy
--   silver, surfacing downstream through `coingecko_contract_metadata` view. Fixed by the
--   above. C-path SCD2 dim (`gold_coingecko_token_contracts` →
--   `vw_coingecko_token_contracts_canonical`) handles the collision case explicitly via
--   `coingecko_canonical_overrides_seed.csv` (3-rule precedence — pc cross-ref → seed
--   non-NULL pick → seed NULL=exclusion). This legacy silver is slated for deprecation when
--   the legacy B-path retires per msg 2577's dim_token_identity redesign.
--
-- DETECTIVE TEST: see `tests/dimensions/coingecko_token_contracts/assert_silver_chain_contract_addresses_map_chain_contract_unique.sql`
--   for the (chain, contract_address) uniqueness assertion at severity=error.

with all_token_metadata as (
    -- Legacy: dim_coingecko_token_map.sql token_metadata CTE UNION (lines 7-42)
    -- Combines CoinGecko metadata (priority 1) and seed data (priority 2)
    select * from {{ ref("bronze_chain_contract_addresses_coingecko") }}  -- Legacy: token_metadata CTE (lines 7-32)

    union all

    select * from {{ ref("bronze_chain_contract_addresses_seed") }}  -- Legacy: manually_added_tokens_seed (lines 33-42)
),

-- Compute deterministic tiebreak hash for tied-priority QUALIFY.
-- Same hash shape as PR #4411 Fix A sweep across SCD2 silvers (chains, protocols,
-- protocol_contracts, address_labels, coingecko_token_contracts). Inputs include
-- coingecko_token_id so two different cg_ids on the same (chain, contract_address)
-- with tied priority (both CG-API source, priority=1) hash to different values →
-- deterministic pick across runs.
with_hash as (
    select
        *,
        md5(concat_ws('|',
            coalesce(coingecko_token_id, ''),
            coalesce(symbol, ''),
            coalesce(decimals::varchar, '')
        )) as recomputed_attribute_hash
    from all_token_metadata
),

-- Legacy: dim_coingecko_token_map.sql final SELECT with QUALIFY (lines 70-78)
-- Deduplicate: When multiple rows exist for same (chain, contract_address), keep
-- the one with lower priority. On priority tie, fall through to the
-- recomputed_attribute_hash tertiary tiebreak (deterministic across runs).
deduplicated as (
    select
        coingecko_token_id,
        chain,
        contract_address,
        json,
        symbol,
        decimals,
        source_system,
        ingested_at
    from with_hash
    qualify row_number() over (
        partition by lower(chain), lower(contract_address)
        order by priority asc, recomputed_attribute_hash asc
    ) = 1
)

select
    coingecko_token_id,
    chain,
    contract_address,
    json,
    symbol,
    decimals,
    source_system,
    ingested_at
from deduplicated
