# Legacy transfer-tagging path

**Purpose:** the per-chain macro that flags transfers as `is_mint` / `is_burn` / `is_bridge_mint` / `is_bridge_burn` from premint+bridge dim tables and zeros their `transfer_volume`. Source for the comparison-view legacy `transfer_volume_all` + DAU + transfer_count CTEs.

**Source attribution:** Lens 1 (Peter) — `~/farm-artemis-data/lumbergh/planning/2026-05-14-phase2-legacy-archaeology-peter.md` §2 Consumer B.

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

## §3 — Tron branch (lines 72-121) — full bridge + premint coverage

```sql
{% elif chain in ("tron") %}
    ...
    from_address = 'T9yD14Nj9j7xAB4dbGeiX9h8unkKHxuWwb'
    or lower(from_address) in (
        select distinct (lower(premint_address))
        from {{ ref("fact_"~chain~"_stablecoin_premint_addresses") }}
    ) as is_mint,
    to_address = 'T9yD14Nj9j7xAB4dbGeiX9h8unkKHxuWwb'
    or lower(to_address) in (
        select distinct (lower(premint_address))
        from {{ ref("fact_"~chain~"_stablecoin_premint_addresses") }}
    )
    as is_burn,
    lower(to_address) in (
        select distinct (lower(premint_address))
        from {{ ref("fact_tron_stablecoin_bridge_addresses") }}
    ) as is_bridge_burn,
    lower(from_address) in (
        select distinct (lower(premint_address))
        from {{ ref("fact_tron_stablecoin_bridge_addresses") }}
    ) as is_bridge_mint,
    ...
```

Same shape as ETH default-branch-with-conditional. Tron's canonical mint address is `T9yD14Nj9j7xAB4dbGeiX9h8unkKHxuWwb` (NOT `0x0...`). Both bridge + premint dim tables referenced.

---

## §4 — celo/kaia/aptos/sei/katana/near branch (lines 290-328) — premint-only

```sql
{% elif chain in ("celo", "kaia", "aptos", 'sei', 'katana', 'near') %}
    select
        ...
        from_address in ('0x0000000000000000000000000000000000000000', 'system')
            or lower(from_address) in (
                select distinct (lower(premint_address))
                from {{ ref("fact_"~chain~"_stablecoin_premint_addresses") }}
            )
        as is_mint,
        to_address in ('0x0000000000000000000000000000000000000000', 'system')
            or lower(to_address) in (
                select distinct (lower(premint_address))
                from {{ ref("fact_"~chain~"_stablecoin_premint_addresses") }}
            )
        as is_burn,
        ...
```

Six chains: celo, kaia, aptos, sei, katana, near. Each consumes its premint dim. `'system'` is the canonical mint-from address on these chains (in addition to `0x0`).

**Sei asymmetry note:** sei IS in this transfers-macro elif (so transfers ARE tagged from sei premint) but sei is NOT in the labels macro elif at `stablecoin_metrics_automatic_labels.sql:31` (so supply is NOT zeroed). Confirmed in [`asymmetries_verified.md`](asymmetries_verified.md).

---

## §5 — Solana branch (lines 165-289) — 3-case split with premint dim

Solana uses a different upstream (Flipside `fact_token_mint_actions` + `fact_token_burn_actions` + `fact_transfers`) and splits into three cases:

```sql
-- CASE 1: Mints into non-premint addresses
... WHERE mint in (...) AND lower(token_account) NOT IN (
    select distinct (lower(premint_address)) from fact_solana_stablecoin_premint_addresses
)

-- CASE 2: Burns into non-premint addresses
... WHERE mint in (...) AND lower(token_account) NOT IN (...)

-- CASE 3: Transfers between pre-mint and non-premint addresses (quasi-mint/burns)
-- is_mint = from in premint AND to not in premint
-- is_burn = from not in premint AND to in premint
```

CASE 3 is the most relevant — premint addresses are the source of quasi-mints (from-premint) and the destination of quasi-burns (to-premint). Premint references at lines 195 / 207 / 229 / 247 / 250 / 254 / 258 / 261. Solana's 18 premint rows make it the second-densest premint surface after ETH's 17.

---

## §6 — Other branches summary

- **`ton` branch (lines 124-164):** premint-only. References at lines 136 + 140. `type = 'mint'` OR from-address-in-premint → `is_mint`; `type = 'burn'` OR to-address-in-premint → `is_burn`.
- **`ripple` branch (lines 7-39):** contract-address-as-mint-source (`from_address = t1.contract_address` → `is_mint`). No dim tables. XRP-style.
- **`stellar` branch (lines 40-71):** event-type-based (`lower(event_type) = 'mint'`). No dim tables.
- **`mantle/sonic/hyperevm/arbitrum/linea/plasma/monad/tempo` branch (lines 329-355):** `is_mint = from_address in ('0x0...')` ONLY — no premint OR bridge dim referenced even though arbitrum HAS a bridge dim table. Asymmetry confirmed in [`asymmetries_verified.md`](asymmetries_verified.md).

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

**Exception — sui has a custom transfers model**, NOT a macro wrapper. [`models/staging/sui/fact_sui_stablecoin_transfers.sql`](../../../../models/staging/sui/fact_sui_stablecoin_transfers.sql) inlines is_mint/is_burn detection using the sui premint dim directly. This is why sui is correctly handled on the transfer side despite not appearing in any macro elif — see [`asymmetries_verified.md`](asymmetries_verified.md) sui correction note.

**Downstream filter** in [`stablecoin_metrics_all.sql:16`](../../../../macros/stablecoins/stablecoin_metrics_all.sql):

```sql
where transfer_volume > 0
```

Tagged mint/burn rows have `transfer_volume = 0`; they're dropped by this filter when `fact_<chain>_stablecoin_metrics_all` aggregates `sum(transfer_volume)` and `sum(case when stablecoin_transfers.from_address is not null then 1 else 0 end) as stablecoin_daily_txns`.

**Bridge mint/burn rows retain transfer_volume > 0 on ETH** (per §2 above), so they ARE counted in `fact_ethereum_stablecoin_metrics_all`. The bridge effect on transfer volume is therefore NOT zeroed by this path — only by the supply-side labels macro (which doesn't zero on the transfer side, just the balance side). This is the most subtle part of the legacy methodology: bridge addresses appear in both bridge dim AND get labeled-zero on the supply side, but their transfers are still counted as "real" transfer volume.

---

## Cross-references

- Methodology overview: [`overview.md`](overview.md)
- Supply-side path: [`supply_zeroing.md`](supply_zeroing.md)
- Per-chain coverage matrix: [`per_chain_coverage_matrix.md`](per_chain_coverage_matrix.md)
- Asymmetries verified empirically: [`asymmetries_verified.md`](asymmetries_verified.md) — avalanche + polygon (premint not consumed despite labels-side use) and arbitrum (bridge not consumed at all)
- Caller wrappers: per-chain `fact_<chain>_stablecoin_transfers.sql` (one-line wrappers, except sui's custom model)
