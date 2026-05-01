{#
    Post-hook: Delete orphan rows from token_transfers after reclassification.

    When events are reclassified away from event_category = 'token_transfer',
    existing rows in the target table become orphans. dbt's delete+insert can't
    reach them because the unique_key subquery only includes partitions present
    in staging — and staging has zero rows for reclassified events (the dim join
    filters them out).

    This post-hook embeds the orphan detection query as EXECUTE IMMEDIATE SQL
    that runs inside Snowflake at post-hook time. This is necessary because
    dbt compiles post_hook strings at parse time (execute = False), so Jinja
    variables from execute blocks aren't available. Same pattern as
    update_metadata_recency.

    PRE-RUN WATERMARK (issue #4193):
      The orphan window depends on the watermark from BEFORE this run — the
      same value detection used. Reading metadata_recency at post-hook time
      is order-dependent: if `update_metadata_recency` runs first in the
      post_hook list, it advances synced_through_ts and this macro reads the
      AFTER value, computing the wrong window. (Functionally OK today because
      the orphan filter only widens across watermark advances, but semantically
      wrong relative to documented intent.)

      Fix: the consuming model materializes a session temp table
      (`_tt_pre_run_recency` by default) in Phase 1b that snapshots the
      pre-update watermark. This macro reads the snapshot, not metadata_recency
      directly. Decouples correctness from post-hook ordering. See
      `create_pre_run_recency_bridge` for the writer side.

    CRITICAL: The DELETE uses artemis_event_id (not topic_0) because a single
    topic_zero can map to multiple artemis_event_ids via indexed_topic_count.
    For example, 0xddf252... (Transfer) has variants for indexed_topic_count
    0, 1, 2, 3 — only itc=2 (ERC-20) is token_transfer. Using topic_0 would
    delete ALL variants including legitimate token_transfer rows.

    CRITICAL: When processed_chains is set, the DELETE is scoped by chain to
    match only the chains processed in this run. This prevents a per-chain run
    from deleting orphan rows across all chains, and enables Snowflake to prune
    partitions via the cluster key (artemis_chain_id, block_date).

    The DELETE runs unconditionally (no pre-check). When the dim subquery
    returns 0 artemis_event_ids, Snowflake resolves the IN clause to an empty
    set and the DELETE completes in <1s with no table scan.

    Note: Snowflake scripting variables use :var_name bind syntax in SQL
    statements within BEGIN/END blocks.

    Args:
        consumer_model: Consumer model name in metadata_recency (e.g., 'token_transfers')
            — kept for symmetry with update_metadata_recency, even though the
            watermark is now read from the bridge temp table.
        processed_chains: List of chain names processed in this run (for DELETE
            scoping; bridge already pre-filtered the watermark by chain).
        pre_run_recency_table: Session temp table written by
            `create_pre_run_recency_bridge`. Default '_tt_pre_run_recency'.

    See issues #3581 Finding 3, #4193.
#}

{% macro cleanup_orphan_token_transfers(consumer_model, processed_chains=[], pre_run_recency_table='_tt_pre_run_recency') %}

{#- Orphan cleanup is gated behind enable_event_detection. Orphans arise from dim
    reclassifications, which are only acted on during detection runs. When detection
    is off, orphan cleanup is skipped to stay consistent with the frozen watermark.
    The pre-run recency bridge is gated by the same flag, so the temp table only
    exists when this branch fires. -#}
{%- if var('enable_event_detection', false) -%}

EXECUTE IMMEDIATE $$
DECLARE
    recency_ts TIMESTAMP_NTZ;
BEGIN
    -- Read the pre-run watermark from the bridge temp table populated by
    -- create_pre_run_recency_bridge in the consuming model's Phase 1b. This is
    -- the same value detection used, regardless of where this post-hook sits
    -- relative to update_metadata_recency in the post_hook list.
    SELECT recency_ts INTO :recency_ts FROM {{ pre_run_recency_table }};

    -- Epoch guard: if this consumer has never synced, there's no meaningful baseline
    -- to detect reclassifications against. Skip to avoid matching ALL historical rows.
    IF (:recency_ts = '1970-01-01'::TIMESTAMP_NTZ) THEN
        RETURN;
    END IF;

    -- Delete orphan rows where the dim reclassified events away from token_transfer.
    -- When the subquery returns 0 artemis_event_ids (steady state), Snowflake
    -- resolves the IN to an empty set and skips the table scan entirely (<1s).
    {# COUPLING: Hardcoded FQN must match model config (database=GOLD, schema=EVM,
       alias=token_transfers). ref() does not resolve inside EXECUTE IMMEDIATE. #}
    DELETE FROM GOLD.EVM.token_transfers
    WHERE artemis_event_id IN (
        SELECT DISTINCT prev.artemis_event_id
        FROM GOLD.EVENTS_METADATA.events prev
        INNER JOIN GOLD.EVENTS_METADATA.events curr
            ON prev.artemis_event_id = curr.artemis_event_id
            AND curr.is_current = TRUE
        WHERE prev.event_category = 'token_transfer'
          AND curr.event_category != 'token_transfer'
          AND prev.is_current = FALSE
          AND prev.effective_end_ts > :recency_ts
          AND prev.effective_end_ts < '9999-12-31'::TIMESTAMP_NTZ
    )
    {%- if processed_chains | length > 0 %}
      AND chain IN ({{ "'" ~ (processed_chains | join("', '")) ~ "'" }})
    {%- endif %};
END;
$$

{%- else -%}

SELECT 'orphan_cleanup_skipped — enable_event_detection is false' as status

{%- endif -%}

{% endmacro %}
