{{ config(
    alias="vw_comparison_chain_contract_date_enriched",
    materialized="view"
) }}

{#
    Enrichment view over `agg_comparison_chain_contract_date` — resolves contract
    addresses to canonical token / protocol metadata at query time via LEFT JOIN
    to `gold_protocol_contracts`. Consumer of this view: the artemis-quality-hub
    Lens UI (Erlich's fleet), which previously carried a hardcoded
    `ETH_STABLECOIN_SYMBOLS` dict in the frontend until PR #241 removed it.

    Columns added on top of the cube:
      - token_symbol   — canonical stablecoin symbol (USDT, USDC, DAI, ...)
      - protocol_code  — natural business key for protocol issuer ('tether', 'circle', ...)
      - protocol_name  — human-readable protocol name
      - peg_currency   — what the stablecoin is pegged to (USD, EUR, ...)

    Join semantics — LEFT JOIN, not INNER:
      Per Bolton's investigation, every contract in the cube's Phase 1.5 ETH-stablecoin
      scope resolves a row in `gold_protocol_contracts` (zero leakers). INNER JOIN would
      therefore be safe today. LEFT JOIN is preferred defensively — if the dim ever drifts
      (e.g., a new contract enters the cube before the protocol_contracts seed catches up),
      LEFT preserves the cube row with NULL enrichment columns rather than silently
      dropping it. The not_null test on token_symbol (schema-side) catches drift loudly
      without breaking the view's pass-through contract.

    Current-symbol caveat (Phase 1.5 scope, Chris ratify msg 3151):
      `is_current = TRUE` resolves the LATEST SCD2 row in protocol_contracts. Historical
      cube rows therefore display the CURRENT symbol, not the symbol as-of the row's
      block_date. For canonical stablecoins this is near-zero risk (USDT / USDC / DAI
      symbols are stable across the SCD2 history), but a future protocol rebrand would
      re-attribute the entire historical drill-down to the new symbol. Acceptable for
      Phase 1.5; revisit with an as-of-block_date JOIN if rename frequency increases
      (point-in-time variants are Phase 3 per the dim's master plan).

    Join keys:
      - LOWER(contract_address) on both sides — `gold_protocol_contracts` already stores
        lowercase per its silver-layer normalization, and the cube inherits lowercase from
        the labeled view. The LOWER() on both sides is defensive against future drift.
      - chain on both sides as the canonical filter column (see nextgen_dbt/CLAUDE.md
        "chain vs artemis_chain_id" — chain is the human-readable slug, artemis_chain_id
        is the hash; both sides carry chain).
      - is_current = TRUE selects the latest SCD2 row (see caveat above).

    Cross-refs:
      - Source cube: agg_comparison_chain_contract_date (this directory).
      - Source dim: nextgen_dbt/models/dimensions/protocol_contracts/gold/.
      - UI consumer: artemis-quality-hub#241 (Erlich) — post-merge handoff.
      - Bolton investigation lens (76/76 contracts resolvable, zero leakers).
#}

select
    cube.*,
    pc.token_symbol,
    pc.protocol_code,
    pc.protocol_name,
    pc.peg_currency
from {{ ref('agg_comparison_chain_contract_date') }} as cube
left join {{ ref('gold_protocol_contracts') }} as pc
    on lower(pc.contract_address) = lower(cube.contract_address)
   and pc.chain = cube.chain
   and pc.is_current = true
