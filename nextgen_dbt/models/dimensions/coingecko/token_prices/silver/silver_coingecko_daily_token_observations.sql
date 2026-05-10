{% set lookback_days = get_lookback_days() %}

-- on_schema_change=append_new_columns set globally in dbt_project.yml (dimensions:)
{{ config(
    alias="coingecko_daily_token_observations",
    materialized="incremental",
    unique_key=["coingecko_token_id", "price_date"],
    incremental_strategy="delete+insert",
    cluster_by=["price_date", "coingecko_token_id"],
    snowflake_warehouse="NEXT_GEN_XL",
    database="SILVER",
    schema="COINGECKO_TOKEN_PRICES",
    tags=["protect_from_full_refresh"],
    full_refresh=var("allow_full_refresh_coingecko", false),
    pre_hook="{{ create_coingecko_correction_bridge('_cg_correction_bridge') }}",
    incremental_predicates=[
        "(" ~ build_date_pred_filter(lookback_days, 'price_date') ~
        " OR (dbt_internal_dest.coingecko_token_id, dbt_internal_dest.price_date) "
        "IN (SELECT coingecko_token_id, price_date FROM _cg_correction_bridge))"
    ]
) }}

{#
    Silver — composes the price feed + attribute rollup on a per-token date
    spine, applies per-attribute across-day rules, and emits the canonical
    daily fact at grain (coingecko_token_id, price_date) for Gold.

    Composition (per 2026-04-21 consensus synthesis + shape-b ratification):
      1. Date spine per token: `dbt_utils.date_spine` × distinct tokens, bounded
         per-token by (min_price_date, current_date). One row per
         (coingecko_token_id, price_date) within a token's active window
         (first_observed to current_date). In-window dates with no CoinGecko
         observation or override are dropped by the terminal
         `WHERE price_usd IS NOT NULL` filter (shape 'b' ratified 2026-04-21).
      2. LEFT JOIN `bronze_coingecko_daily_observations` (price feed).
      3. LEFT JOIN `bronze_coingecko_daily_attributes_rollup` (within-day
         attribute rollup — already one row per (token, day)).
      4. Overrides UNIONed as curated pre-feed prices (e.g. Ethereum 2015-07-29).
      5. All attribute columns are POINT-IN-TIME: whatever CoinGecko reported
         on that (token, price_date), NULL otherwise. No forward-fill. A
         consumer who wants a ratcheting ATH/ATL view can compute it in the
         query layer with a single LAST_VALUE IGNORE NULLS window.
           Attributes: total_supply, market_cap_rank, fully_diluted_valuation_usd,
           ath_usd, ath_observed_at, atl_usd, atl_observed_at,
           price_change_24h_usd, price_change_24h_ratio, high_24h_usd,
           low_24h_usd.

    Hashes:
      - `price_feed_hash` passed through from bronze price — used by bridge.
      - `rollup_hash` passed through from attribute rollup — used by bridge.
      - `price_observation_hash` (canonical, consumer-facing) is md5 over all
        15 measure columns POST-rules. Exposed via Gold.

    Terminal filter + gap days: `source_system = 'gap_fill'` exists only in the
    intermediate `joined` CTE — the final output filters `WHERE price_usd IS
    NOT NULL`, so no gap_fill rows ever materialize in the silver table.
    Legacy-parity shape (~11.6M rows matching
    `fact_coingecko_token_date_adjusted_gold`).
#}

with bronze_price as (
    select
        coingecko_token_id,
        price_date,
        price_usd,
        market_cap_usd,
        total_volume_usd,
        circulating_supply,
        price_feed_hash,
        extraction_at,
        coingecko_observed_at,
        source_system,
        source_table
    from {{ ref("bronze_coingecko_daily_observations") }}
    {% if is_incremental() %}
    where {{ build_date_cte_filter('price_date', lookback_days=lookback_days) }}
        or (coingecko_token_id, price_date) in (
            select coingecko_token_id, price_date from _cg_correction_bridge
        )
    {% endif %}
),

attribute_rollup as (
    select
        coingecko_token_id,
        observation_date,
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
        rollup_hash
    from {{ ref("bronze_coingecko_daily_attributes_rollup") }}
    {% if is_incremental() %}
    where {{ build_date_cte_filter('observation_date', lookback_days=lookback_days) }}
        or (coingecko_token_id, observation_date) in (
            select coingecko_token_id, price_date from _cg_correction_bridge
        )
    {% endif %}
),

override_rows as (
    {#
        Scope override reads to the lookback window on incremental, mirroring
        `bronze_price` and `attribute_rollup` above. Without this, the seed's
        pre-lookback rows (e.g. the ethereum 2015-07-29 genesis override) enter
        staging every run, while the DELETE predicate only covers the 3-day
        lookback — producing duplicate rows at (coingecko_token_id, price_date)
        for each override row outside the window. Out-of-window seed changes
        propagate via the correction bridge (same idiom as bronze_price).
    #}
    select
        lower(coingecko_id)                            as coingecko_token_id,
        date                                           as price_date,
        price                                          as price_usd,
        source                                         as source_table
    from {{ ref("coingecko_price_overrides_seed") }}
    {% if is_incremental() %}
    where {{ build_date_cte_filter('date', lookback_days=lookback_days) }}
        or (lower(coingecko_id), date) in (
            select coingecko_token_id, price_date from _cg_correction_bridge
        )
    {% endif %}
),

realtime_yesterday_today_unioned as (
    {#
        Realtime UNION-fallback for yesterday + today (#4229).

        `bronze_coingecko_daily_observations` reads `bronze_coingecko_historical_metrics_date_adjusted`,
        which is structurally capped at today − 2 because of CoinGecko's T+1 daily-endpoint
        convention plus this project's date-shift. The realtime path
        (`bronze_coingecko_prices_yesterday` / `_today`) carries the missing dates by
        snapshotting `/coins/markets` at extraction time and assigning the snapshot to
        yesterday or today — same pattern PR #4190 used to rescue bridged-variant
        coverage on the OLD silver (`silver_coingecko_token_unified`).

        Column-name adapters (Bolton-strict per F2): `date` -> `price_date`,
        `coingecko_id` -> `coingecko_token_id`, `price` -> `price_usd`,
        `coingecko_timestamp_ms` -> `coingecko_observed_at` (TIMESTAMP_NTZ via the
        same `to_timestamp_ntz(... / 1000)` cast `bronze_coingecko_daily_observations`
        applies).

        Each underlying realtime bronze accumulates one row per `(coingecko_id, target_date)`
        pair; the same target date can appear in BOTH `_yesterday` (today's run assigns
        date=today−1) AND `_today` (yesterday's run assigned date=today−1). The CTE chain
        below dedupes via an explicit ROW_NUMBER subquery (was QUALIFY at outer-CTE level
        in #4233; that pattern silently failed when the inner UNION ALL produced two rows
        with identical `coingecko_timestamp_ms`, leaving 2 dupe rows per overlapping date —
        ~556K dupe pairs in production silver).
    #}
    {#
        INCREMENTAL FILTER (#4233 regression fix follow-up): mirror the
        lookback + correction-bridge filter applied to bronze_price /
        attribute_rollup / override_rows above. Both
        bronze_coingecko_prices_yesterday and bronze_coingecko_prices_today
        are themselves merge-incremental tables that ACCUMULATE one row per
        (coingecko_id, target_date) per run — they keep historical
        "yesterday" / "today" snapshots indefinitely. Without this filter,
        every silver run pulled the entire history of those tables in,
        which then anchored token_date_bounds.first_date back to the
        earliest realtime snapshot per token. token_date_spine then emitted
        out-of-lookback dates into staging; delete+insert deleted only
        the lookback window but inserted historical-date rows on top of
        existing target rows — producing 665K+ (coingecko_token_id,
        price_date) duplicates accumulating in
        silver_coingecko_daily_token_observations.

        Aligning the realtime filter to the standard lookback window
        keeps staging dates within the delete+insert predicate, so old
        target rows are properly replaced rather than duplicated.
    #}
    select
        lower(coingecko_id)                                  as coingecko_token_id,
        date                                                 as price_date,
        price                                                as price_usd,
        extraction_date::timestamp_ntz                       as extraction_at,
        to_timestamp_ntz(coingecko_timestamp_ms / 1000)      as coingecko_observed_at,
        coingecko_timestamp_ms,
        source_table
    from {{ ref("bronze_coingecko_prices_yesterday") }}
    {% if is_incremental() %}
    where {{ build_date_cte_filter('date', lookback_days=lookback_days) }}
        or (lower(coingecko_id), date) in (
            select coingecko_token_id, price_date from _cg_correction_bridge
        )
    {% endif %}

    union all

    select
        lower(coingecko_id),
        date,
        price,
        extraction_date::timestamp_ntz,
        to_timestamp_ntz(coingecko_timestamp_ms / 1000),
        coingecko_timestamp_ms,
        source_table
    from {{ ref("bronze_coingecko_prices_today") }}
    {% if is_incremental() %}
    where {{ build_date_cte_filter('date', lookback_days=lookback_days) }}
        or (lower(coingecko_id), date) in (
            select coingecko_token_id, price_date from _cg_correction_bridge
        )
    {% endif %}
),

realtime_yesterday_today as (
    {#
        Explicit ROW_NUMBER dedup on the realtime UNION. Picks the freshest snapshot per
        (coingecko_token_id, price_date) by descending `coingecko_timestamp_ms`, with
        `source_table` as the deterministic tiebreaker for ties (the prior-CTE-level QUALIFY
        approach failed silently on identical timestamps; this materializes the row pick
        before the LEFT JOIN to guarantee 1 row per (token, date) on the realtime side).
    #}
    select
        coingecko_token_id,
        price_date,
        price_usd,
        extraction_at,
        coingecko_observed_at,
        source_table
    from (
        select
            r.*,
            row_number() over (
                partition by coingecko_token_id, price_date
                order by coingecko_timestamp_ms desc nulls last,
                         source_table desc
            ) as rn
        from realtime_yesterday_today_unioned r
    )
    where rn = 1
),

date_spine_full as (
    {{ dbt_utils.date_spine(
        datepart="day",
        start_date="cast('2013-04-28' as date)",
        end_date="dateadd(day, 1, current_date)"
    ) }}
),

token_date_bounds as (
    {#
        Per-token spine bounds — earliest observation date per token across the
        price feed, override seed, and realtime UNION-fallback. Attribute-only
        rows (no corresponding price) are deliberately excluded; they'd produce
        spine rows that the terminal `where price_usd is not null` filter drops
        anyway.

        Including `realtime_yesterday_today` in the bounds covers tokens that
        have ONLY realtime coverage (e.g. bridged variants present in
        `/coins/markets` but absent from the daily endpoint, post-#4190).
        Without this, those tokens would never enter the spine and their
        yesterday/today realtime rows would be dropped.
    #}
    select
        coingecko_token_id,
        min(earliest_date) as first_date
    from (
        select coingecko_token_id, price_date as earliest_date from bronze_price
        union all
        select coingecko_token_id, price_date as earliest_date from override_rows
        union all
        select coingecko_token_id, price_date as earliest_date from realtime_yesterday_today
    )
    group by 1
),

token_date_spine as (
    {#
        Per-token bounded spine (Slydell cost-review shape b, Chris-ratified):
        join each token to the subset of date_spine_full between its first
        observation and current_date. Legacy-parity ~11.6M rows vs the global
        spine's ~23-38M, most of which were pre-existence NULL-price rows.
        On incremental runs, bronze_price is already lookback-scoped, so
        first_date sits inside the lookback window and the spine stays bounded.
    #}
    select
        b.coingecko_token_id,
        ds.date_day as price_date
    from token_date_bounds b
    join date_spine_full ds
        on ds.date_day >= b.first_date
       and ds.date_day <= current_date
),

joined as (
    select
        s.coingecko_token_id,
        s.price_date,
        {#
            Coalesce order: historical -> realtime -> override.
              - historical (bronze_price) wins when CG's daily endpoint covers the date.
              - realtime fills the T+1-cap gap for yesterday + today (#4229).
              - override fills genuinely-uncovered dates (e.g. ETH 2015 genesis).
            Realtime is gap-fill only and never overrides a present historical value
            — preserving the raw-daily principle from the decision doc 2026-05-01.
            Attributes (market_cap_usd, total_volume_usd, circulating_supply,
            FDV/ATH/ATL/etc.) come from historical + attribute_rollup only — the
            realtime bronze does not carry per-attribute breakdowns. NULL on
            yesterday + today for those columns is the honest answer until the
            daily endpoint catches up.
        #}
        coalesce(bp.price_usd, rt.price_usd, o.price_usd)            as price_usd,
        bp.market_cap_usd,
        bp.total_volume_usd,
        bp.circulating_supply,
        ar.total_supply,
        ar.market_cap_rank,
        ar.fully_diluted_valuation_usd,
        ar.ath_usd,
        ar.ath_observed_at,
        ar.atl_usd,
        ar.atl_observed_at,
        ar.price_change_24h_usd,
        ar.price_change_24h_ratio,
        ar.high_24h_usd,
        ar.low_24h_usd,
        bp.price_feed_hash,
        ar.rollup_hash,
        coalesce(bp.extraction_at, rt.extraction_at)                 as extraction_at,
        coalesce(bp.coingecko_observed_at, rt.coingecko_observed_at) as coingecko_observed_at,
        {#
            Three arms — gap-day spine rows (none of historical / realtime /
            override) get NULL here and are dropped by the terminal
            `where price_usd is not null`.
        #}
        case
            when o.coingecko_token_id is not null then 'override_seed'
            when bp.coingecko_token_id is not null then bp.source_system
            when rt.coingecko_token_id is not null then 'coingecko_api'
        end                                            as source_system,
        case
            when o.coingecko_token_id is not null then o.source_table
            when bp.coingecko_token_id is not null then bp.source_table
            when rt.coingecko_token_id is not null then rt.source_table
        end                                            as source_table
    from token_date_spine s
    left join bronze_price bp
        on s.coingecko_token_id = bp.coingecko_token_id
        and s.price_date         = bp.price_date
    left join attribute_rollup ar
        on s.coingecko_token_id = ar.coingecko_token_id
        and s.price_date         = ar.observation_date
    left join realtime_yesterday_today rt
        on s.coingecko_token_id = rt.coingecko_token_id
        and s.price_date         = rt.price_date
    left join override_rows o
        on s.coingecko_token_id = o.coingecko_token_id
        and s.price_date         = o.price_date
)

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
    price_feed_hash,
    rollup_hash,
    md5(concat_ws('|',
        coalesce(round(price_usd, 10)::varchar, ''),
        coalesce(round(market_cap_usd, 2)::varchar, ''),
        coalesce(round(total_volume_usd, 2)::varchar, ''),
        coalesce(round(circulating_supply, 6)::varchar, ''),
        coalesce(round(total_supply, 6)::varchar, ''),
        coalesce(market_cap_rank::varchar, ''),
        coalesce(round(fully_diluted_valuation_usd, 2)::varchar, ''),
        coalesce(round(ath_usd, 10)::varchar, ''),
        coalesce(ath_observed_at::varchar, ''),
        coalesce(round(atl_usd, 10)::varchar, ''),
        coalesce(atl_observed_at::varchar, ''),
        coalesce(round(price_change_24h_usd, 10)::varchar, ''),
        coalesce(round(price_change_24h_ratio, 10)::varchar, ''),
        coalesce(round(high_24h_usd, 10)::varchar, ''),
        coalesce(round(low_24h_usd, 10)::varchar, '')
    ))                                                   as price_observation_hash,
    source_system,
    source_table,
    coingecko_observed_at,
    extraction_at,
    current_timestamp::timestamp_ntz                     as row_created_at,
    current_timestamp::timestamp_ntz                     as row_updated_at
from joined
{#
    Legacy-parity filter (Chris-ratified shape b): drop any within-window row
    whose price never landed. The per-token bounded spine already eliminates
    pre-existence NULL-price rows; this catches the edge case of a token whose
    lookback window contains a spine slot with no CoinGecko observation.
#}
where price_usd is not null
{#
    Defensive row-level dedup at silver output (#4233 regression fix). Even with the
    realtime CTE deduped via the explicit ROW_NUMBER subquery above, a defensive
    QUALIFY at silver output guarantees the model's `unique_key=("coingecko_token_id",
    "price_date")` invariant holds regardless of any future upstream dupe source
    (bronze_price, attribute_rollup, override_rows, or any new LEFT JOIN that gets
    added). Order:
      - prefer override-source rows (rare; ETH genesis only today)
      - then historical-source rows (CG daily endpoint)
      - then realtime rows (T+1 gap fill)
      - tiebreaker: most recent extraction_at
    The COALESCE order in the joined CTE already picked the right price; this QUALIFY
    just removes any duplicate rows that the LEFT JOIN fan-out may have produced.
#}
qualify row_number() over (
    partition by coingecko_token_id, price_date
    order by
        case source_system
            when 'override_seed' then 0
            when 'coingecko_api' then 1
            else 2
        end,
        case source_table
            when 'bronze_coingecko_historical_metrics_date_adjusted' then 0
            else 1
        end,
        extraction_at desc nulls last
) = 1
