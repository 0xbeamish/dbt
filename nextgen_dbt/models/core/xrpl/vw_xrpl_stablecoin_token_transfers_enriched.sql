{{ config(
    alias="vw_stablecoin_token_transfers_enriched",
    materialized="view",
    database="GOLD",
    schema="XRPL",
    snowflake_warehouse='NEXTGEN_RIPPLE_LARGE',
    group="xrpl_core"
) }}

{# GOLD.XRPL: Enriched stablecoin token transfers view

   Joins fact_xrpl_stablecoin_token_transfers to:
     1. gold_protocol_contracts -> token_symbol, decimals, asset_class, protocol_code
        (and again for from/to addresses to detect treasury/premint reserves)
     2. vw_coingecko_daily_token_observations_by_chain -> price_usd (#4387; was daily_token_prices_by_chain pre-#4387)

   ADDRESS CASE — XRPL Base58 case-sensitive issuer addresses:
     gold_protocol_contracts is case-preserving for xrpl (see
     bronze_protocol_contracts.sql case stmt — xrpl/svm/tvm/stellar all skip
     the lower()). vw_coingecko_daily_token_observations_by_chain MUST be loaded with the same
     case-preserving convention for XRPL contract_address, matching the dim.
     This view does NOT lower() — both sides of every join are in the
     canonical Base58 form. Applying lower() here would corrupt the address
     and break the join.

   AMOUNT CONVENTION:
     Bronze (bronze_ripple_token_transfers) stores `amount` as Sonarverse's
     decimal-normalized VALUE — pre-decimal-adjusted (human-readable) for
     both native XRP (drops/10^6) and IOU (mantissa/exponent already
     flattened). This mirrors SVM's pre-decimal-adjusted convention. There
     is no amount_raw / amount_native split — `amount` IS the native
     (human-readable) value.

   SYMBOL NOTE — XRPL has DUAL token identity:
     The upstream `symbol` column is the issuer-defined ticker (decoded
     hex→ASCII at bronze for non-standard 40-char hex codes). It is NOT the
     canonical Artemis ticker — that lives on gold_protocol_contracts
     (`pc.token_symbol`, populated from the stablecoin seed). For RLUSD on
     XRPL the two will agree, but for other IOU tokens the bronze ticker
     can diverge. We emit both and prefer the dim symbol via a 2-tier
     coalesce (price feed → dim → upstream-only as last resort).

   COLUMN-SHAPE PARITY with vw_svm_stablecoin_token_transfers_enriched:
     Aligned: transaction_hash, contract_address, amount_native, amount_usd,
              price_usd, token_* dim cols, transfer_classification, supply
              flags. event_index is named `transfer_index` on XRPL upstream
              — kept as transfer_index for fidelity. transfer_category is
              not on XRPL bronze (XRPL has no protocol-level mint/burn for
              IOU); transfer_classification falls back to the reserve-flow
              and 'transfer' branches only.
#}

select
    tt.block_timestamp,
    tt.block_date,
    tt.block_number,
    tt.transaction_hash,
    tt.transaction_index,
    tt.transfer_index,
    tt.transfer_type,
    tt.from_address,
    tt.to_address,
    tt.amount,
    tt.contract_address,
    tt.symbol as upstream_symbol,
    tt.is_native_xrp,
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

    {# Bronze pre-decimal-adjusts amounts; emit amount_native as a passthrough
       to match the EVM/SVM enriched view column shape. #}
    tt.amount as amount_native,
    tt.amount * p.price_usd as amount_usd,
    p.price_usd as price_usd,
    {# 2-tier symbol coalesce: price-feed canonical → protocol_contracts
       canonical. Falls back to NULL if neither has a row (shouldn't happen
       post-stablecoin filter, but kept for safety parity with SVM). #}
    coalesce(p.token_symbol, pc.token_symbol) as token_symbol,

    {# Reserve detection (from protocol_contracts dim on from/to addresses).
       XRPL accounts are r... Base58. gold_protocol_contracts is case-preserving
       for xrpl, so both join sides are in canonical Base58 — NO lower(). #}
    pc_from.contract_type as from_address_type,
    pc_from.contract_subtype as from_address_subtype,
    pc_to.contract_type as to_address_type,
    pc_to.contract_subtype as to_address_subtype,
    (pc_from.contract_type in ('treasury', 'premint')) as is_from_reserve_address,
    (pc_to.contract_type in ('treasury', 'premint')) as is_to_reserve_address,

    {# Transfer classification — XRPL has no protocol-level mint/burn for IOU
       (issuer-mediated TrustSet payments instead), so the mint/burn arms of
       the SVM CASE never fire. Reserve-flow branches preserved for parity. #}
    case
        when pc_from.contract_address is not null
             and pc_from.contract_type in ('treasury', 'premint')
             then 'reserve_release'
        when pc_to.contract_address is not null
             and pc_to.contract_type in ('treasury', 'premint')
             then 'reserve_deposit'
        else 'transfer'
    end as transfer_classification,

    {# Supply impact flags.
       is_supply_increase_mint / is_supply_decrease_burn are FALSE for now
       — XRPL has no protocol-level mint/burn op. When XRPL stablecoin
       issuance/redemption is modeled as supply-affecting (likely via
       transfer_type IN ('issuance', 'redeem') or via from/to_address being
       the issuer account), update here. #}
    false as is_supply_increase_mint,
    (pc_from.contract_address is not null
     and pc_from.contract_type in ('treasury', 'premint')) as is_supply_increase_release,
    false as is_supply_decrease_burn,
    (pc_to.contract_address is not null
     and pc_to.contract_type in ('treasury', 'premint')) as is_supply_decrease_deposit

from {{ ref("fact_xrpl_stablecoin_token_transfers") }} tt
left join {{ ref("gold_protocol_contracts") }} pc
    on tt.contract_address = pc.contract_address
    and tt.artemis_chain_id = pc.artemis_chain_id
    and pc.is_current = true
left join {{ ref("vw_coingecko_daily_token_observations_by_chain") }} p
    on tt.block_date = p.price_date
    and tt.chain = p.chain
    and tt.contract_address = p.contract_address
left join {{ ref('gold_protocol_contracts') }} pc_from
    on tt.from_address = pc_from.contract_address
    and tt.artemis_chain_id = pc_from.artemis_chain_id
    and pc_from.is_current = true
left join {{ ref('gold_protocol_contracts') }} pc_to
    on tt.to_address = pc_to.contract_address
    and tt.artemis_chain_id = pc_to.artemis_chain_id
    and pc_to.is_current = true
