# Legacy supply-zeroing path

**Purpose:** the canonical "labels" macro that zeros `stablecoin_supply` for premint/bridge addresses. Source for the comparison-view legacy supply + tokenholder_count CTEs.

**Source attribution:** Lens 1 (Peter) — `~/farm-artemis-data/lumbergh/planning/2026-05-14-phase2-legacy-archaeology-peter.md` §2 Consumer A.

**File of record:** [`../../macros/stablecoins/stablecoin_metrics_automatic_labels.sql`](../../../../macros/stablecoins/stablecoin_metrics_automatic_labels.sql)

---

## §1 — The canonical CASE-WHEN

The relevant block is in the `stablecoin_supply` CTE inside `stablecoin_metrics_automatic_labels(chain, new_stablecoin_address)` — the macro instantiated per chain by `models/projects/<chain>/core/ez_<chain>_stablecoin_metrics_by_address_with_labels.sql` (27 chain consumers in total).

### ETH + tron branch — `stablecoin_metrics_automatic_labels.sql:12-30`

```sql
{% if chain in ('ethereum', 'tron') %}
    , case
        when (
            lower(address) in (
                select
                    lower(premint_address)
                from {{ref("fact_"~chain~"_stablecoin_bridge_addresses")}}
                union all
                select
                    lower(premint_address)
                from {{ref("fact_"~chain~"_stablecoin_premint_addresses")}}
            )
            and not (
                lower(address) = lower('0x47ac0Fb4F2D84898e4D9E7b4DaB3C24507a6D503')
                and lower(contract_address) = lower('0xc5f0f7b66764F6ec8C8Dff7BA683102295E16409')
            )
        ) then 0
        else stablecoin_supply
    end as stablecoin_supply
```

- Source data: row-of-record from `fact_<chain>_stablecoin_balances` (per-(date, contract, address, supply) tuple).
- UNION ALL combines BOTH bridge dim AND premint dim into a single IN-list — they're treated identically for the zeroing.
- The `and not (...)` clause is the hardcoded BSC-USD1 exemption — only place in the macro where the `(address, contract_address)` pair is honored.
- Output column: `stablecoin_supply`, overwritten to 0 for matched rows.

### 10-chain elif — `stablecoin_metrics_automatic_labels.sql:31-36`

```sql
{% elif chain in ('solana', 'celo', 'ton', 'sui', 'polygon', 'avalanche', 'aptos', 'kaia', 'katana', 'near') %}
    , case
        when
            lower(address) in (select lower(premint_address) from {{ref("fact_"~chain~"_stablecoin_premint_addresses")}}) then 0
        else stablecoin_supply
    end as stablecoin_supply
```

- 10 chains in this branch: solana, celo, ton, sui, polygon, avalanche, aptos, kaia, katana, near.
- ONLY premint dim — no bridge dim referenced (none of these chains have a bridge dim table populated in legacy).
- No exemption clause.

### Default pass-through — `stablecoin_metrics_automatic_labels.sql:37-39`

```sql
{% else %}
    , stablecoin_supply
{% endif %}
```

For all other chains (including `sei`, `arbitrum`, `bsc`, and the no-dim EVM chains): `stablecoin_supply` is passed through unchanged. **No zeroing.**

This is the location of two of the three asymmetries surfaced in [`asymmetries_verified.md`](asymmetries_verified.md): sei and arbitrum BOTH have dim tables registered for them but neither makes it into the elif branches above.

---

## §2 — Downstream flow

Per-chain consumer pattern:

```
models/projects/<chain>/core/ez_<chain>_stablecoin_metrics_by_address_with_labels.sql
    invokes stablecoin_metrics_automatic_labels('<chain>', '')
        → emits per-row (date, address, contract, ..., stablecoin_supply [possibly zeroed])
            → materialized as ez_<chain>_stablecoin_metrics_by_address_with_labels (table per chain)
```

Cross-chain union:

```
models/metrics/stablecoins/breakdowns/agg_daily_stablecoin_breakdown_with_labels_silver.sql
    UNION ALL of all 26 chain ez_ tables (line 34 chain_list)
        → materialized as PC_DBT_DB.PROD.AGG_DAILY_STABLECOIN_BREAKDOWN_WITH_LABELS_SILVER (single table)
```

Per the cross-chain union model [`agg_daily_stablecoin_breakdown_with_labels_silver.sql:34`](../../../../models/metrics/stablecoins/breakdowns/agg_daily_stablecoin_breakdown_with_labels_silver.sql):

```jinja
{% set chain_list = ['arbitrum', 'avalanche', 'base', 'bsc', 'celo', 'ethereum', 'mantle', 'optimism', 'polygon', 'solana', 'sui', 'ton', 'tron', 'sonic', 'kaia', 'aptos', 'ripple', 'stellar', 'sei', 'hyperevm', 'katana', 'linea', 'plasma', 'near', 'monad', 'tempo'] %}
```

26 chains feed into the published legacy source.

**Consumer of the legacy source (comparison-view side):** [`vw_comparison_stablecoin_supply.legacy CTE`](../../models/quality_hub/comparison/vw_comparison_stablecoin_supply.sql) (lines 47-58) reads `agg_daily_stablecoin_breakdown_with_labels_silver` and aggregates `sum(stablecoin_supply)` per `(date, chain, contract_address)`. Zeroed rows contribute 0 to this sum; effectively excluded from the supply metric.

[`vw_comparison_stablecoin_tokenholder_count.legacy`](../../models/quality_hub/comparison/vw_comparison_stablecoin_tokenholder_count.sql:46-57) reads the same source and does `count(distinct case when stablecoin_supply > 0 then address end)` — premint/bridge addresses with `stablecoin_supply = 0` are excluded from the COUNT DISTINCT entirely.

---

## §3 — Note on the address-only match quirk

`stablecoin_metrics_automatic_labels.sql:15` (ETH/tron) and `:34` (10-chain) both use `lower(address) in (subquery)` — **NOT** `(lower(address), lower(contract_address)) in (subquery)`.

The dim tables expose BOTH `contract_address` and `premint_address`, but only `premint_address` is consumed in the IN-list. Consequence: if an address X is registered as a premint for contract A, the macro zeros X's holdings on every contract — including contract B, C, etc.

**Why this might be intentional:** premint addresses are often centralized issuers (Tether treasury, MakerDAO controllers, Circle USDC issuer) — addresses where the legacy methodology treats ALL their stablecoin holdings as out-of-circulation, regardless of which specific stablecoin contract.

**Why this might be a bug:** if X is genuinely circulating-supply for stablecoin B while being premint for A, the macro over-zeros B's circulating supply.

Lens 1 didn't fully audit which interpretation matches reality across all (premint-address, contract) pairs. Empirical audit deferred — out of Lens 1 scope.

The hardcoded BSC-USD1 exemption (`:24-27`) is the legacy-side acknowledgement that the address-only match IS overbroad for at least one pair, and the fix shape there is to add a pair-match exception. If a fold-in mirrors the macro shape verbatim, it inherits both the overbroad match AND the single exemption.

---

## Cross-references

- Methodology overview: [`overview.md`](overview.md)
- Transfer-side path: [`transfer_tagging.md`](transfer_tagging.md)
- Per-chain coverage matrix: [`per_chain_coverage_matrix.md`](per_chain_coverage_matrix.md) — which chains fall into which branch
- Asymmetries: [`asymmetries_verified.md`](asymmetries_verified.md) — sei + arbitrum confirmed missing from this macro's elif
- Bridge-supply decomposition (separate consumer): [`agg_daily_stablecoin_breakdown_bridge_supply_standard_8d737a18_silver.sql`](../../../../models/staging/standard_8d737a18/agg_daily_stablecoin_breakdown_bridge_supply_standard_8d737a18_silver.sql) — REVERSES the zeroing to decompose native/not_issued/bridged
