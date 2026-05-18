> **📍 Pipeline arms reference:** the canonical 3-arm framework lives at [`../pipeline_arms.md`](../pipeline_arms.md). The transfer-tagging path described in this doc lives at the upstream `fact_<chain>_stablecoin_transfers` layer — SHARED across the `_all` and `_artemis` arms (both read this same base). `_p2p` arm reads a DIFFERENT upstream (`fact_<chain>_p2p_stablecoin_transfers`) and is not tagged by this path. **`_p2p` + `_artemis` arms are SUNSET ENTIRELY in nextgen consumption** (Chris's ratify). **Nextgen `_scrubbed` mirrors `_all` arm methodology ONLY**, NOT `_artemis`.

---

# Legacy transfer-tagging path

**Purpose:** the per-chain macro that flags transfers as `is_mint` / `is_burn` / `is_bridge_mint` / `is_bridge_burn` from premint+bridge dim tables and zeros their `transfer_volume`. Source for the comparison-view legacy `transfer_volume_all` + DAU + transfer_count CTEs.

**Source attribution:** Lens 1 (Peter) archaeology findings on the legacy transfer-side tagging.

**File of record:** [`../../macros/stablecoins/agg_chain_stablecoin_transfers.sql`](../../../../macros/stablecoins/agg_chain_stablecoin_transfers.sql)

---

## §1 — Macro structure: per-chain `{% elif %}` dispatch

The macro is one large `{% if chain in (...) %} ... {% elif chain in (...) %} ... {% else %} ... {% endif %}` block. Each branch produces the columns `is_mint`, `is_burn`, (optionally) `is_bridge_mint` / `is_bridge_burn`, `inflow`, `transfer_volume` from chain-specific source tables.

Per-branch line ranges in `agg_chain_stablecoin_transfers.sql`:

| Branch | Lines | Chains | Premint dim used? | Bridge dim used? |
|---|---|---|---|---|
| ripple | 7-39 | ripple | No (contract-address-based mint detection) | No |
| stellar | 40-71 | stellar | No (event-type-based: `lower(event_type) = 'mint'`) | No |
| tron | 72-121 | tron | YES | YES |
| ton | 124-164 | ton | YES | — (no bridge dim) |
| solana | 165-289 | solana | YES (3-case split) | — |
| celo/kaia/aptos/sei/katana/near | 290-328 | 6 chains | YES | — |
| mantle/sonic/hyperevm/arbitrum/linea/plasma/monad/tempo | 329-355 | 8 chains | **No** — `from='0x0...'` only | **No** |
| default (ETH-like, Flipside-source) | 356-460 | ethereum (+ avalanche / base / bsc / optimism / polygon / gnosis through source dispatch at lines 431-447) | YES (only for `chain in ("ethereum")` conditional at lines 381-386) | YES (only for `chain in ("ethereum")` conditional at lines 397-406) |

Two asymmetries surfaced by the structure above:

1. **`avalanche` + `polygon` are in the default branch but the premint-reference is gated by `chain == ethereum`** — see `:381-386` and `:390-395`. Net: avalanche+polygon transfers do NOT consume the premint dim despite their dim tables being populated. Live impact: $361M/month on avalanche, dormant on polygon. See [`asymmetries_verified.md`](asymmetries_verified.md).
2. **`arbitrum` is in the no-dim 8-chain branch** at `:329-355`. Even though `FACT_ARBITRUM_STABLECOIN_BRIDGE_ADDRESSES` exists (1 row, USDC Hypercore bridge), this branch's `is_mint = from_address in ('0x0000000000000000000000000000000000000000')` ignores the bridge dim entirely. Live impact: 308k txns / $6.52B/month not tagged as bridge mint/burn.

---

## §2 — Verbatim ETH branch (lines 356-460 default, with `{% if chain == "ethereum" %}` conditional)

The canonical full-coverage shape. Lines 379-425 contain the relevant is_mint / is_burn / is_bridge_mint / is_bridge_burn computation:

```sql
from_address = '0x0000000000000000000000000000000000000000'
 or event_name = 'Issue'
 {% if chain in ("ethereum") %}
 or lower(from_address) in (
 select distinct (lower(premint_address))
 from {{ ref("fact_"~chain~"_stablecoin_premint_addresses") }}
 )
 {% endif %}
as is_mint,
to_address = '0x0000000000000000000000000000000000000000'
 or event_name = 'Redeem'
 {% if chain in ("ethereum") %}
 or lower(to_address) in (
 select distinct (lower(premint_address))
 from {{ ref("fact_"~chain~"_stablecoin_premint_addresses") }}
 )
 {% endif %}
as is_burn,
{% if chain in ("ethereum") %}
 lower(from_address) in (
 select distinct (lower(premint_address))
 from {{ ref("fact_ethereum_stablecoin_bridge_addresses") }}
 ) as is_bridge_mint,
 lower(to_address) in (
 select distinct (lower(premint_address))
 from {{ ref("fact_ethereum_stablecoin_bridge_addresses") }}
 ) as is_bridge_burn,
{% endif %}
...
case
 {% if chain in ("ethereum") %}
 when is_mint or is_bridge_mint then amount when is_burn or is_bridge_burn then -1 * amount else 0
 {% else %}
 when is_mint then amount when is_burn then -1 * amount else 0
 {% endif %}
end as inflow,
case
 when not is_mint and not is_burn then amount else 0
end as transfer_volume,
```

**Semantics:**

- `is_mint = TRUE` when from-address is in premint dim (or `0x0` canonical mint or `event_name = 'Issue'`).
- `is_burn = TRUE` when to-address is in premint dim (or `0x0` canonical burn or `event_name = 'Redeem'`).
- `is_bridge_mint` / `is_bridge_burn` flagged from bridge dim (ETH only).
- `inflow` = `+amount` on mint/bridge_mint, `-amount` on burn/bridge_burn, else 0. Tracks net supply changes.
- `transfer_volume` = `amount` only when NOT mint/burn. **Bridge transfers retain `transfer_volume = amount`** (the `case when not is_mint and not is_burn` clause doesn't check `is_bridge_*`).

So on ETH:
- A premint→non-premint transfer: `is_mint=TRUE`, `transfer_volume=0`, `inflow=+amount`.
- A non-premint→premint transfer: `is_burn=TRUE`, `transfer_volume=0`, `inflow=-amount`.
- A bridge→non-bridge transfer: `is_bridge_mint=TRUE`, `is_mint=FALSE`, `transfer_volume=amount` (preserved), `inflow=+amount`.

Subtle: bridge addresses do NOT zero transfer_volume — only premint addresses do. Deliberate asymmetry between premint and bridge handling on the transfer side.

---

## §7 — Downstream flow

Per-chain consumer pattern:

```
models/staging/<chain>/fact_<chain>_stablecoin_transfers.sql
 invokes agg_chain_stablecoin_transfers('<chain>', '')
 → emits per-row (block_timestamp, tx_hash, from/to_address, is_mint/burn, inflow, transfer_volume, ...)
 → materialized as fact_<chain>_stablecoin_transfers
```

Each chain has a thin wrapper at `fact_<chain>_stablecoin_transfers.sql` — e.g., ETH version at [`models/staging/ethereum/fact_ethereum_stablecoin_transfers.sql`](../../../../models/staging/ethereum/fact_ethereum_stablecoin_transfers.sql) (13 lines, just instantiates the macro).

**Exception — sui has a custom transfers model**, NOT a macro wrapper. [`models/staging/sui/fact_sui_stablecoin_transfers.sql`](../../../../models/staging/sui/fact_sui_stablecoin_transfers.sql) inlines is_mint/is_burn detection using the sui premint dim directly.

**Downstream filter** in [`stablecoin_metrics_all.sql:16`](../../../../macros/stablecoins/stablecoin_metrics_all.sql):

```sql
where transfer_volume > 0
```

Tagged mint/burn rows have `transfer_volume = 0`; they're dropped by this filter when `fact_<chain>_stablecoin_metrics_all` aggregates.

**Bridge mint/burn rows retain transfer_volume > 0 on ETH**, so they ARE counted in `fact_ethereum_stablecoin_metrics_all`. The bridge effect on transfer volume is therefore NOT zeroed by this path — only by the supply-side labels macro (which doesn't zero on the transfer side, just the balance side). This is the most subtle part of the legacy methodology.

---

## §8 — Per-arm consumption

- **`_all` arm** ([`stablecoin_metrics_all.sql`](../../../../macros/stablecoins/stablecoin_metrics_all.sql)): reads `fact_<chain>_stablecoin_transfers` (this transfer-tagging path's output). Filters `transfer_volume > 0`. Nextgen `_scrubbed` mirrors this arm.
- **`_artemis` arm** ([`stablecoin_metrics_artemis.sql`](../../../../macros/stablecoins/stablecoin_metrics_artemis.sql)): reads `fact_<chain>_stablecoin_transfers` (SAME base) and applies additional filters (MEV exclusion + intra-CEX/MM same-app + rank-1 collapse). SUNSET in nextgen.
- **`_p2p` arm** ([`stablecoin_metrics_p2p.sql`](../../../../macros/stablecoins/stablecoin_metrics_p2p.sql)): reads a DIFFERENT upstream (`fact_<chain>_p2p_stablecoin_transfers`). NOT tagged by this path. SUNSET in nextgen.

See [`../pipeline_arms.md`](../pipeline_arms.md) for the full 3-arm filter inventory.

---

## Cross-references

- Pipeline arms framework: [`../pipeline_arms.md`](../pipeline_arms.md)
- Methodology overview: [`overview.md`](overview.md)
- Supply-side path: [`supply_zeroing.md`](supply_zeroing.md)
- Per-chain coverage matrix: [`per_chain_coverage_matrix.md`](per_chain_coverage_matrix.md)
- Asymmetries verified empirically: [`asymmetries_verified.md`](asymmetries_verified.md)
- Caller wrappers: per-chain `fact_<chain>_stablecoin_transfers.sql`
- Nextgen flavor design: [`../flavors/`](../flavors/)
