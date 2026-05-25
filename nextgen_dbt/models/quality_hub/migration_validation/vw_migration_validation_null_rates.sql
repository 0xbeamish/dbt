{{ config(
    alias="vw_migration_validation_null_rates",
    materialized="view",
    database="CORE",
    schema="QUALITY_HUB",
    snowflake_warehouse="NEXTGEN_EVM_XL",
    tags=["quality_hub", "migration_validation"]
) }}

{#
    NULL fraction by chain for each tracked column on the labeled-transfer source.
    The token_symbol NULL pattern is the #4240 signature.

    Source: vw_evm_token_transfers_labeled (row-grain) — has both amount_usd and
    token_symbol exposed. The cube `agg_daily_evm_transfer_metrics_chain_contract_transfer_type` carries
    transfer_volume_usd as a SUM, so its NULL signal is non-meaningful at cube grain
    (a partition with a single non-NULL row would mask underlying NULLs); track the
    pre-sum amount_usd column on the labeled view instead.

    Phase 1 scope: stablecoin asset class only — matches the rest of the
    migration_validation family's universe. Trailing 30 days for hub-app drill-down;
    summary roll-up consumes only the latest day.

    Grain: (block_date, source, column_name, chain).

    Cross-ref: Lens B §1.2 row 3, master plan §11.
#}

with agg as (
    select
        block_date,
        chain,
        count(*) as row_count,
        sum(case when amount_usd is null    then 1 else 0 end) as amount_usd,
        sum(case when token_symbol is null  then 1 else 0 end) as token_symbol
    from {{ ref('vw_evm_token_transfers_labeled') }}
    where block_date >= dateadd('day', -30, current_date)
      and token_asset_class = 'stablecoin'
    group by 1, 2
)

select
    block_date,
    'vw_evm_token_transfers_labeled' as cube,
    -- Snowflake UNPIVOT yields uppercase identifiers by default; lowercase to match
    -- the YAML threshold key convention (modules.migration_validation.null_rate.<key>).
    lower(column_name) as column_name,
    chain,
    row_count,
    null_count,
    null_count::float / nullif(row_count, 0) as null_rate
from agg
unpivot (null_count for column_name in (amount_usd, token_symbol))
