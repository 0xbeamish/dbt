{#
    Post-hook: Delete orphan rows from a stablecoin metrics-mart cube after a contract
    is reclassified out of asset_class='stablecoin'.

    When gold_protocol_contracts reclassifies a contract from 'stablecoin' to anything else,
    existing rows in the cube target become orphans. The cube's v1 cheat filter
    (WHERE token_asset_class='stablecoin') means staging never contains rows for the
    reclassified contract — so dbt's delete+insert subquery (`unique_key IN staging`)
    cannot reach the orphan rows. This post-hook embeds an orphan-detection DELETE as
    EXECUTE IMMEDIATE SQL that runs inside Snowflake at post-hook time.

    Same pattern as cleanup_orphan_token_transfers (core/evm), adapted to the stablecoin
    dim and protocol_contracts SCD2 boundary semantic.

    CRITICAL: The DELETE is keyed by contract_address, scoped to the chains processed in
    this run via processed_chains. Dim-side filter restricts the orphan candidate set to
    the same chains; target-side filter (when target_has_chain_column=true) prunes the
    cluster key for cheap partition elimination. The two filters are redundant by design
    so a chainless cube target works the same way.

    The DELETE runs unconditionally (no pre-check). When the dim subquery returns 0
    contract_addresses (steady state), Snowflake resolves the IN clause to an empty set
    and the DELETE completes in <1s with no table scan.

    Note: Snowflake scripting variables use :var_name bind syntax in SQL statements within
    BEGIN/END blocks.

    Args:
        consumer_model:           Consumer-row id in CORE.REGISTRY.metadata_recency
                                  (e.g., 'transfer_metrics_chain_contract_transfer_type',
                                  'transfer_metrics_symbol').
        target_fqn:               Fully qualified name of the cube to clean
                                  (e.g., 'METRICS.EVM.daily_transfer_metrics_chain_contract_transfer_type').
                                  Hardcoded because ref() does not resolve inside
                                  EXECUTE IMMEDIATE.
        processed_chains:         List of chain names processed in this run (for watermark
                                  lookup AND DELETE scoping).
        target_has_chain_column:  bool, default true. Set to false on the chainless symbol-
                                  grain cubes (daily_transfer_metrics_symbol[_transfer_type])
                                  whose grain drops chain at GROUP BY because contract_address
                                  uniquely identifies a token cross-chain. The dim-side
                                  prev.chain filter still scopes the orphan candidate set,
                                  so chainless targets remain chain-correct.
        target_has_contract_address: bool, default true. Set to false on chain-grain cubes
                                  (daily_transfer_metrics_chain_asset_class[_transfer_type]) whose target
                                  schema has no contract_address column — the cube aggregates
                                  across all stablecoin contracts on a chain. When false, the
                                  macro emits a no-op SELECT and the DELETE is skipped
                                  entirely. Chain-grain reclassification handling falls back
                                  to the 7-day CTE lookback OR an explicit full-refresh; the
                                  cubes' header docstrings document the operational stance.

    Gating: skipped entirely when var('enable_stablecoin_detection', false) is false OR when
    target_has_contract_address is false (chain-grain). Either gate emits the same no-op
    SELECT so dbt's post-hook contract is preserved.
#}

{% macro cleanup_orphan_stablecoin_contracts(consumer_model, target_fqn, processed_chains=[], target_has_chain_column=true, target_has_contract_address=true) %}

{%- if var('enable_stablecoin_detection', false) and target_has_contract_address -%}

EXECUTE IMMEDIATE $$
DECLARE
    recency_ts TIMESTAMP_NTZ;
BEGIN
    -- Watermark lookup: same chain-scoped MIN() shape as run_stablecoin_detection.
    -- Reads CORE.REGISTRY.metadata_recency directly so the macro has no Jinja-time
    -- coupling to the additive-detection block.
    SELECT COALESCE(MIN(synced_through_ts), '1970-01-01'::TIMESTAMP_NTZ) INTO :recency_ts
    FROM CORE.REGISTRY.metadata_recency
    WHERE dimension_name = 'stablecoin_contracts'
      AND consumer_model = '{{ consumer_model }}'
      AND synced_through_ts > '1970-01-01'::TIMESTAMP_NTZ
      {%- if processed_chains | length > 0 %}
      AND {{ build_chain_in_clause(processed_chains) }}
      {%- endif %};

    -- Epoch guard: if no chain in scope has ever synced, there's no meaningful baseline
    -- to detect reclassifications against. Skip to avoid matching ALL historical rows.
    IF (:recency_ts = '1970-01-01'::TIMESTAMP_NTZ) THEN
        RETURN;
    END IF;

    -- Delete orphan rows where the dim reclassified contracts away from stablecoin.
    -- prev.is_current=FALSE and prev.effective_end_ts > recency_ts ensures only transitions
    -- newer than the watermark are caught; effective_end_ts < '9999-12-31' excludes the
    -- still-current sentinel row. When the subquery returns 0 contracts (steady state),
    -- Snowflake resolves the IN to an empty set and skips the table scan entirely.
    --
    -- COUPLING: hardcoded GOLD.PROTOCOLS_METADATA.protocol_contracts FQN must match the
    -- gold_protocol_contracts model config (database=GOLD, schema=PROTOCOLS_METADATA,
    -- alias=protocol_contracts). ref() does not resolve inside EXECUTE IMMEDIATE.
    DELETE FROM {{ target_fqn }}
    WHERE contract_address IN (
        SELECT DISTINCT prev.contract_address
        FROM GOLD.PROTOCOLS_METADATA.protocol_contracts prev
        INNER JOIN GOLD.PROTOCOLS_METADATA.protocol_contracts curr
            ON prev.artemis_chain_id = curr.artemis_chain_id
           AND prev.contract_address = curr.contract_address
           AND curr.is_current = TRUE
        WHERE prev.asset_class = 'stablecoin'
          AND curr.asset_class != 'stablecoin'
          AND prev.is_current = FALSE
          AND prev.effective_end_ts > :recency_ts
          AND prev.effective_end_ts < '9999-12-31'::TIMESTAMP_NTZ
          {%- if processed_chains | length > 0 %}
          AND {{ build_chain_in_clause(processed_chains, table_alias='prev') }}
          {%- endif %}
    )
    {%- if target_has_chain_column and processed_chains | length > 0 %}
      AND {{ build_chain_in_clause(processed_chains) }}
    {%- endif %};
END;
$$

{%- else -%}

SELECT 'orphan_stablecoin_cleanup_skipped — enable_stablecoin_detection={{ var("enable_stablecoin_detection", false) }} target_has_contract_address={{ target_has_contract_address }}' AS status

{%- endif -%}

{% endmacro %}
