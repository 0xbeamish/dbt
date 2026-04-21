-- Test: amount_usd ≈ amount_native × price_usd on rows with a real price.
--
-- Catches the earlier dimensional bug where amount_usd was computed as amount_raw × price
-- (Wei × USD-per-whole-token, off by 10^decimals). Tolerance of 0.01% absorbs float rounding.
-- Scoped to a 1% sample of the last 3 days to stay cheap in CI; extend via direct query for
-- backfill validation.

with sampled as (
    select
        transaction_hash,
        trace_index,
        native_transfer_source,
        artemis_chain_id,
        amount_native,
        amount_usd,
        price_usd
    from {{ ref('fact_evm_native_transfers') }}
    where block_date >= current_date - 3
        and block_date < current_date
        and price_usd > 0
        and amount_native > 0
        and uniform(0, 100, random()) < 1  -- ~1% sample; Snowflake QUALIFY requires a window fn
)

select *
from sampled
where abs(amount_usd - (amount_native * price_usd)) / nullif(amount_usd, 0) > 0.0001
