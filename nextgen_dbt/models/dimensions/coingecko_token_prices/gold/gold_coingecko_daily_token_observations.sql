{% set lookback_days = get_lookback_days() %}

-- on_schema_change=append_new_columns set globally in dbt_project.yml (dimensions:)
{{ config(
    alias="daily_token_observations",
    materialized="incremental",
    unique_key=["coingecko_token_id", "price_date"],
    incremental_strategy="delete+insert",
    cluster_by=["price_date", "coingecko_token_id"],
    snowflake_warehouse="NEXT_GEN_XL",
    database="GOLD",
    schema="COINGECKO_TOKEN_PRICES",
    tags=["protect_from_full_refresh"],
    full_refresh=var("allow_full_refresh_coingecko", false),
    contract={"enforced": true},
    pre_hook="CREATE TEMPORARY TABLE IF NOT EXISTS _cg_correction_bridge (coingecko_token_id VARCHAR, price_date DATE)",
    incremental_predicates=[
        "(" ~ build_date_pred_filter(lookback_days, 'price_date') ~
        " OR (dbt_internal_dest.coingecko_token_id, dbt_internal_dest.price_date) "
        "IN (SELECT coingecko_token_id, price_date FROM _cg_correction_bridge))"
    ]
) }}

{#
    GOLD fact — `(coingecko_token_id, price_date)`. Published artifact with a
    contract (F1) and clustering for price_date pruning. Contract enforcement is
    the load-bearing promise to the 857 legacy macro consumers we're going to
    migrate in PR D.

    Passthrough from the Silver — the Silver does the dedup + override UNION +
    correction bridge. Gold provides the public schema, clustering, and contract.

    Predicate/INSERT window asymmetry (by design): the DELETE predicate carries a
    +1-day buffer (via `build_date_pred_filter`) while the INSERT CTE scans
    exactly `lookback_days`. The extra day is a safety margin documented in the
    macro; it does not over-delete because `delete+insert` is bounded by
    `unique_key IN (staging)`.

    Bridge propagation: the pred AND the SELECT both include the
    `_cg_correction_bridge` OR-clause so out-of-lookback corrections reach Gold
    at the same time they reach Silver. The bridge is materialised by Silver's
    pre-hook earlier in the same Silver→Gold dbt session (zero extra warehouse
    cost — Gold just reuses the temp table). The idempotent
    `CREATE TEMPORARY TABLE IF NOT EXISTS` pre-hook above is a correctness
    fallback for runs that target Gold in isolation (silver not in the same
    session): creates an empty bridge so the `IN (_cg_correction_bridge)`
    subquery stays evaluable. No-op when the session already has the table.
#}

select
    coingecko_token_id,
    price_date,
    price_usd,
    market_cap_usd,
    total_volume_usd,
    circulating_supply,
    total_supply,
    market_cap_rank,
    fully_diluted_valuation_usd,
    ath_usd,
    ath_observed_at,
    atl_usd,
    atl_observed_at,
    price_change_24h_usd,
    price_change_24h_ratio,
    high_24h_usd,
    low_24h_usd,
    price_observation_hash,
    source_system,
    source_table,
    coingecko_observed_at,
    extraction_at,
    row_created_at,
    current_timestamp::timestamp_ntz as row_updated_at
from {{ ref("silver_coingecko_daily_token_observations") }}
{% if is_incremental() %}
where {{ build_date_cte_filter('price_date', lookback_days=lookback_days) }}
    or (coingecko_token_id, price_date) in (
        select coingecko_token_id, price_date from _cg_correction_bridge
    )
{% endif %}
