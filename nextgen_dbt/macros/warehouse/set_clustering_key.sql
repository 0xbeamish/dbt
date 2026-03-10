{#
  Set Clustering Key Post-hook

  Registers a clustering key on the table via ALTER TABLE instead of dbt's
  built-in cluster_by config. This avoids the implicit ORDER BY that dbt adds
  to CTAS statements when cluster_by is set, which causes massive memory
  spillage on large tables (50B+ rows).

  Snowflake's Automatic Clustering service then maintains the clustering
  in the background by incrementally reorganizing micro-partitions — no
  global sort needed.

  Usage in model config:
    {{ config(
        post_hook=[set_clustering_key(['artemis_chain_id', 'block_date'])],
        ...
    ) }}

  Replaces:
    {{ config(
        cluster_by=["artemis_chain_id", "block_date"],
        ...
    ) }}

  Why:
  - cluster_by adds ORDER BY to CTAS → global sort → spillage on large tables
  - ALTER TABLE CLUSTER BY registers the key without sorting
  - Automatic Clustering handles organization incrementally (no memory pressure)
  - Incremental MERGE is unaffected (ORDER BY only applies to staged delta)
  - Trade-off: table is not optimally clustered immediately after full-refresh;
    Automatic Clustering catches up within hours

  See: https://discourse.getdbt.com/t/snowflake-cluster-keys-in-dbt-learnings-and-thoughts/4922
#}

{% macro set_clustering_key(columns) %}
    ALTER TABLE {{ this }} CLUSTER BY ({{ columns | join(', ') }})
{% endmacro %}
