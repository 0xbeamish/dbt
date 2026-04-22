{{
    config(
        tags=['legacy_comparison', 'legacy_comparison_coingecko'],
        enabled=var('run_legacy_comparison', false),
        snowflake_warehouse='NEXT_GEN_XL',
        severity='warn'
    )
}}

{#
    Layer B drift test — nextgen `gold_coingecko_daily_token_observations`
    vs the legacy pricing contract exposed by
    `macros/coingecko/get_multiple_coingecko_price_with_latest_by_ids.sql`
    (lines 30-58) and its single-id siblings (`get_coingecko_price_with_latest`,
    `get_coingecko_price_with_current_day`).

    Why this isn't a macro invocation: `artemis_nextgen` (this project) can't
    import macros from `artemis_dbt` (root). The legacy macros are thin
    wrappers around `fact_coingecko_token_date_adjusted_gold` (historical) and
    `fact_coingecko_token_realtime_data` (today/yesterday fallback). Since we
    scope to historical dates only, the macro-contract reduces to a direct
    SELECT from `fact_coingecko_token_date_adjusted_gold` via
    `source('LEGACY_PROD', ...)` — same pattern as the 18 per-chain
    `compare_*_stablecoin_volume.sql` tests.

    Scope:
      - 30-day historical lookback (F7).
      - Excludes today + yesterday — legacy pulls realtime for those dates,
        nextgen is T+1-shifted off the historical feed. The UNION realtime
        branch doesn't apply to the scoped window.
      - Tolerance: 0.001 USD OR 0.1% relative.
      - Token set: majors + L1/L2 natives + select stables.

    Gated by `run_legacy_comparison: true`. Severity warn — divergence is not
    a merge blocker. Legacy's NOT-IN freeze means some historical corrections
    never propagated; nextgen carries the corrected values. Signal is
    magnitude + universality of diffs.
#}

{% set target_ids = [
    'bitcoin',
    'ethereum',
    'solana',
    'avalanche-2',
    'polygon-pos',
    'arbitrum',
    'optimism',
    'tether',
    'usd-coin',
    'dai'
] %}

with legacy as (
    -- Mirrors historical branch of get_multiple_coingecko_price_with_latest_by_ids
    -- (macros/coingecko/get_coingecko_price_with_latest.sql, lines 30-41).
    select
        date,
        coingecko_id,
        shifted_token_price_usd as legacy_price
    from {{ source('LEGACY_PROD', 'fact_coingecko_token_date_adjusted_gold') }}
    where coingecko_id in (
            {%- for cid in target_ids -%}
            '{{ cid }}'{%- if not loop.last -%},{%- endif -%}
            {%- endfor -%}
        )
      and date >= current_date - 30
      and date < current_date - 1
),

nextgen as (
    select
        price_date as date,
        coingecko_token_id as coingecko_id,
        price_usd as nextgen_price
    from {{ ref('gold_coingecko_daily_token_observations') }}
    where coingecko_token_id in (
            {%- for cid in target_ids -%}
            '{{ cid }}'{%- if not loop.last -%},{%- endif -%}
            {%- endfor -%}
        )
      and price_date >= current_date - 30
      and price_date < current_date - 1
),

paired as (
    select
        coalesce(l.date, n.date) as date,
        coalesce(l.coingecko_id, n.coingecko_id) as coingecko_id,
        l.legacy_price,
        n.nextgen_price,
        case
            when l.legacy_price is null or n.nextgen_price is null then null
            else abs(l.legacy_price - n.nextgen_price)
        end as abs_diff,
        case
            when l.legacy_price is null or n.nextgen_price is null then null
            when greatest(l.legacy_price, n.nextgen_price) = 0 then 0
            else abs(l.legacy_price - n.nextgen_price)
                 / greatest(l.legacy_price, n.nextgen_price)
        end as rel_diff
    from legacy l
    full outer join nextgen n
        on l.date = n.date
       and l.coingecko_id = n.coingecko_id
)

select *
from paired
where legacy_price is null
   or nextgen_price is null
   or (abs_diff > 0.001 and rel_diff > 0.001)
