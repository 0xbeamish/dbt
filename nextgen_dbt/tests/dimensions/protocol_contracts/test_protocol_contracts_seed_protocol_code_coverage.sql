{{ config(severity='error') }}

-- Test: every protocol_code referenced in protocol_contracts_seed.csv must
-- have a matching row in protocols_seed.csv.
--
-- Why: bronze_protocol_contracts.sql:147 INNER-JOINs protocol_contracts to
-- gold_protocols via protocol_code. A seed row whose protocol_code lacks a
-- registered protocol gets silently DROPPED at bronze (zero downstream rows,
-- no error, no warning). This test makes the silent drop a hard failure.
--
-- Historical motivation: 2026-04-30 universe-drift investigation found 22
-- ETH stablecoin contracts in seed but missing from gold_protocol_contracts
-- because their protocol_codes (paxos, first_digital, gemini, hashnote,
-- gyen, bilira, anchored_coins, fidelity, etc.) were never registered. The
-- INNER-JOIN cliff dropped them silently for an unknown duration. See
-- planning/2026-04-30-seed-dim-refresh-gap.md for the empirical trace.
--
-- Returns rows where a referenced protocol_code does NOT have a matching
-- entry in protocols_seed. Test passes when zero rows returned.

with referenced_codes as (
    select distinct lower(nullif(protocol_code, '')) as protocol_code
    from {{ ref('protocol_contracts_seed') }}
    where protocol_code is not null
      and trim(protocol_code) != ''
),

registered_codes as (
    select distinct lower(protocol_code) as protocol_code
    from {{ ref('protocols_seed') }}
)

select
    r.protocol_code,
    'protocol_code referenced in protocol_contracts_seed but not registered in protocols_seed — bronze INNER JOIN will silently drop these rows' as failure_reason
from referenced_codes r
left join registered_codes p
    on r.protocol_code = p.protocol_code
where p.protocol_code is null
