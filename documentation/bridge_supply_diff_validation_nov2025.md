# Bridge Supply Fix Validation Query — November 2025 Diff

**Context:** This query was used to validate the combined_source fix (PR #3083) against
production data for November 2025 — a month BEFORE the regression (Feb 3, 2026), when
production data was still correct. If the new approach matches production, the fix is validated.

**Result:** 0 material differences in `not_issued_usd` or `bridged_usd`. 75 missing assets
traced to stale incremental backfill (Gap 2). 4 small `native_usd` diffs from float precision.
See Section 8 of `INVESTIGATION_bridge_supply_regression_PR2972.md` for full results.

**How it works:**
1. `bridge_addresses` / `premint_addresses` — enumerate all special addresses across 12 chains
2. `zeroed_address_list` — the ~58 addresses whose supply is zeroed/removed by the labels macro
3. `raw_special_balances` — pulls raw unzeroed balances from per-chain `fact_*_stablecoin_balances`
4. `combined_source` — labels table (excluding special addresses via NOT EXISTS) UNION ALL raw special balances
5. `new_approach` — applies the full bridge supply model logic (CASE WHEN for native/bridged/not_issued)
6. `prod` — pulls the production bridge supply table for the same date range
7. Final SELECT — FULL OUTER JOIN to show all material differences (>$1 tolerance)

---

```sql
-- Bridge Supply Fix Validation: New approach vs Production for November 2025
-- November 2025 is BEFORE the regression (Feb 3, 2026), so prod should be correct.
-- If new_approach matches prod, the fix is validated.

WITH
    bridge_addresses as (

            select
                'ethereum' as chain
                , contract_address
                , premint_address
                , 'bridge_address' as type
            from PC_DBT_DB.PROD.fact_ethereum_stablecoin_bridge_addresses
             union all

            select
                'tron' as chain
                , contract_address
                , premint_address
                , 'bridge_address' as type
            from PC_DBT_DB.PROD.fact_tron_stablecoin_bridge_addresses
             union all

            select
                'arbitrum' as chain
                , contract_address
                , premint_address
                , 'bridge_address' as type
            from PC_DBT_DB.PROD.fact_arbitrum_stablecoin_bridge_addresses

    )
    , premint_addresses as (

            select
                'aptos' as chain
                , contract_address
                , premint_address
                , 'premint_address' as type
            from PC_DBT_DB.PROD.fact_aptos_stablecoin_premint_addresses
             union all

            select
                'avalanche' as chain
                , contract_address
                , premint_address
                , 'premint_address' as type
            from PC_DBT_DB.PROD.fact_avalanche_stablecoin_premint_addresses
             union all

            select
                'celo' as chain
                , contract_address
                , premint_address
                , 'premint_address' as type
            from PC_DBT_DB.PROD.fact_celo_stablecoin_premint_addresses
             union all

            select
                'ethereum' as chain
                , contract_address
                , premint_address
                , 'premint_address' as type
            from PC_DBT_DB.PROD.fact_ethereum_stablecoin_premint_addresses
             union all

            select
                'kaia' as chain
                , contract_address
                , premint_address
                , 'premint_address' as type
            from PC_DBT_DB.PROD.fact_kaia_stablecoin_premint_addresses
             union all

            select
                'polygon' as chain
                , contract_address
                , premint_address
                , 'premint_address' as type
            from PC_DBT_DB.PROD.fact_polygon_stablecoin_premint_addresses
             union all

            select
                'solana' as chain
                , contract_address
                , premint_address
                , 'premint_address' as type
            from PC_DBT_DB.PROD.fact_solana_stablecoin_premint_addresses
             union all

            select
                'sui' as chain
                , contract_address
                , premint_address
                , 'premint_address' as type
            from PC_DBT_DB.PROD.fact_sui_stablecoin_premint_addresses
             union all

            select
                'ton' as chain
                , contract_address
                , premint_address
                , 'premint_address' as type
            from PC_DBT_DB.PROD.fact_ton_stablecoin_premint_addresses
             union all

            select
                'tron' as chain
                , contract_address
                , premint_address
                , 'premint_address' as type
            from PC_DBT_DB.PROD.fact_tron_stablecoin_premint_addresses
             union all

            select
                'katana' as chain
                , contract_address
                , premint_address
                , 'premint_address' as type
            from PC_DBT_DB.PROD.fact_katana_stablecoin_premint_addresses
             union all

            select
                'near' as chain
                , contract_address
                , premint_address
                , 'premint_address' as type
            from PC_DBT_DB.PROD.fact_near_stablecoin_premint_addresses

    )
    -- Addresses whose stablecoin_supply is zeroed (or row removed) by the labels macro.
    -- The labels macro zeroes bridge+premint on ETH/TRN, premint-only on 10 other chains.
    -- When supply=0 AND no transfers, the row is removed entirely from the labels table.
    , zeroed_address_list as (

            select 'ethereum' as chain, lower(premint_address) as address
            from PC_DBT_DB.PROD.fact_ethereum_stablecoin_bridge_addresses
            union all
            select 'ethereum' as chain, lower(premint_address) as address
            from PC_DBT_DB.PROD.fact_ethereum_stablecoin_premint_addresses
            union all

            select 'tron' as chain, lower(premint_address) as address
            from PC_DBT_DB.PROD.fact_tron_stablecoin_bridge_addresses
            union all
            select 'tron' as chain, lower(premint_address) as address
            from PC_DBT_DB.PROD.fact_tron_stablecoin_premint_addresses
            union all


            select 'aptos' as chain, lower(premint_address) as address
            from PC_DBT_DB.PROD.fact_aptos_stablecoin_premint_addresses
             union all

            select 'avalanche' as chain, lower(premint_address) as address
            from PC_DBT_DB.PROD.fact_avalanche_stablecoin_premint_addresses
             union all

            select 'celo' as chain, lower(premint_address) as address
            from PC_DBT_DB.PROD.fact_celo_stablecoin_premint_addresses
             union all

            select 'kaia' as chain, lower(premint_address) as address
            from PC_DBT_DB.PROD.fact_kaia_stablecoin_premint_addresses
             union all

            select 'polygon' as chain, lower(premint_address) as address
            from PC_DBT_DB.PROD.fact_polygon_stablecoin_premint_addresses
             union all

            select 'solana' as chain, lower(premint_address) as address
            from PC_DBT_DB.PROD.fact_solana_stablecoin_premint_addresses
             union all

            select 'sui' as chain, lower(premint_address) as address
            from PC_DBT_DB.PROD.fact_sui_stablecoin_premint_addresses
             union all

            select 'ton' as chain, lower(premint_address) as address
            from PC_DBT_DB.PROD.fact_ton_stablecoin_premint_addresses
             union all

            select 'katana' as chain, lower(premint_address) as address
            from PC_DBT_DB.PROD.fact_katana_stablecoin_premint_addresses
             union all

            select 'near' as chain, lower(premint_address) as address
            from PC_DBT_DB.PROD.fact_near_stablecoin_premint_addresses

    )
    -- Raw balances for the ~58 zeroed addresses, sourced directly from per-chain fact tables.
    -- PR #2972 repointed this model to a source that zeroes/removes bridge+premint supply.
    -- This CTE restores the true balances for those addresses.
    , raw_special_balances as (

            select
                date
                , 'ethereum' as chain
                , lower(address) as address
                , contract_address
                , symbol
                , stablecoin_supply
            from PC_DBT_DB.PROD.fact_ethereum_stablecoin_balances
            where lower(address) in (
                select lower(premint_address) from PC_DBT_DB.PROD.fact_ethereum_stablecoin_bridge_addresses
                union all
                select lower(premint_address) from PC_DBT_DB.PROD.fact_ethereum_stablecoin_premint_addresses
            )
            and date between '2025-11-01' and '2025-11-30'

            union all

            select
                date
                , 'tron' as chain
                , lower(address) as address
                , contract_address
                , symbol
                , stablecoin_supply
            from PC_DBT_DB.PROD.fact_tron_stablecoin_balances
            where lower(address) in (
                select lower(premint_address) from PC_DBT_DB.PROD.fact_tron_stablecoin_bridge_addresses
                union all
                select lower(premint_address) from PC_DBT_DB.PROD.fact_tron_stablecoin_premint_addresses
            )
            and date between '2025-11-01' and '2025-11-30'

            union all


            select
                date
                , 'aptos' as chain
                , lower(address) as address
                , contract_address
                , symbol
                , stablecoin_supply
            from PC_DBT_DB.PROD.fact_aptos_stablecoin_balances
            where lower(address) in (
                select lower(premint_address) from PC_DBT_DB.PROD.fact_aptos_stablecoin_premint_addresses
            )
            and date between '2025-11-01' and '2025-11-30'

             union all

            select
                date
                , 'avalanche' as chain
                , lower(address) as address
                , contract_address
                , symbol
                , stablecoin_supply
            from PC_DBT_DB.PROD.fact_avalanche_stablecoin_balances
            where lower(address) in (
                select lower(premint_address) from PC_DBT_DB.PROD.fact_avalanche_stablecoin_premint_addresses
            )
            and date between '2025-11-01' and '2025-11-30'

             union all

            select
                date
                , 'celo' as chain
                , lower(address) as address
                , contract_address
                , symbol
                , stablecoin_supply
            from PC_DBT_DB.PROD.fact_celo_stablecoin_balances
            where lower(address) in (
                select lower(premint_address) from PC_DBT_DB.PROD.fact_celo_stablecoin_premint_addresses
            )
            and date between '2025-11-01' and '2025-11-30'

             union all

            select
                date
                , 'kaia' as chain
                , lower(address) as address
                , contract_address
                , symbol
                , stablecoin_supply
            from PC_DBT_DB.PROD.fact_kaia_stablecoin_balances
            where lower(address) in (
                select lower(premint_address) from PC_DBT_DB.PROD.fact_kaia_stablecoin_premint_addresses
            )
            and date between '2025-11-01' and '2025-11-30'

             union all

            select
                date
                , 'polygon' as chain
                , lower(address) as address
                , contract_address
                , symbol
                , stablecoin_supply
            from PC_DBT_DB.PROD.fact_polygon_stablecoin_balances
            where lower(address) in (
                select lower(premint_address) from PC_DBT_DB.PROD.fact_polygon_stablecoin_premint_addresses
            )
            and date between '2025-11-01' and '2025-11-30'

             union all

            select
                date
                , 'solana' as chain
                , lower(address) as address
                , contract_address
                , symbol
                , stablecoin_supply
            from PC_DBT_DB.PROD.fact_solana_stablecoin_balances
            where lower(address) in (
                select lower(premint_address) from PC_DBT_DB.PROD.fact_solana_stablecoin_premint_addresses
            )
            and date between '2025-11-01' and '2025-11-30'

             union all

            select
                date
                , 'sui' as chain
                , lower(address) as address
                , contract_address
                , symbol
                , stablecoin_supply
            from PC_DBT_DB.PROD.fact_sui_stablecoin_balances
            where lower(address) in (
                select lower(premint_address) from PC_DBT_DB.PROD.fact_sui_stablecoin_premint_addresses
            )
            and date between '2025-11-01' and '2025-11-30'

             union all

            select
                date
                , 'ton' as chain
                , lower(address) as address
                , contract_address
                , symbol
                , stablecoin_supply
            from PC_DBT_DB.PROD.fact_ton_stablecoin_balances
            where lower(address) in (
                select lower(premint_address) from PC_DBT_DB.PROD.fact_ton_stablecoin_premint_addresses
            )
            and date between '2025-11-01' and '2025-11-30'

             union all

            select
                date
                , 'katana' as chain
                , lower(address) as address
                , contract_address
                , symbol
                , stablecoin_supply
            from PC_DBT_DB.PROD.fact_katana_stablecoin_balances
            where lower(address) in (
                select lower(premint_address) from PC_DBT_DB.PROD.fact_katana_stablecoin_premint_addresses
            )
            and date between '2025-11-01' and '2025-11-30'

             union all

            select
                date
                , 'near' as chain
                , lower(address) as address
                , contract_address
                , symbol
                , stablecoin_supply
            from PC_DBT_DB.PROD.fact_near_stablecoin_balances
            where lower(address) in (
                select lower(premint_address) from PC_DBT_DB.PROD.fact_near_stablecoin_premint_addresses
            )
            and date between '2025-11-01' and '2025-11-30'

    )
    -- Combined source: labels for normal addresses, raw for special addresses.
    -- This avoids both the zeroing issue AND the row-removal issue in the labels pipeline.
    , combined_source as (
        select lbl.date, lbl.chain, lbl.address, lbl.contract_address, lbl.symbol, lbl.stablecoin_supply
        from PC_DBT_DB.PROD.agg_daily_stablecoin_breakdown_with_labels lbl
        where not exists (
            select 1 from zeroed_address_list z
            where z.chain = lbl.chain
                and z.address = lower(lbl.address)
        )
        and lbl.date between '2025-11-01' and '2025-11-30'

        union all

        select date, chain, address, contract_address, symbol, stablecoin_supply
        from raw_special_balances
    )
    -- New approach: the compiled model logic applied to Nov 2025 data
    , new_approach as (
        select
            t1.date
            , t1.chain as chain_name
            , ca.chain_agnostic_id as chain_id
            , case
                when substr(ca.chain_agnostic_id, 0, 7) = 'eip155:' then lower(ca.chain_agnostic_id || ':' || replace(replace(t1.contract_address, '0x', ''), '0:', ''))
                when substr(ca.chain_agnostic_id, 0, 11) = 'sui:mainnet' then ca.chain_agnostic_id || ':' || SPLIT_PART(replace(t1.contract_address, '0x', ''), '::', 1)
                else ca.chain_agnostic_id || ':' || replace(replace(t1.contract_address, '0x', ''), '0:', '')
            end as asset_id
            , t1.contract_address
            , case
                when t1.symbol = 'USDFALCON' then 'USDF'
                when t1.symbol = 'S_USD' then 'SUSD'
                else t1.symbol
            end as asset_symbol
            , sum(
                case
                    when t2.type is null then stablecoin_supply
                    else 0
                end
            ) as native_usd
            , sum(
                case
                    when pa.type = 'premint_address' then stablecoin_supply
                    else 0
                end
            ) as not_issued_usd
            , sum(
                case
                    when t2.type = 'bridged' then stablecoin_supply
                    when ba.type = 'bridge_address' then -1 * stablecoin_supply
                    else 0
                end
            ) as bridged_usd
            , native_usd - not_issued_usd + bridged_usd as net_circulation_usd
        from combined_source t1
        left join PC_DBT_DB.PROD.stablecoin_contract_bridged_metadata t2
            on lower(t1.contract_address) = lower(t2.contract_address)
            and t1.chain = t2.chain
        left join PC_DBT_DB.PROD.chain_agnostic_ids ca
            on t1.chain = ca.chain
        left join bridge_addresses ba
            on t1.chain = ba.chain
            and lower(t1.address) = lower(ba.premint_address)
        left join premint_addresses pa
            on t1.chain = pa.chain
            and lower(t1.address) = lower(pa.premint_address)
            and lower(t1.contract_address) = lower(pa.contract_address)
        where t1.date between '2025-11-01' and '2025-11-30'
        group by 1, 2, 3, 4, 5, 6

        union all

        -- Hypercore bridge
        select
            t1.date
            , 'hypercore' as chain_name
            , 'hypercore:mainnet' as chain_id
            , 'hypercore:mainnet:0xaf88d065e77c8cc2239327c5edb3a432268e5831' as asset_id
            , '0xaf88d065e77c8cc2239327c5edb3a432268e5831' as contract_address
            , 'USDC' as asset_symbol
            , 0 as native_usd
            , 0 as not_issued_usd
            , stablecoin_supply as bridged_usd
            , stablecoin_supply as net_circulation_usd
        from PC_DBT_DB.PROD.agg_daily_stablecoin_breakdown_with_labels t1
        where lower(t1.contract_address) = lower('0xaf88d065e77c8cc2239327c5edb3a432268e5831')
            and t1.chain = 'arbitrum'
            and lower(t1.address) = lower('0x2Df1c51E09aECF9cacB7bc98cB1742757f163dF7')
            and t1.date between '2025-11-01' and '2025-11-30'
    )
    -- Production table (pre-regression, should be correct for Nov 2025)
    , prod as (
        select
            date, chain_name, chain_id, asset_id, contract_address, asset_symbol,
            native_usd, not_issued_usd, bridged_usd, net_circulation_usd
        from PC_DBT_DB.PROD.AGG_DAILY_STABLECOIN_BREAKDOWN_BRIDGE_SUPPLY_STANDARD_8D737A18
        where date between '2025-11-01' and '2025-11-30'
    )

-- DIFF: Show rows where new approach differs from production
-- Group by date + chain + asset for a summary-level comparison
SELECT
    COALESCE(n.date, p.date) as date,
    COALESCE(n.chain_name, p.chain_name) as chain_name,
    COALESCE(n.asset_symbol, p.asset_symbol) as asset_symbol,
    COALESCE(n.asset_id, p.asset_id) as asset_id,
    p.native_usd as prod_native_usd,
    n.native_usd as new_native_usd,
    ROUND(n.native_usd - p.native_usd, 2) as native_diff,
    p.bridged_usd as prod_bridged_usd,
    n.bridged_usd as new_bridged_usd,
    ROUND(n.bridged_usd - p.bridged_usd, 2) as bridged_diff,
    p.not_issued_usd as prod_not_issued_usd,
    n.not_issued_usd as new_not_issued_usd,
    ROUND(n.not_issued_usd - p.not_issued_usd, 2) as not_issued_diff,
    p.net_circulation_usd as prod_net_circ,
    n.net_circulation_usd as new_net_circ,
    ROUND(n.net_circulation_usd - p.net_circulation_usd, 2) as net_circ_diff
FROM new_approach n
FULL OUTER JOIN prod p
    ON n.date = p.date
    AND n.chain_name = p.chain_name
    AND n.asset_id = p.asset_id
WHERE
    -- Only show rows with material differences (> $1 tolerance for float rounding)
    ABS(COALESCE(n.native_usd, 0) - COALESCE(p.native_usd, 0)) > 1
    OR ABS(COALESCE(n.bridged_usd, 0) - COALESCE(p.bridged_usd, 0)) > 1
    OR ABS(COALESCE(n.not_issued_usd, 0) - COALESCE(p.not_issued_usd, 0)) > 1
    OR ABS(COALESCE(n.net_circulation_usd, 0) - COALESCE(p.net_circulation_usd, 0)) > 1
    OR n.date IS NULL  -- rows in prod but not in new
    OR p.date IS NULL  -- rows in new but not in prod
ORDER BY date, chain_name, asset_symbol
LIMIT 200;
```
