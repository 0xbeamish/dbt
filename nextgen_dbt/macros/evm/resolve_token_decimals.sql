{% macro resolve_token_decimals(
    enforced='c.enforced_token_decimals',
    canonical='cm.decimals',
    fallback='pc_token.decimals'
) %}
{#-
    Three-tier decimals waterfall used by the EVM enriched views (token transfers +
    address balances). Resolution order:

      1. enforced — chain-level standard (gold_chains_metadata.enforced_token_decimals).
         Non-NULL only for chains where the token standard pins the value (Tempo TIP-20 = 6).
      2. canonical — CoinGecko canonical (vw_coingecko_token_contracts_canonical.decimals).
         Same (chain, contract_address)-unique row pricing routes through, so amount_native
         and amount_usd derive from a consistent CG row.
      3. fallback — gold_protocol_contracts.decimals. Fires only when CG has no coverage
         (e.g. ANGLE_USD, M on Ethereum — PR #4906). amount_usd stays NULL on this path
         because price_usd is NULL when CG has no entry; the tier-3 fallback recovers
         amount_native without conjuring a price.

    Args:
        enforced  — SQL ref for chain-enforced decimals (default 'c.enforced_token_decimals').
        canonical — SQL ref for CG canonical decimals (default 'cm.decimals').
        fallback  — SQL ref for the protocol-contracts fallback (default 'pc_token.decimals').

    Returns:
        SQL fragment `coalesce(<enforced>, <canonical>, <fallback>)`. The caller wraps
        in `pow(10, ...)::number(38,0)` and divides the raw amount. No outer parens —
        caller composes (mirrors build_chain_in_clause's emit-unwrapped convention).

    Usage at the canonical call site (vw_evm_token_transfers_enriched.sql):
        tt.amount_raw / pow(10, {{ resolve_token_decimals() }})::number(38,0) as amount_native

    Sibling call sites with the same join graph (vw_evm_address_balances_enriched)
    take the zero-arg form too.
-#}
coalesce({{ enforced }}, {{ canonical }}, {{ fallback }})
{% endmacro %}
