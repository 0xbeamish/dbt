{{ config(
    alias="vw_migration_validation_a_c_agreement",
    materialized="view",
    database="CORE",
    schema="QUALITY_HUB",
    snowflake_warehouse="ANALYTICS_XL",
    tags=["quality_hub", "migration_validation"]
) }}

{#
    A↔C agreement bucket per (date, universe, chain) — surfaces drift between the
    legacy waterfall (A path) and the nextgen canonical pricing path (C path).

    Phase 1 SHAPE — DEFERRED to Bolton + Peter coordination per master plan §11 A5.

    Lens B §1.2 specified joining `LEGACY_PROD.fact_<chain>_stablecoin_metrics_all`
    to `gold_coingecko_daily_token_observations` at id-grain and computing the
    per-row agreement bucket. Peter's amendment A5 calls that re-implementation —
    the join logic already lives in `nextgen_dbt/macros/tests/test_compare_to_legacy.sql`.

    Recommended path (pending Peter sign-off in PR review):
      (a) Read elementary's `elementary_test_results` for invocations of the
          `compare_to_legacy` schema test against the relevant nextgen models
          (gold_coingecko_daily_token_observations, agg_daily_token_transfer_metrics).
      (b) If elementary's grain doesn't expose per-(date, universe, chain) buckets,
          fall back to Bolton's audit_findings persistence pattern (see the sibling
          vw_migration_validation_audit_findings stub) and adapt that shape.

    Phase 1 ships the contract scaffold so downstream models (agg_migration_validation_summary)
    can reference this view by name. The view returns zero rows until Bolton/Peter
    fix the join shape during review.

    Cross-ref: Master plan §11 A5; Lens B §1.2 + §1.5.
#}

select
    cast(null as date)    as block_date,
    cast(null as varchar) as universe,
    cast(null as varchar) as chain,
    cast(null as varchar) as agreement_bucket,
    cast(null as number)  as row_count,
    cast(null as float)   as agreement_rate
where 1 = 0
