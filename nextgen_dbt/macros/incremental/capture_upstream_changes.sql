{% macro capture_upstream_changes(hash_column='source_row_hash', source_cte='source') %}
{#-
  ============================================================================
  capture_upstream_changes — RAW-layer change-preservation filter
  ============================================================================

  WHAT IT DOES
  ------------
  Emits a `WHERE NOT EXISTS (...)` clause that, in incremental runs, drops
  source rows whose content hash already exists in the target table. Source
  rows that are genuinely new — either new keys (e.g., a new address) OR
  existing keys whose content has changed (e.g., the upstream provider
  reclassified address 0xabc from `uniswap_v2` to `uniswap_v3`) — pass
  through and get appended with a fresh `ingested_at`.

  Use at the bottom of any append-only RAW model that maintains a content
  hash on every row.

  WHY IT EXISTS — THE PROBLEM IT SOLVES
  -------------------------------------
  Upstream providers periodically re-extract or re-snapshot data. Without
  this filter, you have two bad options:

    1. Pure append (no dedup)        → every re-extraction creates duplicates,
                                       row counts balloon over time.
    2. delete+insert by date column  → re-extractions REPLACE the partition.
                                       If the provider mutated content for
                                       an existing key inside that window,
                                       the prior version is silently lost.
                                       Downstream layers can never reconstruct
                                       the change history.

  This filter gives both correctness properties at once:

    - IDEMPOTENT  — identical re-ingestions (same content hash) are dropped,
                    so re-runs don't duplicate rows.
    - LOSSLESS    — when upstream mutates an existing key, the new content
                    has a different hash, so it's appended alongside the old
                    row. RAW becomes the audit trail; downstream SCD2 layers
                    can reconstruct the timeline.

  THE FILTER IS HALF OF A PATTERN
  -------------------------------
  The model must also be configured with `incremental_strategy="append"` and
  must compute the content hash inside its `source` CTE. This macro is the
  gatekeeper that decides which source rows are allowed through; dbt's
  append strategy is what actually persists them to the target.

  USAGE
  -----
      {{ config(
          materialized="incremental",
          incremental_strategy="append",
          ...
      ) }}

      with source as (
          select
              <columns>,
              md5(concat_ws('|', <content columns>)) as source_row_hash,
              current_timestamp::timestamp_ntz as ingested_at
          from {{ source(...) }}
          where <optional date predicate to bound the source-side scan>
      )

      select * from source
      {{ capture_upstream_changes() }}

  WHAT IT EMITS (incremental runs only)
  -------------------------------------
      where not exists (
          select 1 from {{ this }} t
          where t.<hash_column> = <source_cte>.<hash_column>
      )

  On the first run / `--full-refresh`, `is_incremental()` is false and the
  macro emits nothing — all source rows go straight in.

  PERFORMANCE NOTE
  ----------------
  The NOT EXISTS subquery has no predicate on `{{ this }}`, so it scans the
  full target table. For RAW tables in the 100M+ row range, pair this macro
  with a source-side date predicate to bound the source set; the target-side
  scan cost is the trade-off for content-deduped append-only semantics. If
  the target-side cost becomes prohibitive, cluster the target on the hash
  column to make the existence check cheaper.

  ARGS
  ----
    hash_column  Name of the content-hash column present on both `source_cte`
                 and `{{ this }}`. (default: 'source_row_hash')

    source_cte   Alias of the upstream CTE being filtered. The macro emits
                 `<source_cte>.<hash_column>` on the source side of the
                 NOT EXISTS join. (default: 'source')
#}
    {% if is_incremental() %}
    where not exists (
        select 1 from {{ this }} t
        where t.{{ hash_column }} = {{ source_cte }}.{{ hash_column }}
    )
    {% endif %}
{% endmacro %}
