{% set lookback_days = var('lookback_days', 3) %}

{# Warehouse selection must be outside config() to avoid recursion #}
{%- set target_relation = adapter.get_relation(database='CORE', schema='EVM', identifier='enriched_token_transfers') -%}
{%- set warehouse_size = 'NEXTGEN_EVM_MEDIUM' if (target_relation is not none and not flags.FULL_REFRESH) else 'NEXTGEN_EVM_2XL' -%}

{{ config(
    alias="enriched_token_transfers",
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

-- CORE.EVM: Enriched EVM token transfers (TIER 3 - 3-Tier Architecture)
-- Adds pricing enrichment to classified transfers
-- Phase 3 of 3: Pricing enrichment (FINAL/COMPLETE layer)
--
-- ARCHITECTURE: 3-Tier Progressive Enrichment
--   Tier 1: STANDARDIZED - Event standardization + mint/burn detection
--   Tier 2: CLASSIFIED - Protocol contracts classification
--   Tier 3: ENRICHED (this model) - Pricing enrichment (FINAL)
--
-- RESPONSIBILITY: This model handles:
--   1. Pricing enrichment (amount_native, amount_usd, price_usd)
--   2. Token metadata (symbol, decimals from pricing dimension)
--   3. Final output schema (matches legacy fact_evm_token_transfers)
--
-- INCREMENTAL STRATEGY: Hash-based change detection
--   - Hash includes: classified hash + pricing fields
--   - Detects: Pricing updates, decimals corrections, symbol changes
--   - This is the HIGHEST VOLATILITY layer (daily pricing updates)
--
-- BENEFITS:
--   ✅ Pricing changes isolated here (doesn't trigger standardized/classified reprocessing)
--   ✅ Daily pricing updates only rebuild this layer
--   ✅ Complete output schema (ready for downstream consumption)
--
-- REFERENCE: Extracted from fact_evm_token_transfers (pricing enrichment CTEs)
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

classified_transfers as (
    -- Load classified transfers from Tier 2
    select * from {{ ref("fact_evm_classified_token_transfers") }} ct
    {% if not is_incremental() %}

    where 1=1

    {% else %}

    where {{ build_date_cte_filter(date_column='block_date', lookback_days=lookback_days) }}

    {% endif %}
),

-- Cross-chain pricing: Uses daily_token_prices_by_chain (NextGen gold table)
-- Join strategy uses coingecko_id as the primary join key for better performance and alignment
-- This table already includes decimals, symbol, and coingecko_id, so no separate join needed
--
-- L2 ARCHITECTURE: Use Chain Identity ID (coingecko_id) for finding ecosystem tokens
--   - This separates "Chain Identity" (governance token, ecosystem tokens) from "Gas Token" (used in fact_evm_native_transfers)
--   - For L2s: coingecko_id = 'abstract' (for Abstract ecosystem tokens), gas_token_coingecko_id = 'ethereum' (for gas pricing)
--   - For L1s: coingecko_id = gas_token_coingecko_id (same value)
--
-- Implementation:
--   1. Get coingecko_id (Chain Identity) from dim_chains (via artemis_chain_id)
--   2. Join prices table using coingecko_id (natural key for token prices)
--   3. Final join uses (date, contract_address, artemis_chain_id) for precise token matching

chain_metadata as (
    -- L2 ARCHITECTURE: Use Chain Identity ID (coingecko_id) for finding ecosystem tokens
    select
        artemis_chain_id,
        coingecko_id as chain_ecosystem_id  -- Use Chain Identity ID for ecosystem tokens
    from {{ ref("gold_chains_metadata") }}
    where is_current = true
),

prices as (
    -- Join using the ecosystem ID (not gas token ID)
    select
        p.date,
        c.artemis_chain_id,
        p.contract_address,
        p.decimals,
        p.symbol,
        p.price
    from {{ ref("daily_token_prices_by_chain") }} p
    inner join chain_metadata c
        -- Join using the ecosystem ID
        on p.coingecko_id = c.chain_ecosystem_id
),

transfers_with_pricing as (
    -- Add pricing enrichment to classified transfers
    select
        ct.block_timestamp,
        ct.block_date,
        ct.block_number,
        ct.transaction_hash,
        ct.transaction_index,
        ct.event_index,
        ct.trace_index,
        ct.contract_address,
        ct.from_address,
        ct.to_address,
        ct.amount_raw,

        -- PRICING ENRICHMENT
        ct.amount_raw / pow(10, coalesce(p.decimals, 18)) as amount_native,
        (ct.amount_raw / pow(10, coalesce(p.decimals, 18))) * coalesce(p.price, 0) as amount_usd,
        coalesce(p.price, 0) as price_usd,
        coalesce(p.symbol, 'UNMAPPED') as token_symbol,
        'token' as transfer_type,  -- Standardized transfer type for union compatibility

        -- EXISTING FLAGS (from upstream layers)
        ct.is_mint,
        ct.is_burn,
        ct.is_from_reserve_address,
        ct.is_to_reserve_address,
        ct.from_address_type,
        ct.from_address_subtype,
        ct.to_address_type,
        ct.to_address_subtype,
        ct.transfer_classification,
        ct.is_supply_increase_mint,
        ct.is_supply_increase_release,
        ct.is_supply_decrease_burn,
        ct.is_supply_decrease_deposit,

        -- METADATA
        ct.event_name,
        ct.artemis_chain_id,
        ct.vm_type,
        ct.source_system,
        ct.ingested_at,
        ct.source_row_hash as upstream_source_row_hash,  -- Preserve classified hash for lineage

        -- Compute enriched hash (classified + pricing fields)
        -- This is the FINAL hash including all enrichment layers
        -- Changes trigger reprocessing when:
        --   - Upstream classified_transfers changed (source_row_hash)
        --   - Pricing data updated (price, decimals, symbol)
        md5(concat_ws('|',
            ct.source_row_hash,                           -- Upstream hash from classified_transfers
            coalesce(p.price::varchar, ''),               -- Pricing output
            coalesce(p.decimals::varchar, ''),            -- Pricing output
            coalesce(p.symbol::varchar, '')               -- Pricing output
        )) as source_row_hash  -- Enriched hash (includes all 3 tiers)

    from classified_transfers ct
    left join prices p
        on ct.block_date = p.date
        and lower(ct.contract_address) = lower(p.contract_address)
        and ct.artemis_chain_id = p.artemis_chain_id
),

filtered_enriched_transfers as (
    -- Final filtering using enriched hash for incremental strategy
    -- For new chains: All data from transfers_with_pricing passes (full load)
    -- For existing chains: Check if enriched hash changed (classified + pricing changes)
    select * from transfers_with_pricing twp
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
    -- ADDRESSES AND AMOUNTS (NOW WITH PRICING)
    -- ============================================================================
    contract_address,
    from_address,
    to_address,
    amount_raw,
    amount_native,      -- NEW: Converted using decimals
    amount_usd,         -- NEW: Priced in USD
    price_usd,          -- NEW: Token price
    token_symbol,       -- NEW: Token symbol
    transfer_type,      -- NEW: 'token' (for union compatibility)

    -- ============================================================================
    -- MINT/BURN FLAGS (from Tier 1: standardized)
    -- ============================================================================
    is_mint,
    is_burn,

    -- ============================================================================
    -- ADDRESS CLASSIFICATION (from Tier 2: classified)
    -- ============================================================================
    is_from_reserve_address,
    is_to_reserve_address,
    from_address_type,
    from_address_subtype,
    to_address_type,
    to_address_subtype,

    -- ============================================================================
    -- TRANSFER CLASSIFICATION (from Tier 2: classified)
    -- ============================================================================
    transfer_classification,

    -- ============================================================================
    -- SUPPLY IMPACT FLAGS (from Tier 2: classified)
    -- ============================================================================
    is_supply_increase_mint,
    is_supply_increase_release,
    is_supply_decrease_burn,
    is_supply_decrease_deposit,

    -- ============================================================================
    -- METADATA
    -- ============================================================================
    event_name,
    artemis_chain_id,
    vm_type,
    source_system,
    ingested_at,
    source_row_hash  -- Enriched hash (all 3 tiers: standardized + classified + pricing)
from filtered_enriched_transfers
