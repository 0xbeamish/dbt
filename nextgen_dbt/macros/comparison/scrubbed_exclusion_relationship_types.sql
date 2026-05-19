{% macro scrubbed_exclusion_relationship_types() %}
    {#-
        The `_scrubbed` flavor's `relationship_type` IN-list for per-pair
        anti-join exclusion against `gold_protocol_contracts_token_relationships`.
        Half of the Option B two-filter pair (paired with
        `scrubbed_exclusion_contract_types()`).

        Canonical source: `documentation/metrics/protocol_contracts_unified_design.md` §4.B / §6.A.
        v1 vocabulary — `_held` / `_lock` / `_mint` suffixes encode
        circulation-status as excluded under `_scrubbed`;
        `token_collateral_circulating` is deliberately NOT in the list
        (the MakerDAO USDC PSM case stays circulating).

        Both filters must match for the anti-join to fire — defense-in-depth.
    -#}
    ('token_issuer_held', 'token_bridge_lock', 'token_wrap_mint')
{% endmacro %}
