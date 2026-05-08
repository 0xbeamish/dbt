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
     3. gold_protocol_contracts (pc_from, pc_to) -> reserve detection on
        from/to addresses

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
     Aligned columns: transaction_hash, event_index, transfer_category.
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

    -- Reserve detection (from protocol_contracts dim on from/to addresses)
    pc_from.contract_type as from_address_type,
    pc_from.contract_subtype as from_address_subtype,
    pc_to.contract_type as to_address_type,
    pc_to.contract_subtype as to_address_subtype,
    (pc_from.contract_type in ('treasury', 'premint')) as is_from_reserve_address,
    (pc_to.contract_type in ('treasury', 'premint')) as is_to_reserve_address,

    -- Transfer classification (matches EVM/SVM enriched view pattern)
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

    -- Supply impact flags
    tt.transfer_category = 'mint' as is_supply_increase_mint,
    (pc_from.contract_address is not null
     and pc_from.contract_type in ('treasury', 'premint')) as is_supply_increase_release,
    tt.transfer_category = 'burn' as is_supply_decrease_burn,
    (pc_to.contract_address is not null
     and pc_to.contract_type in ('treasury', 'premint')) as is_supply_decrease_deposit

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
