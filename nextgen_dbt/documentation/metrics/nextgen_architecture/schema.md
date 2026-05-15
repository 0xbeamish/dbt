# Nextgen `gold_protocol_contracts` schema

**Purpose:** inventory the canonical nextgen contract-classification dim. Confirm what classifications it supports today.

**Source:** Bolton Lens 2 — `~/farm-artemis-data/lumbergh/planning/2026-05-14-phase2-nextgen-architecture-bolton.md` §1.

---

## Source paths

```
nextgen_dbt/models/dimensions/protocol_contracts/
├── seeds/protocol_contracts_seed.csv          ← authoritative seed (canonical contract list)
├── raw/raw_protocol_contracts.sql
├── bronze/bronze_protocol_contracts.sql
├── silver/silver_protocol_contracts.sql        ← SCD2 windowing
└── gold/gold_protocol_contracts.sql            ← published gold model
└── gold/schema.yml                             ← column contracts
```

File-of-record links:

- Gold model: [`../../models/dimensions/protocol_contracts/gold/gold_protocol_contracts.sql`](../../models/dimensions/protocol_contracts/gold/gold_protocol_contracts.sql)
- Gold schema: [`../../models/dimensions/protocol_contracts/gold/schema.yml`](../../models/dimensions/protocol_contracts/gold/schema.yml)
- Seed: [`../../models/dimensions/protocol_contracts/seeds/protocol_contracts_seed.csv`](../../models/dimensions/protocol_contracts/seeds/protocol_contracts_seed.csv)
- Silver SCD2: [`../../models/dimensions/protocol_contracts/silver/silver_protocol_contracts.sql`](../../models/dimensions/protocol_contracts/silver/silver_protocol_contracts.sql)

## Materialization

- SCD2 incremental
- `unique_key=change_id`
- `incremental_strategy=merge`
- FQN: `GOLD.PROTOCOLS_METADATA.PROTOCOL_CONTRACTS`
- Contract-enforced (`config.contract.enforced: true`)

## Column inventory (per `gold/schema.yml`)

Classification-relevant columns:

| Column | Type | Values / Description |
|---|---|---|
| `artemis_protocol_contract_id` | varchar | SK |
| `artemis_protocol_id` | varchar | FK to protocols.artemis_protocol_id |
| `protocol_code` | varchar | natural key for protocol issuer (e.g., `'circle'`, `'tether'`, `'ethena'`) |
| `protocol_name` | varchar | display name |
| `chain` | varchar | chain slug |
| `vm_type` | varchar | `'evm'` / `'svm'` / `'movevm'` |
| `contract_address` | varchar | lowercased on-chain address |
| **`contract_type`** | varchar | **Level 1 classification — accepted_values: `['token', 'bridge', 'treasury', 'pool', 'router', 'vault', 'lending_pool', 'staking', 'governance', 'factory', 'nft', 'fee_collector', 'multisig', 'pegkeeper', 'premint', 'infrastructure', 'other']`** |
| **`contract_subtype`** | varchar | Level 2 implementation detail. For tokens: erc20/erc721/erc1155/spl_token. For bridges: wormhole/layerzero_oft/circle_cctp/stargate/axelar. For treasuries: reserve/primary_reserve/minter/protocol_owned_liquidity. |
| `asset_class` | varchar | Level 3 economic function (tokens only). Values: stablecoin/governance_token/lp_token/wrapped_token/yield_bearing/rwa/utility_token/memecoin/synthetic/rebasing/nft_token. |
| `peg_currency` | varchar | USD/EUR/JPY/XAU/etc. NULL for non-pegged. |
| `parent_contract_address` | varchar | self-ref FK for parent-child (bridge → token, treasury → token) |
| `is_active` | boolean | retire-flag (per Bolton SCD2 audit + PR #4516) |
| `deprecated_date` | date | scheduled-retire signal |
| `is_current` | boolean | SCD2 current-row flag |
| `effective_start_ts` / `effective_end_ts` | timestamp_ntz | SCD2 boundaries |

## Schema citation — `contract_type` enum

`gold/schema.yml:90-94`:

```yaml
      - name: contract_type
        description: "Level 1 classification - What the contract IS (token, bridge, treasury, pool, router, vault, lending_pool, staking, governance, factory, nft, fee_collector, multisig, pegkeeper, premint, infrastructure, other)"
        tests:
          - accepted_values:
              values: ['token', 'bridge', 'treasury', 'pool', 'router', 'vault', 'lending_pool', 'staking', 'governance', 'factory', 'nft', 'fee_collector', 'multisig', 'pegkeeper', 'premint', 'infrastructure', 'other']
```

## Headline finding

**`gold_protocol_contracts` schema HAS the classification dimension.** Both `'premint'` and `'bridge'` are first-class `contract_type` enum values. **Schema is NOT the gap** — see `data_coverage_gaps.md` for the data-coverage gap that IS the load-bearing finding.

## Cross-references

- Data coverage gap: [`data_coverage_gaps.md`](data_coverage_gaps.md)
- Anchor-case misclassification: [`ethena_mintingv2_misclassification.md`](ethena_mintingv2_misclassification.md)
- Cross-VM filter inconsistency: [`cross_vm_filter_inconsistency.md`](cross_vm_filter_inconsistency.md)
- Recommended fix: [`option_x_recommendation.md`](option_x_recommendation.md)
- Legacy-side equivalents: [`../legacy_methodology/overview.md`](../legacy_methodology/overview.md) (PLACEHOLDER — Lens 1)
- Per-chain dim-table refs: [`../dim_tables_by_chain/`](../dim_tables_by_chain/)
