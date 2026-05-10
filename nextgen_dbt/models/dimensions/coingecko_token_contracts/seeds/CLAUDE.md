# CoinGecko Token Contracts — Seed Operational Guide

## Charter

Two seeds in this directory work together with the CoinGecko-API-sourced `gold_coingecko_token_contracts` SCD2 dim to produce a deterministic `(chain, contract_address) → coingecko_token_id` lookup. Each has a distinct charter; they are NOT redundant and edits go in different files for different reasons.

| Seed | Solves | Lifecycle trigger |
|------|--------|-------------------|
| `dim_chain_contract_addresses_seed.csv` | CG-API metadata gaps — supplements CG with chain mappings CG misses + native pseudo-addresses | Onboarding a new chain; a known contract is missing from CG's metadata |
| `coingecko_canonical_overrides_seed.csv` | Collision arbitration — picks a canonical `coingecko_token_id` when 2+ cg ids claim the same on-chain contract; NULL means EXCLUDE | `unique_canonical_chain_contract_address` test on `vw_coingecko_token_contracts_canonical` fires |

The split is intentional: `dim_chain_contract_addresses_seed` ADDS new mappings (identity layer), `coingecko_canonical_overrides_seed` ARBITRATES between existing cg ids on the same contract (resolution layer). Both feed into the same downstream surface but solve orthogonal problems.

---

## `dim_chain_contract_addresses_seed.csv`

### Schema

| column | type | nullable | description |
|--------|------|----------|-------------|
| `coingecko_token_id` | varchar | NO | CG token id (lowercased on read) |
| `symbol` | varchar | NO | Display ticker |
| `chain` | varchar | NO | Lowercase chain slug |
| `contract_address` | varchar | NO | Address — case-preserved on input; lowercased at bronze for non-case-sensitive VMs; Stellar normalized via the bronze-side `case`-block |
| `decimals` | number | NO | Token decimals on this chain |

Loaded into `RAW.COINGECKO_TOKEN_CONTRACTS.chain_contract_addresses_seed` via `raw_chain_contract_addresses_seed.sql`. Bronze (`bronze_chain_contract_addresses_seed`) wraps with `priority=2` (CG metadata is `priority=1`); silver UNIONs the two sources and deduplicates by priority.

### Purpose

Supplements CG's contract metadata in two cases:

1. **Native pseudo-addresses** — synthetic CAIP-style strings (`eip155:1:native`, `solana:5eykt4u...:native`) for chains' native gas tokens. CG doesn't represent native coins as on-chain contracts; we encode them here so the downstream join surface has a row per (native-token, chain). Note: native pseudo-addresses are **excluded from `gold_coingecko_token_contracts`** per F3 (see parent `CLAUDE.md`) — they live ONLY at the silver-input level for chain-fact pricing through `gold_chains_metadata.gas_token_coingecko_id`.
2. **Hand-curated chain mappings CG misses** — when CG's metadata doesn't list a contract for a chain (newly bridged token, niche L2 deployment), we add the row here.

### When to add a row

- A new chain is onboarded and CG hasn't published its native pseudo-address yet.
- A token is deployed to a new chain and CG's metadata hasn't caught up; downstream pricing breaks because `gold_coingecko_token_contracts` has no entry for `(chain, contract_address)`.
- An existing token's contract changes (rare — usually a redeploy) and CG hasn't updated.

Do NOT add a row here when:

- Two cg ids already claim the same `(chain, contract_address)` and you need to pick one — that's `coingecko_canonical_overrides_seed`'s job.
- A specific `(cg_id, date)` price is wrong — that's `coingecko_price_overrides_seed` (in the sibling `coingecko_token_prices/seeds/` dir).

### Examples

```csv
ethereum,ETH,ethereum,eip155:1:native,18                  # native pseudo-address
solana,SOL,solana,solana:5eykt4usfv8p8njdtrepy1vzqkqzkvdp:native,9
some-token,SOMET,plasma,0xabc...,18                       # hand-curated CG-miss
```

### Gotchas

- `contract_address` is case-preserved on input but bronze applies `lower()` for non-case-sensitive VMs. Stellar is normalized to the `symbol-issuer` form.
- Priority `2` means CG-API rows (priority `1`) outrank these for the same `(coingecko_token_id, chain, contract_address)`. If you add a row that conflicts with CG, CG wins — use `coingecko_canonical_overrides_seed` instead if you want to override CG.
- Native pseudo-addresses are EXCLUDED from `gold_coingecko_token_contracts` (per F3). They flow to the silver-input layer only.

---

## `coingecko_canonical_overrides_seed.csv` (NEW per PR #4398)

### Schema

| column | type | nullable | description |
|--------|------|----------|-------------|
| `chain` | varchar | NO | Lowercase chain slug (matches `gold_chains_metadata.chain`) |
| `contract_address` | varchar | NO | Lowercased contract address |
| `canonical_coingecko_token_id` | varchar | **YES** | The cg id we want as canonical for this `(chain, contract_address)`. **NULL means EXCLUDE this pair from `vw_coingecko_token_contracts_canonical` entirely** |
| `reason` | varchar | NO | Free-text WHY; required for audit trail. For NULL exclusions, also document where pricing is handled |
| `added_at` | date | NO | YYYY-MM-DD |
| `added_by` | varchar | NO | Engineer name |

### Purpose

`gold_coingecko_token_contracts` is SCD2-keyed at silver's natural key `(coingecko_token_id, chain, contract_address)` — this is correct because CG routinely keeps multiple `coingecko_token_id` values pointing at the same on-chain contract (rebrands, bridge variants, OFT-style address-sharing, CG-side metadata bugs).

Downstream consumers JOIN on `(chain, contract_address)` and need a single deterministic row per pair. The `vw_coingecko_token_contracts_canonical` view enforces that invariant via a 3-rule precedence; this seed is rules 2a + 2b:

1. **`gold_protocol_contracts` cross-ref** (rule 1, no seed needed) — if pc has `(chain, contract_address)` with matching `token_symbol`, prefer that cg row.
2. **`coingecko_canonical_overrides_seed` non-NULL** (rule 2a) — pick the cg row whose `coingecko_token_id` matches `canonical_coingecko_token_id`.
3. **`coingecko_canonical_overrides_seed` NULL** (rule 2b) — EXPLICIT EXCLUSION; drop the `(chain, contract_address)` from the canonical view entirely.

If none of the rules resolves a collision, the schema test on `vw_coingecko_token_contracts_canonical` fails loud (severity=error). The error message names the specific pair.

### When to add a row

The trigger is a TEST FAILURE:

- `unique_canonical_chain_contract_address` (severity=error) on `vw_coingecko_token_contracts_canonical` fires for a `(chain, contract_address)` pair.

Workflow:

1. **Identify the colliding cg ids** — query `gold_coingecko_token_contracts WHERE chain=X AND contract_address=Y AND is_current=true`. Inspect each cg row's `coingecko_token_id`, `token_symbol`, `decimals`, `source_system`.
2. **Categorize the collision**:
   - **Token rebrand** (CG kept legacy + new ID): pick the canonical id (usually shorter, the project's current preferred name).
   - **Bridge variant** (e.g., `wrapped-eth` vs `stargate-bridged-weth`): prefer the canonical wrapped variant over the explicit bridge id.
   - **CG metadata bug** (e.g., `wrapped-apecoin` wrongly points at `apecoin`'s contract): pick the canonical id (the one whose metadata is right).
   - **OFT / pegged stable that piggybacks** (e.g., USDT vs `usdt0`): cross-ref `gold_protocol_contracts.token_symbol` to confirm the canonical; rule 1 typically already handles these — add a belt-and-suspenders override row anyway.
   - **No correct cg id exists** (e.g., Tempo's pathUSD where all 4 CG ids are wrong): use `canonical_coingecko_token_id = NULL` to EXCLUDE; document the alternate pricing path in `reason`.
3. **Add the row** with a reason that documents the categorization. Future readers (Bolton, future-you, on-call bot) will lean on `reason` heavily.
4. **Verify**: `dbt seed -s coingecko_canonical_overrides_seed && dbt run -s vw_coingecko_token_contracts_canonical && dbt test -s vw_coingecko_token_contracts_canonical`.

Do NOT add a row here when:

- The contract isn't in `gold_coingecko_token_contracts` at all — that's `dim_chain_contract_addresses_seed`'s job (above).
- A specific cg id's price is wrong — that's `coingecko_price_overrides_seed` (sibling dir).

### Examples

```csv
ethereum,0x4d224452801aced8b2f0aebe155379bb5d594381,apecoin,CG metadata: wrapped-apecoin metadata points at apecoin canonical contract; pick apecoin as canonical,2026-05-10,peter
plasma,0xb8ce59fc3717ada4c02eadf9682a9e934f625ebb,tether,protocol_contracts confirms USDT (Tether); usdt0 is OFT variant. Belt-and-suspenders override on top of pc cross-ref rule,2026-05-10,peter
tempo,0x20c00000000000000000000014f22ca97301eb73,,Tempo 0x20c0...01eb73 is pathUSD per protocol_contracts; CG metadata has no correct cg_id (4 incorrect IDs claim address); EXPLICIT EXCLUSION from canonical view (NULL canonical_coingecko_token_id); pricing handled via $1.00 stablecoin peg in coingecko_price_overrides_seed (separate follow-up — schema needs by-contract extension),2026-05-10,peter
```

### Gotchas

- **NULL semantic is load-bearing** — the empty 3rd column means "exclude this pair", NOT "I forgot to fill it in". The view's anti-join filters NULL rows out of the canonical surface unconditionally; if you intended to pick a canonical and accidentally left it blank, the contract silently disappears from the view.
- **Reason field is operational, not optional** — documents the exclusion's pricing path so a future engineer doesn't break things downstream by JOINing through the canonical view and getting NULLs.
- The override is keyed on `(chain, contract_address)` and tested for uniqueness on the seed itself (`unique_canonical_overrides_chain_contract`). Don't double-row a pair; update the existing row when the canonical pick changes.
- Tempo pathUSD pricing is currently UN-PRICED in the canonical CG dim — both Tempo contracts are excluded with no fallback price wired up. Until the price-override-by-contract schema gap is closed (see follow-up in PR #4398 body), downstream consumers either inherit NULL or pin $1.00 in the cube layer. **Do not silently extend this pattern to other tokens** — it's an edge-case escape hatch, not a rule.

---

## Architecture rationale

### Fail-loud + explicit-override pattern

Rejected during the B2 deliberation: a heuristic fallback (alphabetic, source_rank, hash-bucket) that silently picks a winner per `(chain, contract_address)`. Form-fit; would mask new CG-side metadata changes by silently picking winners that may be wrong.

Adopted: the canonical view's schema test fails loud (severity=error) when no rule resolves a collision. Engineer adds an override row to this seed. The override is a documented, audit-trailed decision per pair, not a heuristic.

### Distinct charters between seeds in this directory

- `dim_chain_contract_addresses_seed.csv` is the IDENTITY layer — adds (cg_id, chain, contract) mappings CG misses.
- `coingecko_canonical_overrides_seed.csv` is the RESOLUTION layer — picks one cg_id when multiple exist for the same on-chain contract.

Zero overlap. If you find yourself wanting to add the SAME row to both, you're confusing the layers.

### Cross-references to seeds in OTHER directories

The third CG-related seed lives one directory over:

- **`models/dimensions/coingecko_token_prices/seeds/coingecko_price_overrides_seed.csv`** — corrects a SPECIFIC cg_id's PRICE on a SPECIFIC date when CG returned wrong/missing data. Different concern from the two seeds here: those are about identity mapping, this is about price values.

See `models/dimensions/coingecko_token_prices/seeds/CLAUDE.md` for the full charter on the price override seed (including the schema gap that prevents it from handling contract-level overrides today).

### SCD2 invariants (principle pointer)

Per Bolton's SCD2 audit, the invariants stack here is:

1. **Silver natural key includes the SCD2 dim's identity columns** — for `silver_coingecko_token_contracts`, that's `(coingecko_token_id, chain, contract_address)`. Multi-cg-id-per-contract is BY DESIGN.
2. **JOIN-key invariants live at the canonical view, not the SCD2 base** — the load-bearing `(chain, contract_address)` uniqueness goes on `vw_coingecko_token_contracts_canonical`, not on `gold_coingecko_token_contracts`.
3. **Fail-loud over heuristic fallback** — the canonical view test errors with the specific pair name; engineer responds with an explicit override.
4. **Explicit override seeds for known exceptions** — both seeds in this directory are operational defenses against CG's metadata noise; the seeds + their reason fields are the audit trail.

---

## Tests + invariants

### Preventive boundary defense (seed-level)

- `dim_chain_contract_addresses_seed`: the canonical-view test downstream catches duplicate-cg_id-claim-same-contract collisions. Seed-level tests focus on per-row not-null integrity.
- `coingecko_canonical_overrides_seed`: `unique_canonical_overrides_chain_contract` (severity=error) — the seed itself must be uniquely keyed on `(chain, contract_address)`. Two override rows for the same pair are ambiguous; update the existing row instead.

### Detective tests (gold-side)

- `unique_current_chain_contract_address` on `gold_coingecko_token_contracts` — DOWNGRADED to severity=warn per PR #4398. The invariant doesn't hold at silver's natural key (multi-cg-id per contract is BY DESIGN). Warn kept as a perpetual canary for new collisions; the LOAD-BEARING error is on the canonical view.
- `unique_canonical_chain_contract_address` on `vw_coingecko_token_contracts_canonical` — severity=error. Failure surfaces the specific pair needing an override.

---

## Maintenance cadence

No regular cadence — these are correction/expansion seeds. Edits triggered by:

- `dim_chain_contract_addresses_seed`: new chain onboarding; new token deployment CG missed; native pseudo-address gap.
- `coingecko_canonical_overrides_seed`: `unique_canonical_chain_contract_address` test failure (specific pair surfaced in error message).

When in doubt, the test failure tells you which seed to edit. If neither test fired and you're still confused, ask Bolton or check the parent `CLAUDE.md`.
