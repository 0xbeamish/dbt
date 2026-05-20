{{ config(
    alias="vw_stablecoin_token_transfers_enriched",
    materialized="view",
    database="GOLD",
    schema="NEARVM",
    snowflake_warehouse='NEXTGEN_NEAR_LARGE',
    group="nearvm_all"
) }}

{# GOLD.NEARVM: Enriched stablecoin token transfers view

   Joins fact_nearvm_stablecoin_token_transfers to:
     1. gold_protocol_contracts -> symbol, decimals, asset_class, protocol_code
     2. vw_coingecko_daily_token_observations_by_chain
        (nextgen_dbt/models/dimensions/coingecko_token_prices/gold/) ->
        price_usd / token_symbol per (price_date, chain, contract).
        (#4387; was daily_token_prices_by_chain pre-#4387)
     3. gold_protocol_contracts (pc_from, pc_to) -> contract_type/subtype
        descriptive enrichment on from/to addresses
     4. gold_protocol_contracts_token_relationships -- Phase 4 crosswalk-based
        per-pair anti-join driving the circulation + supply-impact derivations
        for NEARVM, mirroring the EVM Phase 3 rewrite (see
        documentation/metrics/protocol_contracts_unified_design.md §4.B / §7.3
        / §7.4). `transfer_classification` continues using the legacy
        single-parent `parent_contract_address` predicate; migration deferred
        to Phase 5 alongside the EVM transfer_classification rewrite.

   ADDRESS CASE: NEAR uses lowercase canonical addresses per data-hive-mind
   (NearVM is lowercaseable). gold_protocol_contracts lowercases at Bronze,
   so we lower() at the join boundary; downstream addresses are passed
   through with their fact-table case.

   AMOUNT MODEL: NEARVM upstream emits a single `amount` column (no separate
   amount_raw / amount_native distinction — same shape as SVM's Flipside
   token_transfers). Following SVM precedent, `amount` IS the human-readable
   value; emit as `amount_native` passthrough to match the EVM enriched-view
   column shape (amount_raw -> amount_native -> amount_usd).

   NAMING NOTE vs vw_evm_token_transfers_enriched:
     Aligned columns: transaction_hash, event_index, transfer_category,
     is_from_address_circulating, is_to_address_circulating,
     is_supply_increase_release, is_supply_decrease_deposit.
     Accepted divergences (mirrors SVM):
       NEARVM column     EVM equivalent      Reason
       --------------    ----------------    -----------------------
       amount            amount_raw          NEARVM has no raw/native split
       symbol            token_symbol        minor alias difference
     Missing entirely (no upstream support yet): topic_0, artemis_event_id,
     event_name, event_type, event_category, source_row_hash.

   RECEIPT-GRAIN — CROSS-VM ANALYST NOTE: NEAR's parallel-execution model
   surfaces multiple receipts per transaction. event_index is the upstream
   action_index (receipt-grain), so (transaction_hash, event_index) is NOT
   unique on NEAR — a tx that fans across N receipts produces N rows
   colliding on (tx_hash, event_index). EVM/MoveVM/SVM (and XRPL/Stellar)
   carry tx-unique event_index; NEAR diverges. For 1:1 joins back to a
   transfer row, use source_unique_id (Flipside ACTIONS_ID — surrogate
   over (tx_hash, receipt_id, action_index)); for receipt-resolved
   joins, additional_chain_metadata.receipt_id is preserved on the
   underlying fact. #}

select
    tt.block_timestamp,
    tt.block_date,
    tt.block_number,
    tt.transaction_hash,
    tt.event_index,
    tt.from_address,
    tt.to_address,
    tt.amount,
    tt.contract_address,
    tt.transfer_category,
    tt.additional_chain_metadata,
    tt.artemis_chain_id,
    tt.chain,
    tt.vm_type,
    tt.source_system,
    tt.ingested_at,

    pc.token_symbol as symbol,
    pc.decimals,
    pc.protocol_code,
    pc.contract_type as token_contract_type,
    pc.contract_subtype as token_contract_subtype,
    pc.asset_class as token_asset_class,
    pc.peg_currency as token_peg_currency,

    -- NEARVM `amount` is human-readable (pre-decimal-adjusted upstream).
    -- Emit amount_native as a passthrough to match the EVM enriched-view
    -- column shape (amount_raw -> amount_native -> amount_usd).
    tt.amount as amount_native,
    tt.amount * p.price_usd as amount_usd,
    p.price_usd as price_usd,
    -- 2-tier symbol fallback: price feed (preferred) -> protocol_contracts dim
    -- (when the price view has gaps). Mirrors the per-VM cube design
    -- and matches MoveVM/TVM/XRPL/Stellar enriched views.
    coalesce(p.token_symbol, pc.token_symbol) as token_symbol,

    -- FROM ADDRESS CLASSIFICATION (protocol_contracts on from_address)
    pc_from.contract_type as from_address_type,
    pc_from.contract_subtype as from_address_subtype,
    -- is_from_address_circulating — TRUE when from_address is NOT an
    -- exclusion-flavored reserve for tt.contract_address under `_scrubbed`.
    -- Phase 4 (NEARVM): derives from the Option B two-filter NOT EXISTS
    -- anti-join against `gold_protocol_contracts_token_relationships`,
    -- matching the EVM Phase 3 rewrite. Default TRUE for ordinary user
    -- accounts (no crosswalk row -> NOT EXISTS = TRUE). lower() on the
    -- fact-side addresses preserves the case-insensitive join semantic
    -- already established by the descriptive pc_from / pc_to joins
    -- in the FROM clause.
    NOT EXISTS (
        select 1
        from {{ ref('gold_protocol_contracts_token_relationships') }} pctr
        inner join {{ ref('gold_protocol_contracts') }} pc_ex
            on pc_ex.artemis_chain_id = pctr.contract_artemis_chain_id
            and pc_ex.contract_address = pctr.contract_address
            and pc_ex.is_current = true
        where pctr.contract_artemis_chain_id = tt.artemis_chain_id
            and pctr.contract_address = lower(tt.from_address)
            and pctr.linked_artemis_chain_id = tt.artemis_chain_id
            and pctr.linked_token_address = lower(tt.contract_address)
            and pc_ex.contract_type in {{ scrubbed_exclusion_contract_types() }}
            and pctr.relationship_type in {{ scrubbed_exclusion_relationship_types() }}
            and (pctr.active_to is null or pctr.active_to > tt.block_date)
            and pctr.active_from <= tt.block_date
    ) as is_from_address_circulating,

    -- TO ADDRESS CLASSIFICATION (protocol_contracts on to_address)
    pc_to.contract_type as to_address_type,
    pc_to.contract_subtype as to_address_subtype,
    -- is_to_address_circulating — symmetric to is_from_address_circulating
    -- on the to_address (Phase 4 NEARVM anti-join derivation).
    NOT EXISTS (
        select 1
        from {{ ref('gold_protocol_contracts_token_relationships') }} pctr
        inner join {{ ref('gold_protocol_contracts') }} pc_ex
            on pc_ex.artemis_chain_id = pctr.contract_artemis_chain_id
            and pc_ex.contract_address = pctr.contract_address
            and pc_ex.is_current = true
        where pctr.contract_artemis_chain_id = tt.artemis_chain_id
            and pctr.contract_address = lower(tt.to_address)
            and pctr.linked_artemis_chain_id = tt.artemis_chain_id
            and pctr.linked_token_address = lower(tt.contract_address)
            and pc_ex.contract_type in {{ scrubbed_exclusion_contract_types() }}
            and pctr.relationship_type in {{ scrubbed_exclusion_relationship_types() }}
            and (pctr.active_to is null or pctr.active_to > tt.block_date)
            and pctr.active_from <= tt.block_date
    ) as is_to_address_circulating,

    -- LEGACY DESCRIPTIVE RESERVE FLAGS — derive from descriptive contract_type
    -- on the from/to pc joins. Retained for downstream compatibility with the
    -- pre-Phase-4 transfer-classification consumers. The crosswalk-derived
    -- is_from_address_circulating / is_to_address_circulating flags above are
    -- the canonical Phase 4 boolean for per-flavor exclusion logic.
    (pc_from.contract_type in ('treasury', 'premint')) as is_from_reserve_address,
    (pc_to.contract_type in ('treasury', 'premint')) as is_to_reserve_address,

    -- TRANSFER CLASSIFICATION (descriptive label for analyst use).
    -- Continues using the legacy `contract_type IN ('treasury', 'premint')`
    -- predicate — matches the existing NEAR enum (mint / burn / reserve_release
    -- / reserve_deposit / transfer) and the schema.yml accepted_values test.
    -- Bridge custody transfers fall through to 'transfer' under this enum;
    -- the crosswalk-derived is_*_address_circulating flags above still
    -- correctly exclude bridge custody from circulating supply.
    -- Multi-valued classification migrates to the crosswalk in Phase 5
    -- alongside the EVM Phase 5 transfer_classification rewrite.
    case
        when tt.transfer_category = 'mint' then 'mint'
        when pc_from.contract_address is not null
             and pc_from.contract_type in ('treasury', 'premint')
             then 'reserve_release'
        when tt.transfer_category = 'burn' then 'burn'
        when pc_to.contract_address is not null
             and pc_to.contract_type in ('treasury', 'premint')
             then 'reserve_deposit'
        else 'transfer'
    end as transfer_classification,

    -- SUPPLY IMPACT FLAGS — Phase 4 anti-join derivation (logical inverse of
    -- is_from_address_circulating / is_to_address_circulating respectively).
    -- Matches the EVM Phase 3 rewrite shape: mint/burn flags pass through the
    -- bronze transfer_category; release/deposit flags use the EXISTS form of
    -- the same crosswalk anti-join used by the circulation flags above.
    tt.transfer_category = 'mint' as is_supply_increase_mint,
    EXISTS (
        select 1
        from {{ ref('gold_protocol_contracts_token_relationships') }} pctr
        inner join {{ ref('gold_protocol_contracts') }} pc_ex
            on pc_ex.artemis_chain_id = pctr.contract_artemis_chain_id
            and pc_ex.contract_address = pctr.contract_address
            and pc_ex.is_current = true
        where pctr.contract_artemis_chain_id = tt.artemis_chain_id
            and pctr.contract_address = lower(tt.from_address)
            and pctr.linked_artemis_chain_id = tt.artemis_chain_id
            and pctr.linked_token_address = lower(tt.contract_address)
            and pc_ex.contract_type in {{ scrubbed_exclusion_contract_types() }}
            and pctr.relationship_type in {{ scrubbed_exclusion_relationship_types() }}
            and (pctr.active_to is null or pctr.active_to > tt.block_date)
            and pctr.active_from <= tt.block_date
    ) as is_supply_increase_release,
    tt.transfer_category = 'burn' as is_supply_decrease_burn,
    EXISTS (
        select 1
        from {{ ref('gold_protocol_contracts_token_relationships') }} pctr
        inner join {{ ref('gold_protocol_contracts') }} pc_ex
            on pc_ex.artemis_chain_id = pctr.contract_artemis_chain_id
            and pc_ex.contract_address = pctr.contract_address
            and pc_ex.is_current = true
        where pctr.contract_artemis_chain_id = tt.artemis_chain_id
            and pctr.contract_address = lower(tt.to_address)
            and pctr.linked_artemis_chain_id = tt.artemis_chain_id
            and pctr.linked_token_address = lower(tt.contract_address)
            and pc_ex.contract_type in {{ scrubbed_exclusion_contract_types() }}
            and pctr.relationship_type in {{ scrubbed_exclusion_relationship_types() }}
            and (pctr.active_to is null or pctr.active_to > tt.block_date)
            and pctr.active_from <= tt.block_date
    ) as is_supply_decrease_deposit

from {{ ref("fact_nearvm_stablecoin_token_transfers") }} tt
left join {{ ref("gold_protocol_contracts") }} pc
    on lower(tt.contract_address) = pc.contract_address
    and tt.artemis_chain_id = pc.artemis_chain_id
    and pc.is_current = true
left join {{ ref("vw_coingecko_daily_token_observations_by_chain") }} p
    on tt.block_date = p.price_date
    and tt.chain = p.chain
    and lower(tt.contract_address) = p.contract_address
left join {{ ref('gold_protocol_contracts') }} pc_from
    on lower(tt.from_address) = pc_from.contract_address
    and tt.artemis_chain_id = pc_from.artemis_chain_id
    and pc_from.is_current = true
left join {{ ref('gold_protocol_contracts') }} pc_to
    on lower(tt.to_address) = pc_to.contract_address
    and tt.artemis_chain_id = pc_to.artemis_chain_id
    and pc_to.is_current = true
