{% macro crypto_excluded_metrics() %}
{#
    Single source of truth for the protocol-domain metric exclusion list
    used by the insights flag system.

    Why these are excluded:
      - Supply / staking / token accounting metrics (CIRCULATING_SUPPLY_NATIVE,
        TOTAL_STAKED_NATIVE, etc.) move on issuance/burn schedules, not on
        user activity, so streak/ATH/ATL signals on them are misleading.
      - Stablecoin-specific metrics (STABLECOIN_TOTAL_SUPPLY, DEDUPED_STABLECOIN_*)
        are emitted on protocol rows for some entities; we route those through
        the stablecoin_per_chain domain instead.
      - Social / discovery metrics (TWITTER_FOLLOWERS, TOKEN_HOLDER_COUNT)
        change for reasons unrelated to product traction.
      - BLOCK_COUNT is monotonic — no useful signal.

    Used by agg_all_time_high, agg_all_time_low, agg_extreme_period_data,
    and agg_trend_period_data. Keeping them aligned through a single macro
    prevents the misalignment bug where ATH/ATL emitted flags for metrics
    whose bucketed sparklines didn't exist.

    Emits a SQL fragment (a `(VALUES ...) ` table expression) intended to
    be referenced like:
        WHERE METRIC_NAME NOT IN (SELECT column1 FROM {{ crypto_excluded_metrics() }})
#}
(VALUES
    ('BLOCK_COUNT'),
    ('TWITTER_FOLLOWERS'),
    ('CIRCULATING_SUPPLY_NATIVE'),
    ('OUTSTANDING_SUPPLY_NATIVE'),
    ('TOTAL_SUPPLY_NATIVE'),
    ('TOTAL_STAKED_NATIVE'),
    ('TOTAL_STAKED'),
    ('STABLECOIN_TOTAL_SUPPLY'),
    ('STABLECOIN_TOTAL_SUPPLY_ADJUSTED'),
    ('DEDUPED_STABLECOIN_TRANSFER_VOLUME'),
    ('TOKEN_HOLDER_COUNT'),
    ('BURNS_NATIVE'),
    ('NEW_USDC_ACCOUNTS'),
    ('LOCKED_SUPPLY_NATIVE'),
    ('TOTAL_ISSUANCE_NATIVE'),
    ('STABLECOIN_MC')
)
{% endmacro %}
