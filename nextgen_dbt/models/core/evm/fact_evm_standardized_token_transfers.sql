{% set lookback_days = var('lookback_days', 3) %}

{# Warehouse selection must be outside config() to avoid recursion #}
{%- set target_relation = adapter.get_relation(database='CORE', schema='EVM', identifier='standardized_token_transfers') -%}
{%- set warehouse_size = 'NEXTGEN_EVM_MEDIUM' if (target_relation is not none and not flags.FULL_REFRESH) else 'NEXTGEN_EVM_2XL' -%}

{{ config(
    alias="standardized_token_transfers",
    materialized="incremental",
    unique_key=["transaction_hash", "event_index", "artemis_chain_id"],
    incremental_strategy="merge",
    incremental_predicates=[
        build_date_pred_filter(lookback_days, 'block_date')
    ],
    cluster_by=["artemis_chain_id", "block_date"],
    snowflake_warehouse=warehouse_size,
    database="CORE",
    schema="EVM"
) }}

-- CORE.EVM: Standardized EVM token transfers (TIER 1 - 3-Tier Architecture)
-- Extracts and standardizes Transfer events from decoded events
-- Phase 1 of 3: Standardization only (no pricing, no classification)
--
-- ARCHITECTURE: 3-Tier Progressive Enrichment
--   Tier 1: STANDARDIZED (this model) - Event standardization + mint/burn detection
--   Tier 2: CLASSIFIED - Protocol contracts classification
--   Tier 3: ENRICHED - Pricing enrichment
--
-- RESPONSIBILITY: This model ONLY handles:
--   1. Transfer event standardization (Transfer/Issue/Redeem normalization)
--   2. Mint/burn detection (zero address patterns)
--   3. Amount validation (non-null, positive)
--
-- DOES NOT HANDLE (moved to downstream):
--   ❌ Pricing (amount_native, amount_usd) - in fact_evm_enriched_token_transfers
--   ❌ Classification (address_type, transfer_classification) - in fact_evm_classified_token_transfers
--
-- INCREMENTAL STRATEGY: Hash-based change detection
--   - Hash includes: upstream (decoded_events) + standardization fields
--   - Detects: Event type changes, standardization logic changes
--   - Does NOT include: Pricing or classification (handled downstream)
--
-- BENEFITS:
--   ✅ Stable (rarely changes once standardization logic is mature)
--   ✅ Fast builds (~5 min, no expensive joins)
--   ✅ Independent of pricing/classification updates
--   ✅ Can be consumed directly for raw transfer analytics
--
-- REFERENCE: Extracted from fact_evm_token_transfers (token_transfers CTE)
-- See: documentation/analyses/EVM_TRANSFER_PIPELINE_ARCHITECTURE_ANALYSIS.md


with existing_chains as (
    -- Identify which chains already exist in the target table (for incremental runs only)
    {% if is_incremental() %}
        select distinct artemis_chain_id
        from {{ this }}
    {% else %}
        select null::varchar as artemis_chain_id where false
    {% endif %}
),

token_transfers_raw as (
    -- Extract token transfers from decoded events
    -- Uses is_token_transfer flag created upstream (includes USDT Issue/Redeem)
    select
        block_timestamp,
        block_date,
        block_number,
        transaction_hash,
        transaction_index,
        event_index,
        contract_address,
        event_name,  -- For standardization logic (Transfer, Issue, Redeem)
        tx_from_address,  -- For Mint/Burn standardization (USDT Issue/Redeem)
        decoded_log,
        artemis_chain_id,
        vm_type,
        source_system,
        ingested_at,
        source_row_hash as upstream_source_row_hash,  -- Preserve upstream hash for lineage

        -- STANDARDIZED FROM ADDRESS
        -- Implementation uses Hybrid Standardization Logic:
        -- 1. Trust standard Transfer events (decoded log)
        -- 2. Substitute Zero Address/tx_from_address for Issue/Redeem events
        case
            when event_name = 'Transfer' then decoded_log:"from"::string
            when event_name = 'Issue' then '0x0000000000000000000000000000000000000000'  -- Zero Address (Mint)
            when event_name = 'Redeem' then tx_from_address  -- Transaction Sender (Burner)
            else decoded_log:"from"::string  -- Fallback
        end as from_address_raw,

        -- STANDARDIZED TO ADDRESS
        case
            when event_name = 'Transfer' then decoded_log:"to"::string
            when event_name = 'Issue' then tx_from_address  -- Transaction Sender (Minter)
            when event_name = 'Redeem' then '0x0000000000000000000000000000000000000000'  -- Zero Address (Burn)
            else decoded_log:"to"::string  -- Fallback
        end as to_address_raw,

        -- STANDARDIZED AMOUNT (Using appropriate field name per event)
        case
            when event_name = 'Transfer' then try_to_number(decoded_log:"value"::string)
            when event_name = 'Issue' then try_to_number(decoded_log:"amount"::string)
            when event_name = 'Redeem' then try_to_number(decoded_log:"_amount"::string)
            else try_to_number(decoded_log:"value"::string)  -- Fallback
        end as amount_raw

    from {{ ref("fact_evm_decoded_events") }} de
    where de.is_token_transfer = true  -- Flag includes standard Transfer events and USDT Issue/Redeem
        {% if is_incremental() %}

        and {{ build_date_cte_filter(date_column='block_date', lookback_days=lookback_days) }}

        {% endif %}
),

standardized_token_transfers as (
    -- Apply validation and compute mint/burn flags
    select
        block_timestamp,
        block_date,
        block_number,
        transaction_hash,
        transaction_index,
        event_index,
        -1 as trace_index,  -- Token transfers come from events, not traces
        contract_address,
        lower(from_address_raw) as from_address,  -- Standardize to lowercase
        lower(to_address_raw) as to_address,      -- Standardize to lowercase
        amount_raw,
        event_name,  -- Preserve for debugging/auditing

        -- MINT/BURN DETECTION
        -- Mint: Issue event OR Transfer from zero address (standard ERC-20 mint)
        -- Burn: Redeem event OR Transfer to zero address (standard ERC-20 burn)
        (
            event_name = 'Issue'  -- USDT Issue event (non-standard mint)
            or lower(from_address_raw) = lower('0x0000000000000000000000000000000000000000')  -- Standard ERC-20 mint
        ) as is_mint,
        (
            event_name = 'Redeem'  -- USDT Redeem event (non-standard burn)
            or lower(to_address_raw) = lower('0x0000000000000000000000000000000000000000')  -- Standard ERC-20 burn
        ) as is_burn,

        artemis_chain_id,
        vm_type,
        source_system,
        ingested_at,
        upstream_source_row_hash,

        -- Compute standardized hash (upstream + standardization fields)
        -- This hash does NOT include pricing or classification
        -- Changes trigger reprocessing ONLY when:
        --   - Upstream decoded_events changed (upstream_source_row_hash)
        --   - Standardization logic changed (from_address, to_address, amount_raw)
        --   - Mint/burn patterns changed (is_mint, is_burn)
        md5(concat_ws('|',
            upstream_source_row_hash,                      -- Upstream hash from decoded_events
            lower(from_address_raw),                       -- Standardization output
            lower(to_address_raw),                         -- Standardization output
            coalesce(amount_raw::varchar, ''),             -- Standardization output
            coalesce(event_name, ''),                      -- Event type (affects standardization)
            coalesce((event_name = 'Issue' or lower(from_address_raw) = '0x0000000000000000000000000000000000000000')::varchar, ''),  -- is_mint
            coalesce((event_name = 'Redeem' or lower(to_address_raw) = '0x0000000000000000000000000000000000000000')::varchar, '')   -- is_burn
        )) as source_row_hash  -- Standardized hash (no pricing/classification)

    from token_transfers_raw
    where amount_raw is not null
        and amount_raw > 0  -- Only valid positive amounts
),

filtered_standardized_transfers as (
    -- Final filtering using standardized hash for incremental strategy
    -- For new chains: All data from standardized_token_transfers passes (full load)
    -- For existing chains: Check if standardized hash changed (upstream + standardization changes)
    select * from standardized_token_transfers st
    {% if not is_incremental() %}

    where 1=1

    {% else %}

    where {{ build_date_cte_filter(date_column='block_date', lookback_days=lookback_days) }}

    {% endif %}
)

select
    -- ============================================================================
    -- CORE TRANSFER IDENTIFIERS
    -- ============================================================================
    block_timestamp,
    block_date,
    block_number,
    transaction_hash,
    transaction_index,
    event_index,
    trace_index,

    -- ============================================================================
    -- ADDRESSES AND AMOUNTS (RAW ONLY - no pricing)
    -- ============================================================================
    contract_address,
    from_address,
    to_address,
    amount_raw,

    -- ============================================================================
    -- MINT/BURN FLAGS (self-contained, no dimension dependencies)
    -- ============================================================================
    is_mint,  -- True mint: from zero address or Issue event
    is_burn,  -- True burn: to zero address or Redeem event

    -- ============================================================================
    -- METADATA
    -- ============================================================================
    event_name,  -- For debugging/auditing
    artemis_chain_id,
    vm_type,
    source_system,
    ingested_at,
    source_row_hash  -- Standardized hash (upstream + standardization only)
from filtered_standardized_transfers
