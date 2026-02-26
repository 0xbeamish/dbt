-- Validates all 7 stablecoin transfer chains have a mapping in the
-- chain_agnostic_ids seed. Missing entries cause NULL chain_id in output
-- tables, which breaks Tether's downstream joins.

with transfer_chains as (
    select 'aptos' as chain union all
    select 'celo' union all
    select 'kaia' union all
    select 'plasma' union all
    select 'solana' union all
    select 'ton' union all
    select 'hyperevm'
),

seed_chains as (
    select distinct chain
    from {{ ref('chain_agnostic_ids') }}
),

missing as (
    select tc.chain
    from transfer_chains tc
    left join seed_chains sc
        on tc.chain = sc.chain
    where sc.chain is null
)

select * from missing
