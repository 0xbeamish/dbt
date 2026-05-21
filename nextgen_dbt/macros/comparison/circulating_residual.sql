{% macro circulating_residual(metric_suffix) %}
{#
    Returns the circulating-residual SQL expression for a given metric suffix.
    Used by the comparison views (vw_comparison_stablecoin_supply,
    vw_comparison_stablecoin_tokenholder_count, agg_comparison_chain_date) to
    derive circulating_<metric> as total - 5 named components.

    Args:
        metric_suffix: "supply_usd" or "supply_native" or "holders" — the suffix
        applied uniformly to total / bridged / treasury / premint / peg_stability /
        wrap_mint column families on the supply cubes.

    Emits:
        (
            total_<suffix>
            - coalesce(bridged_<suffix>, 0)
            - coalesce(treasury_<suffix>, 0)
            - coalesce(premint_<suffix>, 0)
            - coalesce(peg_stability_<suffix>, 0)
            - coalesce(wrap_mint_<suffix>, 0)
        )

    Single source of truth for the legacy-parity-comparison arm derivation. Aligns
    with `scrubbed_exclusion_contract_types()` (5 types) — each component maps to one
    canonical (contract_type, relationship_type) pair (see the dim's CLAUDE.md
    vocabulary). For the same canonical-pair set, `circulating = total - 5 components`
    is equivalent to the view's `is_circulating_for_this_token__scrubbed` boolean.

    A future 6th component lands by editing this macro + adding a new EXISTS clause to
    vw_evm_address_balances_enriched + adding columns to both cubes' aggregation. See
    documentation/decisions/2026-05-20-supply-holders-component-enumeration.md.
#}
(
    total_{{ metric_suffix }}
    - coalesce(bridged_{{ metric_suffix }}, 0)
    - coalesce(treasury_{{ metric_suffix }}, 0)
    - coalesce(premint_{{ metric_suffix }}, 0)
    - coalesce(peg_stability_{{ metric_suffix }}, 0)
    - coalesce(wrap_mint_{{ metric_suffix }}, 0)
)
{% endmacro %}
