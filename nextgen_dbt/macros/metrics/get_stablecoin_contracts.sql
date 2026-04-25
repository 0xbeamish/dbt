{% macro get_stablecoin_contracts(chain_name) %}
    {#-
        Returns a SELECT that yields the lowercased contract_address universe of
        currently-classified stablecoins on `chain_name`. Drives the parity-test contract
        scope (replaces the hard-coded inline arrays in the legacy compare_*_stablecoin_volume.sql
        files) so the parity surface tracks dim updates without test-file edits.

        Per plan §1.7 step 2 (2026-04-22-metrics-mart-v1.md). Companion macro to
        compare_stablecoin_volume_for_branch — every parity test embeds the SELECT in an
        IN-subquery against the cube / labeled view.

        Lowercasing matches the labeled-view + cube address discipline (Bronze guarantees
        lowercase on amount-bearing rows). is_current=TRUE pins to the live SCD2 row;
        universe-drift between this macro and legacy is reported separately by
        nextgen_dbt/tests/metrics/stablecoin_universe_drift.sql (§1.7 step 6 / Bolton SA4).
    -#}
    select lower(contract_address) as contract_address
    from {{ ref('gold_protocol_contracts') }}
    where chain = '{{ chain_name }}'
      and asset_class = 'stablecoin'
      and is_current = true
{% endmacro %}
