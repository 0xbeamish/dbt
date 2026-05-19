{% macro scrubbed_exclusion_contract_types() %}
    {#-
        The `_scrubbed` flavor's `contract_type` IN-list for per-pair anti-join
        exclusion against `gold_protocol_contracts`. Half of the Option B
        two-filter pair (paired with `scrubbed_exclusion_relationship_types()`).

        Canonical source: `documentation/metrics/protocol_contracts_unified_design.md` §4.B / §6.A.
        v1 vocabulary post `peg_stability_mechanism` umbrella rename
        (pre-rename `'pegkeeper'`/`'psm'` collapsed under one value);
        `'wrapper'` included as forward-compat (not yet in dim accepted_values).

        Both filters must match for the anti-join to fire — defense-in-depth.
    -#}
    ('treasury', 'bridge', 'peg_stability_mechanism', 'premint', 'wrapper')
{% endmacro %}
