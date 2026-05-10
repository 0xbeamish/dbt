# CoinGecko (parent dimensional domain)

Parent directory for the two CoinGecko-sourced dimensions: **identity** (which token sits at which `(chain, contract_address)`) and **price** (USD value + extended attributes by `(coingecko_token_id, price_date)` and `(date, chain, contract_address)`).

Restructured 2026-05-10 (PR follows ratify msg 2591) — was sibling dirs `coingecko_token_contracts/` + `coingecko_token_prices/`, consolidated under `coingecko/{token_contracts,token_prices}/`. Model names and Snowflake schema names are unchanged. The rename is layout-only: every existing `{{ ref(...) }}` continues to resolve.

---

## Hierarchy: identity → price

```
token_contracts/   (identity layer — (chain, contract_address) ↔ coingecko_token_id)
    │
    │  feeds the chain-expansion step in token_prices/silver
    ▼
token_prices/      (price + extended-attribute layer — keyed on coingecko_token_id, price_date)
```

- **token_contracts** owns the identity surface: `vw_coingecko_token_contracts_canonical` (post-#4398) + `gold_coingecko_token_contracts` (SCD2 base) + `coingecko_contract_metadata` (legacy view, kept until macro swap PR D lands). It answers "which `coingecko_token_id` should I use for this `(chain, contract_address)`?"
- **token_prices** owns the price + extended-attribute surface: `gold_coingecko_daily_token_observations` (fact, contract-enforced) + `gold_coingecko_token_profile` (SCD2 attributes) + `vw_coingecko_daily_token_observations_by_chain` (chain-expanded fact, the cube-feed C path). It answers "what was this token worth on this date?" and "what attributes did CG report on this date?"

The chain-expansion step that bridges them — `silver_coingecko_token_unified_by_chain` (legacy B path) and `vw_coingecko_daily_token_observations_by_chain` (rebuild C path) — joins price rows to identity rows so downstream cubes can filter on `(chain, contract_address)` directly.

---

## Seeds inventory (3 seeds)

| Seed | Subdomain | Purpose | Schema docstring |
|------|-----------|---------|------------------|
| `dim_chain_contract_addresses_seed.csv` | `token_contracts/seeds/` | Manually-added `(coingecko_token_id, chain, contract_address)` rows that supplement CG's `detail_platforms` JSON for tokens CG hasn't tagged with the right contract address. Priority 2 (lower than CG metadata) in `silver_chain_contract_addresses_map`. | `token_contracts/gold/schema.yml` |
| `coingecko_canonical_overrides_seed.csv` | `token_contracts/seeds/` | **NEW (PR #4398)**. Tiebreaker for the 16 known `(chain, contract_address)` collisions where CG keeps multiple `coingecko_token_id` values pointing at the same on-chain contract (rebrands, bridge variants, OFT pegs, CG metadata bugs). Used by `vw_coingecko_token_contracts_canonical`. **NULL `canonical_coingecko_token_id` = explicit exclusion** (e.g. Tempo pathUSD, where CG has no correct cg_id). | `token_contracts/gold/schema.yml` |
| `coingecko_price_overrides_seed.csv` | `token_prices/seeds/` | Manually-curated `(coingecko_token_id, date, price_usd)` rows that correct or supplement CG-reported prices. Read by silver via the `override_rows` CTE. Keyed on `(coingecko_id, date)` — does not currently support contract-level overrides; flagged for follow-up (Tempo pathUSD pricing gap). | `token_prices/gold/schema.yml` |

The 3 seeds share a single docs surface — this README + per-subdir `CLAUDE.md` for bot operators + per-subdir `README.md` for human onboarding.

---

## Per-subdir docs

- `token_contracts/CLAUDE.md` — bot operator notes (RAW full-refresh protection, safe seed-update commands, 2.8M-row JSON parse cost).
- `token_contracts/README.md` — the legacy → nextgen migration narrative for the identity surface (RAW → BRONZE → SILVER → GOLD layering, Stellar normalization, address lowercasing, downstream macro migration plan).
- `token_contracts/seeds/CLAUDE.md` — charter for both seeds in this subdir, including the B2 fail-loud + override architecture for `coingecko_canonical_overrides_seed`.
- `token_prices/CLAUDE.md` — bot operator notes for the rebuild (PR C target state, `delete+insert` correction bridge, T+1 date shift, full-refresh protection, native-coin handling).
- `token_prices/README.md` — the legacy → nextgen migration narrative for the price surface (NOT-IN antipattern fix, ATH/ATL on the fact, gap-day elimination, column-naming contract).
- `token_prices/seeds/CLAUDE.md` — charter for the price-overrides seed, including the contract-level-override schema gap flagged out of PR #4398.

---

## Why this consolidation

Pre-restructure, the two dirs sat side-by-side at `dimensions/coingecko_token_contracts/` and `dimensions/coingecko_token_prices/`. The shared CG provenance + the identity → price hierarchy were not visible from the dir tree, and the 3 seeds had no shared docs surface. PR #4398's canonical-overrides architecture made the gap obvious — `coingecko_canonical_overrides_seed` (in `token_contracts`) and `coingecko_price_overrides_seed` (in `token_prices`) are both override seeds for CG's metadata, governed by similar fail-loud-vs-tiebreaker semantics, and a reader landing on either had to find the other by guessing.

Consolidating under `coingecko/` makes the layering explicit, gives the 3 seeds a parent docs surface, and matches the shape of other multi-subdomain dims (e.g. core/evm has `fact_evm_*` + `vw_evm_*_*` co-located by domain rather than scattered by purpose).
