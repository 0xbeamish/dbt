{{ config(severity='warn') }}

-- Test: Decode success rate must be >= 95% per chain (recent window)
--
-- Severity: warn — surfaces ABI coverage gaps without blocking token_transfers pipeline.
-- A drop below 95% indicates broken UDF, bad ABI config, or upstream data quality issue.
-- Normal failure rate varies by chain (0.1% for simple chains, up to 3% for chains with
-- complex ABIs like Uniswap V3/V4 pool events). 95% threshold catches real problems
-- without flapping on chain-specific ABI coverage gaps.
--
-- Scoped to last 3 days to keep test cheap on a table that will grow to billions of rows.
-- Returns failing chains (test passes when zero rows returned).

select
    chain,
    count(*) as total_rows,
    count_if(decoded_log_status = true) as success_rows,
    round(100.0 * count_if(decoded_log_status = true) / nullif(count(*), 0), 2) as success_pct
from {{ ref('fact_evm_decoded_events') }}
where block_date >= current_date - 3
group by chain
having round(100.0 * count_if(decoded_log_status = true) / nullif(count(*), 0), 2) < 95.0
