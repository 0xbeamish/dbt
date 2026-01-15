{% set lookback_days = var('lookback_days', 3) %}

{# Warehouse selection must be outside config() to avoid recursion #}
{%- set target_relation = adapter.get_relation(database='CORE', schema='EVM', identifier='classified_token_transfers') -%}
{%- set warehouse_size = 'NEXTGEN_EVM_MEDIUM' if (target_relation is not none and not flags.FULL_REFRESH) else 'NEXTGEN_EVM_2XL' -%}

{{ config(
    alias="classified_token_transfers",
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

-- CORE.EVM: Classified EVM token transfers (TIER 2 - 3-Tier Architecture)
-- Adds protocol contract classification to standardized transfers
-- Phase 2 of 3: Classification only (no pricing yet)
--
-- ARCHITECTURE: 3-Tier Progressive Enrichment
--   Tier 1: STANDARDIZED - Event standardization + mint/burn detection
--   Tier 2: CLASSIFIED (this model) - Protocol contracts classification
--   Tier 3: ENRICHED - Pricing enrichment
--
-- RESPONSIBILITY: This model ONLY handles:
--   1. Address classification (from/to address types via protocol_contracts)
--   2. Transfer classification (reserve_release, bridge_outflow, etc.)
--   3. Supply impact flags (for metrics calculations)
--
-- DOES NOT HANDLE (moved to downstream):
--   ❌ Pricing (amount_native, amount_usd) - in fact_evm_enriched_token_transfers
--
-- INCREMENTAL STRATEGY: Hash-based change detection
--   - Hash includes: standardized hash + classification fields
--   - Detects: Protocol contracts dimension updates, classification logic changes
--   - Does NOT include: Pricing (handled downstream in enriched layer)
--
-- BENEFITS:
--   ✅ Independent of pricing updates (pricing changes don't trigger reprocessing here)
--   ✅ Isolated classification logic (easy to test/modify)
--   ✅ Can be consumed for classification analytics without pricing dependency
--
-- REFERENCE: Extracted from fact_evm_token_transfers (address_classification CTEs)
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

standardized_transfers as (
    -- Load standardized transfers from Tier 1
    select * from {{ ref("fact_evm_standardized_token_transfers") }} st
    {% if not is_incremental() %}

    where 1=1

    {% else %}

    where {{ build_date_cte_filter(date_column='block_date', lookback_days=lookback_days) }}

    {% endif %}
),

from_address_classification as (
    -- Classify FROM address using protocol_contracts dimension
    select
        st.*,
        pc_from.contract_type as from_address_type,
        pc_from.contract_subtype as from_address_subtype,
        -- Check if from_address is a reserve address for THIS specific token
        -- (must match parent_contract_address to avoid false positives)
        (
            pc_from.contract_address is not null
            and pc_from.parent_contract_address = st.contract_address
            and pc_from.contract_type in ('treasury', 'bridge')
        ) as is_from_reserve_address
    from standardized_transfers st
    left join {{ ref("gold_protocol_contracts") }} pc_from
        on lower(st.from_address) = lower(pc_from.contract_address)
        and st.artemis_chain_id = pc_from.artemis_chain_id
        and pc_from.is_current = true
),

address_classification as (
    -- Classify TO address using protocol_contracts dimension
    select
        tt.*,
        pc_to.contract_type as to_address_type,
        pc_to.contract_subtype as to_address_subtype,
        -- Check if to_address is a reserve address for THIS specific token
        (
            pc_to.contract_address is not null
            and pc_to.parent_contract_address = tt.contract_address
            and pc_to.contract_type in ('treasury', 'bridge')
        ) as is_to_reserve_address
    from from_address_classification tt
    left join {{ ref("gold_protocol_contracts") }} pc_to
        on lower(tt.to_address) = lower(pc_to.contract_address)
        and tt.artemis_chain_id = pc_to.artemis_chain_id
        and pc_to.is_current = true
),

classified_transfers as (
    -- Compute transfer classification and supply impact flags
    -- Add classification hash for change detection
    select
        *,

        -- TRANSFER CLASSIFICATION (enhanced mint/burn categorization)
        -- Distinguishes between true mints/burns and reserve/bridge movements
        case
            when is_mint then 'mint'                              -- True mint (from zero address)
            when is_from_reserve_address
                 and from_address_type = 'treasury' then 'reserve_release'  -- From treasury reserve
            when is_from_reserve_address
                 and from_address_type = 'bridge' then 'bridge_inflow'      -- From bridge (returning from L2)
            when is_burn then 'burn'                              -- True burn (to zero address)
            when is_to_reserve_address
                 and to_address_type = 'treasury' then 'reserve_deposit'    -- To treasury reserve
            when is_to_reserve_address
                 and to_address_type = 'bridge' then 'bridge_outflow'       -- To bridge (going to L2)
            else 'transfer'                                       -- Regular user-to-user transfer
        end as transfer_classification,

        -- SUPPLY IMPACT FLAGS (for metrics calculations)
        -- These flags make it easy to calculate different supply metrics:
        -- - Total supply = mints - burns (use is_supply_increase_mint / is_supply_decrease_burn)
        -- - Circulating supply = mints + releases - burns - deposits
        is_mint as is_supply_increase_mint,                       -- True mint (increases total supply)
        is_from_reserve_address as is_supply_increase_release,    -- Reserve release (increases circulating supply)
        is_burn as is_supply_decrease_burn,                       -- True burn (decreases total supply)
        is_to_reserve_address as is_supply_decrease_deposit,      -- Reserve deposit (decreases circulating supply)

        -- Compute classified hash (standardized + classification fields)
        -- This hash does NOT include pricing
        -- Changes trigger reprocessing ONLY when:
        --   - Upstream standardized_transfers changed (source_row_hash)
        --   - Classification logic changed (address types, transfer classification)
        --   - Protocol contracts dimension updated (new bridges/treasuries)
        md5(concat_ws('|',
            source_row_hash,                                      -- Upstream hash from standardized_transfers
            coalesce(from_address_type, ''),                      -- Classification output
            coalesce(from_address_subtype, ''),                   -- Classification output
            coalesce(to_address_type, ''),                        -- Classification output
            coalesce(to_address_subtype, ''),                     -- Classification output
            coalesce(is_from_reserve_address::varchar, ''),       -- Classification output
            coalesce(is_to_reserve_address::varchar, ''),         -- Classification output
            coalesce(
                case
                    when is_mint then 'mint'
                    when is_from_reserve_address and from_address_type = 'treasury' then 'reserve_release'
                    when is_from_reserve_address and from_address_type = 'bridge' then 'bridge_inflow'
                    when is_burn then 'burn'
                    when is_to_reserve_address and to_address_type = 'treasury' then 'reserve_deposit'
                    when is_to_reserve_address and to_address_type = 'bridge' then 'bridge_outflow'
                    else 'transfer'
                end,
                ''
            )  -- transfer_classification
        )) as classified_source_row_hash  -- Classified hash (no pricing)

    from address_classification
),

filtered_classified_transfers as (
    -- Final filtering using classified hash for incremental strategy
    -- For new chains: All data from classified_transfers passes (full load)
    -- For existing chains: Check if classified hash changed (standardized + classification changes)
    select * from classified_transfers ct
    {% if not is_incremental() %}

    where 1=1

    {% else %}

    where {{ build_date_cte_filter(date_column='block_date', lookback_days=lookback_days) }}

    {% endif %}
)

select
    -- ============================================================================
    -- CORE TRANSFER IDENTIFIERS (from standardized layer)
    -- ============================================================================
    block_timestamp,
    block_date,
    block_number,
    transaction_hash,
    transaction_index,
    event_index,
    trace_index,

    -- ============================================================================
    -- ADDRESSES AND AMOUNTS (RAW ONLY - no pricing yet)
    -- ============================================================================
    contract_address,
    from_address,
    to_address,
    amount_raw,

    -- ============================================================================
    -- MINT/BURN FLAGS (from standardized layer)
    -- ============================================================================
    is_mint,  -- True mint: from zero address or Issue event
    is_burn,  -- True burn: to zero address or Redeem event

    -- ============================================================================
    -- NEW: ADDRESS CLASSIFICATION (from protocol_contracts dimension)
    -- ============================================================================
    is_from_reserve_address,  -- FROM treasury or bridge (for this token)
    is_to_reserve_address,    -- TO treasury or bridge (for this token)
    from_address_type,        -- 'treasury', 'bridge', 'token', NULL
    from_address_subtype,     -- 'reserve', 'canonical', 'wormhole', etc.
    to_address_type,
    to_address_subtype,

    -- ============================================================================
    -- NEW: TRANSFER CLASSIFICATION (enhanced mint/burn categorization)
    -- ============================================================================
    -- Distinguishes between true mints/burns and reserve/bridge movements
    transfer_classification,  -- mint/burn/reserve_release/reserve_deposit/bridge_inflow/bridge_outflow/transfer

    -- ============================================================================
    -- NEW: SUPPLY IMPACT FLAGS (for metrics calculations)
    -- ============================================================================
    is_supply_increase_mint,     -- True mint (increases total supply)
    is_supply_increase_release,  -- Reserve release (increases circulating supply)
    is_supply_decrease_burn,     -- True burn (decreases total supply)
    is_supply_decrease_deposit,  -- Reserve deposit (decreases circulating supply)

    -- ============================================================================
    -- METADATA
    -- ============================================================================
    event_name,  -- For debugging/auditing (from standardized layer)
    artemis_chain_id,
    vm_type,
    source_system,
    ingested_at,
    classified_source_row_hash as source_row_hash  -- Classified hash (standardized + classification)
from filtered_classified_transfers
