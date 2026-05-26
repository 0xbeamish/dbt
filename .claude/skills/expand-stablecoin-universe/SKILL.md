---
name: expand-stablecoin-universe
description: Use when expanding a chain's stablecoin universe for nextgen — translates legacy fact_<chain>_stablecoin_premint_addresses + _bridge_addresses + _contracts into protocol_contracts crosswalk rows, greps legacy macros for hardcoded addresses, stages CSV edits, runs the dim seed locally, emits a per-chain inventory doc, and opens a PR. v1 = legacy authority only; on-chain top-holders / web research / bridge-protocol enumeration are forward phases.
---

# Expand Stablecoin Universe

Proactive hardening skill for stablecoin supply correctness on nextgen. The Ethereum onboarding miss — premint + bridge addresses that gate `Circulating Supply` vs. `Total Supply` were never ported from legacy — is the failure this skill exists to prevent.

Invoked two ways:
- **From the orchestrator**: `onboard-nextgen-chain` Stage 2.5 calls this skill after seeds + config land and before medallion code is written.
- **Directly**: `/expand-stablecoin-universe <chain>` for retroactive sweeps on already-onboarded chains. Idempotent — re-runs are cheap and emit a no-op when nothing's missing.

## Arguments

- `chain` (required): Lowercase chain name (e.g., `ethereum`, `arbitrum`).
- `--dry-run` (optional): Compute proposed rows + show summary, but skip CSV edits + dbt seed + PR creation. Useful for first-pass inspection.
- `--no-pr` (optional): Stage CSVs and emit the inventory doc, but don't open a PR. User commits and pushes manually.

## Guardrails (MUST / DO NOT)

**MUST**
- Preserve symmetric application of the `reserve_address_exclusion` umbrella across all chains, per `nextgen_dbt/documentation/metrics/flavors/scrubbed.md`. Do not recreate legacy's per-chain asymmetry.
- Emit **N crosswalk rows per address** when an address is linked to multiple tokens (multi-token bridges). One crosswalk row per `(contract_address, linked_token_address)` pair. Never deduplicate into a single `protocol_contracts` row that loses linkage cardinality. See `nextgen_dbt/documentation/metrics/protocol_contracts_unified_design.md` §2.A.ii and §2.B (Polygon PoS bridge worked example).
- Append-only on both seeds. Existing rows are immutable — re-runs add deltas; they never rewrite. SCD2 history is preserved this way (see `expand-scd2-schema` skill's recovery procedure for the column-shape case).
- Lowercase every address before staging. Both seeds use lowercase; mixed-case in the legacy SQL VALUES literals must be normalized.
- Flag every row the skill cannot auto-confidence in the PR body. Cases that warrant flagging:
  - `protocol_code` cannot be resolved from `protocols_seed.csv` (no inference fallback succeeded)
  - `linked_token_address` doesn't appear in `protocol_contracts_seed.csv` as a `contract_type='token'` row
  - Address appears in BOTH legacy `_premint_addresses` AND `_bridge_addresses` (ambiguous classification)
  - Address already exists in `protocol_contracts_seed.csv` with a DIFFERENT `contract_type` than what the legacy table implies
- Reference the in-flight EVM pipeline hardening initiative (`nextgen_dbt/documentation/planning/2026-05-25-evm-pipeline-hardening-initiative.md`) in the PR body's post-merge checklist — crosswalk row changes propagate through `fact_evm_address_balances` upstream-change detection, which is part of that initiative.

**DO NOT**
- Edit legacy `models/staging/<chain>/fact_<chain>_stablecoin_*` files or related seeds. Legacy is read-only authority.
- Delete rows from either `protocol_contracts_seed.csv` or `protocol_contracts_token_relationships_seed.csv`. Row addition is the only insertion shape; row removal is out of scope for this skill (use the `expand-scd2-schema` recovery procedure if you genuinely need it).
- Modify existing rows EXCEPT via the Phase 1.5 hygiene-audit pathway. The hygiene audit may stage in-place edits to a strictly-bounded set of attribute columns (`protocol_code`, `description`, `token_symbol`, `token_name`, `peg_currency`, `decimals`) ONLY when the resolution ladder yields a high-confidence inferred value. NEVER touch columns that participate in the surrogate or natural key (`chain`, `vm_type`, `contract_address`), and NEVER touch SCD2 retire signals (`is_active`, `deprecated_date`) — those require explicit operator intent. The carve-out exists because attribute corrections (e.g. `protocol_code='unknown'` → `'tether'` for a Tether Treasury row) need to flow through SCD2 cleanly: bronze re-derives the surrogate from `(chain, contract_address)` which doesn't change, silver produces a new SCD2 version with fresh `effective_start_ts`, and the prior `is_current=TRUE` row drops to history — the canonical attribute-correction mechanism per `nextgen_dbt/models/dimensions/CLAUDE.md` "Surrogate-key derivation hazard for in-place FK fixes" (the *unsafe* shape is editing the FK without recomputing the surrogate; attribute-only edits on non-surrogate columns are safe by construction).
- Run `dbt run` or `dbt build` against `--target prod`. Nextgen runs default to dev mirrors. Surface the production-rebuild command in the PR description for the user to execute manually post-merge (see CLAUDE.md "Production target safety").
- Skip dbt parse verification after seed edits. SCD2 churn on the dims is expected; schema errors are not. Per memory `feedback_validate_compiled_sql_not_dbt_logs`: validate the compiled SQL, not just the dbt log message.
- Invent protocol_codes. If a legacy comment implies a bridge protocol (e.g., `-- Wormhole`) and that protocol isn't in `protocols_seed.csv`, flag for review rather than auto-creating a protocols row.

## Relationship-type vocabulary (downstream-metric impact)

The crosswalk's `relationship_type` is what the `_scrubbed` flavor consults to decide whether a `(holder, token)` pair counts toward circulating supply. Four values in v1; ratified in `nextgen_dbt/documentation/metrics/protocol_contracts_unified_design.md` §2.A.iii.

| `relationship_type` | What it semantically means | Excluded from `_scrubbed` circulating? | Effect on downstream supply metrics |
|---|---|---|---|
| `token_issuer_held` | The address holds the linked token as issuer-controlled pre-distribution / treasury reserves (Tether Treasury × USDT, crvUSD LLAMMA controllers × crvUSD, Ethena MintingV2 × USDe). | **YES** — excluded | Holder's balance of the linked token drops out of `circulating_supply`. Surfaces in `premint_supply` or `treasury_supply` component triple, depending on the dim row's `contract_type`. |
| `token_bridge_lock` | The address is a bridge contract holding the canonical-chain token, locked while wrapped supply exists on a destination chain (USDT × Polygon Matic Bridge, USDS × USDS Wormhole). | **YES** — excluded | Drops out of `circulating_supply`. Surfaces in `bridged_supply` component triple. |
| `token_wrap_mint` | The address is the mint authority on a destination chain that mints the wrapped version of the linked source token (Wormhole wrap-mint authority on Solana minting Wormhole-wrapped USDC). | **YES** — excluded | Drops out of `circulating_supply`. Surfaces in `wrap_mint_supply` component triple. |
| `token_collateral_circulating` | The address (typically a third-party protocol, not the token's issuer) holds the linked token as collateral / circulating analytics use (MakerDAO USDC PSM × USDC; FDUSD at Binance-peg bridge in #5162). | **NO** — analytics-only | **Counts normally** in `circulating_supply`. The relationship is recorded in the crosswalk for provenance + visibility (e.g. via `vw_protocol_contracts_token_relationships_enriched`) but does NOT remove balance from supply calculations under `_scrubbed`. |

**Naming convention** (governs future extensions): suffix tells you the semantic at a glance — `*_held` / `*_lock` / `*_mint` → exclusion-flavored (drops from circulating supply); `*_circulating` → analytics-flavored (counts in circulating, recorded for provenance). Adding a new enum value requires a ratification step against `protocol_contracts_unified_design.md` §2.A.iii — don't invent values ad hoc.

**Two-filter derivation reminder:** `contract_type` decides *which supply component bucket* the row falls into (the 5 component triples: `bridged_*`, `treasury_*`, `premint_*`, `peg_stability_*`, `wrap_mint_*`). `relationship_type` decides *whether the bucket excludes from circulating* under a given flavor. Both filters must match a flavor's IN-lists for exclusion to apply — neither alone is sufficient. See `references/relationship-type-mapping.md` for the canonical legacy → `(contract_type, relationship_type)` mapping table including edge cases.

## Workflow

### Phase 0 — Identify chain + sanity-check inputs

1. Confirm `chain` is a recognized chain in `nextgen_dbt/models/dimensions/chains/seeds/chains_seed.csv`. If not, abort: "Run `/onboard-nextgen-chain <chain>` Stage 2 first."
2. Confirm the chain is `is_stablecoin_supported = TRUE` in `chains_seed.csv`. If FALSE, abort with: "Chain `<chain>` has `is_stablecoin_supported=FALSE`; no stablecoin universe to expand. Set the flag in chains_seed.csv if this is wrong."
3. Probe which legacy tables exist for the chain. Use the `legacy-source-queries.sql` `TABLES_EXIST` query block (via `/snowflake-query`):
   ```
   SELECT table_name FROM PC_DBT_DB.INFORMATION_SCHEMA.TABLES
   WHERE table_schema = 'PROD'
     AND table_name IN (
       'FACT_<CHAIN>_STABLECOIN_CONTRACTS',
       'FACT_<CHAIN>_STABLECOIN_PREMINT_ADDRESSES',
       'FACT_<CHAIN>_STABLECOIN_BRIDGE_ADDRESSES'
     )
   ```
4. Build a coverage map. Common patterns:
   - `_contracts` only → chain has a stablecoin universe but no reserve-address coverage in legacy. Forward phases (top-holder analysis) will matter more here.
   - `_premint_addresses` only → most chains. Bridge-side gaps are expected; flag for forward-phase follow-up.
   - All three → ethereum, tron. Densest legacy coverage.
   - None → most likely a brand-new chain. Skill emits an inventory doc anchored on `protocol_contracts_seed.csv` rows only and exits with no proposed crosswalk rows.

### Phase 1 — Snapshot current nextgen state

Read the two seeds and filter to this chain:
- `nextgen_dbt/models/dimensions/protocol_contracts/seeds/protocol_contracts_seed.csv` — rows where `chain=<chain>` AND `asset_class='stablecoin'`. Also pull rows where `chain=<chain>` AND `contract_type IN ('treasury', 'bridge', 'peg_stability_mechanism', 'premint')` — the live `_scrubbed` exclusion umbrella per `nextgen_dbt/documentation/metrics/flavors/scrubbed.md`. (`wrapper`, `pegkeeper`, `psm` are descriptively valid `contract_type` values per the unified design doc but are NOT currently in the live exclusion list; see `references/relationship-type-mapping.md` "Discrepancy note" for the rationale.)
- `nextgen_dbt/models/dimensions/protocol_contracts/seeds/protocol_contracts_token_relationships_seed.csv` — rows where `chain=<chain>`.

Compute summary counts:
- N stablecoin token rows (`contract_type='token'` + `asset_class='stablecoin'`)
- N existing exclusion-eligible rows by `contract_type`
- N crosswalk rows by `relationship_type`
- The set of `(contract_address, linked_token_address)` pairs already covered

These counts go into the inventory doc and the PR body.

### Phase 1.5 — Existing-row hygiene audit

Before translating legacy authority into new rows (Phase 2), audit the EXISTING rows surfaced in Phase 1 for inferable corrections. The motivating case is the kaia /expand-stablecoin-universe dry-run on 2026-05-26: the same Tether Treasury address `0x5754284f345afc66a98fbb0a0afe71e0f007b949` already had `protocol_code='tether'` on ethereum + avalanche, but `protocol_code='unknown'` on kaia + celo — a clear miss that the resolution ladder (Phase 2.D step 2) would have caught had it been applied to existing rows, not just new ones. Phase 2's resolution ladder runs against new proposals; Phase 1.5 runs that same ladder against existing rows.

#### Rule H1 — `protocol_code='unknown'` (or blank) with inferable linked-token protocol

Scope: rows in `protocol_contracts_seed.csv` for this chain where `protocol_code` is `'unknown'` or empty.

For each such row, identify the linked token:
- For `contract_type IN ('treasury', 'bridge', 'premint', 'peg_stability_mechanism')`: the linked token is the row's `parent_contract_address` (when populated).
- For rows that appear as `contract_address` in `protocol_contracts_token_relationships_seed.csv`: the linked token is `linked_token_address` (potentially N of them).

Apply the resolution ladder (Phase 2.D) to infer a candidate `protocol_code`:
1. **Same-address-cross-chain match (HIGH confidence)**: if the SAME `contract_address` exists in `protocol_contracts_seed.csv` on another chain with a known `protocol_code` that is NOT `'unknown'`, inherit it. (Worked example: `0x5754284f...` is `tether` on ethereum + avalanche → kaia + celo can confidently inherit `tether`.)
2. **Linked-token protocol inheritance (HIGH confidence)**: if the linked token has a known `protocol_code` in `protocol_contracts_seed.csv` (e.g., USDT → `tether`, USDC → `circle`), inherit it.
3. **Single-protocol crosswalk consensus (MEDIUM confidence)**: if the row is referenced by multiple crosswalk rows that all point to tokens with the same `protocol_code`, inherit it.
4. **Conflicting candidates or no inference (LOW confidence)**: surface for analyst review; do NOT auto-stage.

#### Rule H2 — Generic legacy description with known protocol

Scope: rows whose `description` is a generic legacy phrase (e.g., `"Un-released Supply"`, `"Treasury Address"`, empty) AND whose `protocol_code` is being corrected by Rule H1 to a known value.

When Rule H1 yields a HIGH-confidence protocol_code, optionally upgrade `description` to a more specific phrase that mirrors the ethereum / avalanche convention for the same address pattern (e.g., `"Tether Treasury - USDT un-released supply on <chain>"`). This is opportunistic — skip if the description is already specific.

#### Auto-stage criteria

- **HIGH confidence + safe-to-edit columns**: auto-stage the in-place edit in Phase 5. The PR body's "Hygiene corrections" section lists each edit with its inference path so the reviewer can validate.
- **MEDIUM confidence**: stage the edit but mark `[REVIEW REQUIRED]` in the PR body. Reviewer can accept or reject pre-merge.
- **LOW confidence**: surface as a flag-only finding; do NOT auto-stage. Add to the "Manual-review queue" in the PR body.

#### Cross-chain pattern detection (informational)

If Rule H1 finds the SAME address on multiple chains with the SAME hygiene issue (e.g., `0x5754...` is `unknown` on both kaia AND celo), surface this as a cross-chain pattern in the PR body — even though this skill run only auto-fixes the `<chain>` invoked. The pattern motivates the next operator to run `/expand-stablecoin-universe <other_chain>` to close the parallel gap. Do NOT broaden the current PR's scope to fix multiple chains — keep each chain's correction in its own PR for reviewability.

#### When hygiene findings exist but Phase 2 yields 0 new rows

If the chain is fully covered against legacy authority (Phase 2 = 0 new rows) BUT Phase 1.5 surfaces hygiene findings, the skill does NOT no-op exit. It continues to Phase 5+ to stage and PR the hygiene corrections alone. The PR title becomes:
```
fix(stablecoins): correct <chain> protocol_contracts hygiene — <N> rows
```
instead of the standard `feat(stablecoins): expand <chain> universe ...`.

### Phase 2 — Translate legacy authority into proposed rows

Run the three legacy queries in `references/legacy-source-queries.sql`. For each row:

**A. `_contracts` rows** → propose `protocol_contracts_seed.csv` rows where the stablecoin contract isn't already in nextgen:
- `chain`, `vm_type` from chain config
- `contract_address` (lowercased)
- `contract_type='token'`, `contract_subtype='erc20'` (or per-VM equivalent)
- `asset_class='stablecoin'`, `peg_currency='USD'` (or inferred — see relationship-type-mapping reference)
- `protocol_code` inferred via the resolution ladder (see Phase 2.D below)
- `token_symbol`, `token_name` from the legacy `_contracts` table if present
- `source_system='legacy_migration'`, `source_identifier='<chain>_<symbol>'`
- `is_active=True`

**B. `_premint_addresses` rows** → propose:
1. `protocol_contracts_seed.csv` row for the premint address IF not already present:
   - `contract_address` = legacy `premint_address` (lowercased)
   - `contract_type='premint'`
   - `protocol_code` = inferred (see Phase 2.D)
   - `description` carries the comment from the legacy SQL (`-- Un-released Supply`, `-- crvUSD pegKeeper`, etc.). Parse comments from the .sql file when available — they're the only semantic context legacy carries.
2. `protocol_contracts_token_relationships_seed.csv` row:
   - `chain=<chain>`, `contract_address=<premint_address>`, `linked_chain=<chain>`, `linked_token_address=<stablecoin_contract>`
   - `relationship_type='token_issuer_held'`
   - `source_identifier='migrated_from_legacy_premint_addresses'`
   - `active_from='1970-01-01'`, `active_to=''`
   - `notes` = the comment from the legacy SQL, or `"Migrated from fact_<chain>_stablecoin_premint_addresses"` as fallback

**C. `_bridge_addresses` rows** → propose same shape as B, except:
- `contract_type='bridge'` on the `protocol_contracts_seed.csv` side
- `relationship_type='token_bridge_lock'` on the crosswalk side
- `source_identifier='migrated_from_legacy_bridge_addresses'`

**D. `protocol_code` resolution ladder** — apply in order, stop at first match:
1. If `protocols_seed.csv` has a row whose name or alias matches the legacy SQL comment (e.g., `-- Wormhole` → `wormhole`, `-- Polygon` → `polygon_pos`), use it.
2. If the address is for a stablecoin already in nextgen with a known `protocol_code` (e.g., USDT → `tether`, USDC → `circle`), inherit that.
3. If the bridge protocol is recognizable from the comment AND in `protocols_seed.csv`, use that.
4. Otherwise: `protocol_code=<linked_stablecoin_protocol_code>` (e.g., `tether` for USDT bridges) AND flag the row in the PR body for manual review of `protocol_code`.

### Phase 3 — Semantic scan for chain-applicable inline literals

Legacy carries chain-specific exemptions inline in macros — not in the dim tables. The **canonical example** (surfaced by the first dry-run on ethereum): `stablecoin_metrics_automatic_labels.sql` exempts the pair `(0x47ac0Fb4..., 0xc5f0f7b6...)` from zeroing — the Binance-peg bridge address paired with FDUSD. That pair has no crosswalk row, yet the macro carries the semantic via an inline literal. The tron dry-run later surfaced a different shape: the same macro's `{% if chain in ('ethereum', 'tron') %}` branch emits the *same* literal for tron, but tron's base58 addresses can never match a 0x-prefixed string — so the literal is structurally dead code on tron, not a real finding.

**Why this phase is semantic-first, not regex-first.** Earlier iterations of this phase used regex (`0x[0-9a-fA-F]{40}`) to extract candidates, then fired an Agent to classify them. That architecture has two failure modes the tron run exposed:

1. **Format bias**: a 0x-prefixed regex silently misses literals on non-EVM chains (base58 on tron / solana, NEAR string IDs, Cosmos bech32). The Agent never gets a chance to reason about them.
2. **Reachability invisible to the regex**: the FDUSD literal *matched* the regex for tron, but is unreachable for tron data because tron addresses aren't 0x-prefixed. Only a semantic check catches this.

Both failures collapse if the Agent does both extraction and reachability classification in one pass — there's no benefit to pre-filtering with a heuristic that throws away the very semantic context the Agent needs. Compiled consumer SQL files are small (~few KB), well within a single Agent invocation's context.

#### Step 3.1 — Identify per-chain consumer models

For the chain being processed, locate the model(s) that invoke each shared stablecoin macro with `chain='<chain>'` bound:

| Macro | Per-chain consumer model |
|---|---|
| `stablecoin_metrics_automatic_labels` | `models/projects/<chain>/core/ez_<chain>_stablecoin_metrics_by_address_with_labels.sql` |
| `agg_chain_stablecoin_transfers` | `models/staging/<chain>/fact_<chain>_stablecoin_transfers.sql` |

Verify by `grep -l '<macro_name>'`. The chain arg is bound as the first positional argument inside the `{{ macro(...) }}` invocation. If a consumer model doesn't exist for the chain, log "no compile target found for <macro> on <chain>" and skip the compile step for that macro — nothing to scan.

#### Step 3.2 — Compile the consumer model

Run `dbt compile` (legacy root project, not nextgen) to render the model with all Jinja resolved:

```bash
cd ~/Projects/dbt && set -a && source .env.local && set +a
./venv/bin/dbt compile -s ez_<chain>_stablecoin_metrics_by_address_with_labels
./venv/bin/dbt compile -s fact_<chain>_stablecoin_transfers
```

The compiled output lands in `target/compiled/artemis_dbt/models/.../<model>.sql`. Locate by **exact model name**, not a chain-wide glob:

```bash
find target/compiled -name "ez_<chain>_stablecoin_metrics_by_address_with_labels.sql" | head -1
find target/compiled -name "fact_<chain>_stablecoin_transfers.sql" | head -1
```

**Do NOT use a broad pattern like `*<chain>*stablecoin*`** — `dbt compile -s <model>` transitively compiles the model's upstream dependencies, which for these consumers includes the legacy authority models `fact_<chain>_stablecoin_contracts`, `fact_<chain>_stablecoin_premint_addresses`, and `fact_<chain>_stablecoin_bridge_addresses`. Those authority models contain the legacy data itself — handing them to the Agent would surface every Phase 2 row as a Phase 3 finding, pure noise. Always target the compiled consumer's exact file path.

The compile may emit hundreds of deprecation warnings — that's normal; check for command exit success, not the deprecation count.

#### Step 3.3 — Per-chain raw models (no compile needed)

Per-chain `models/staging/<chain>/fact_<chain>_stablecoin_*.sql` files (excluding `_premint_addresses` / `_bridge_addresses` / `_contracts` which Phase 2 already consumed) are already chain-scoped by directory — no compile needed. Pass the raw `.sql` to the Agent in Step 3.4.

#### Step 3.4 — Semantic scan (single Agent invocation per file)

The scan target set is:
- The two compiled consumer files from Step 3.2 (exact paths).
- Each per-chain raw `.sql` from Step 3.3, EXCEPT `_premint_addresses` / `_bridge_addresses` / `_contracts` (Phase 2 sources).

For each file in the scan set, fire one Agent invocation (subagent_type `general-purpose`, expected output ~500-1000 tokens) with this prompt:

> Context: I'm processing chain `<chain>` for the `expand-stablecoin-universe` skill (file `.claude/skills/expand-stablecoin-universe/SKILL.md`, Phase 3 semantic scan). The chain's native address format is `<address_format>` (e.g. "0x-prefixed 40-hex-char EVM" / "base58 tron" / "base58 solana" / "Cosmos bech32" / "NEAR string ID with `.near` suffix"). Look up the address format from `chains_seed.csv` vm_type if you need to confirm.
>
> File: `<path>`. Full contents:
> ```sql
> <file content>
> ```
>
> Your job: enumerate every hardcoded identifier-like literal in this file (quoted strings that could be a contract address, account address, or peg-mechanism address), regardless of format. For each:
>
> 1. **Literal**: the exact string + line number.
> 2. **Paired identifier** (if structurally apparent — e.g., `AND lower(contract_address) = lower('0x...')` syntax): the paired token/contract.
> 3. **Reachable for chain `<chain>`?** YES if the literal's format matches the chain's native address format AND the surrounding SQL structure could see it match real data. NO if it's a different format (e.g. 0x literal in tron context) — that's structural dead code emitted by a macro shared with a different chain. Address-zero sentinels (`0x0000...0000` and chain-equivalents) are also NO — mint/burn detection, not custody addresses.
> 4. **Structural intent** (if reachable): zeroing-from-supply / exempting-from-zeroing / label-join-key / test-fixture / other (specify).
> 5. **Proposed action**:
>     - If reachable + zeroing → `(contract_type=<bridge|premint|treasury|peg_stability_mechanism>, relationship_type=<token_issuer_held|token_bridge_lock|token_wrap_mint>)` per `references/relationship-type-mapping.md`.
>     - If reachable + exempting-from-zeroing (the FDUSD-at-Binance-bridge pattern) → `relationship_type='token_collateral_circulating'` (analytics-only, NOT in `_scrubbed` exclusion list).
>     - If unreachable for this chain → `MACRO_DESIGN_QUIRK` — track for follow-up but no crosswalk row.
>     - If reachable + already covered by Phase 2 (a literal mirror of a `_premint_addresses` / `_bridge_addresses` row that already exists in the seed) → `ALREADY_COVERED` — skip.
>     - If reachable but role unclear → `NEEDS_ANALYST_REVIEW` with your best-guess classification + reason.
>     - **If the literal looks like a SENTINEL** — i.e. it could be a chain-name discriminator (`'ethereum'`, `'solana'`, `'tron'` as filter or tag values), a category label (`'market_maker'`, `'cex'`, `'token'`, `'bridge'`), a separator (`'-'`, `'|'`, `':'`), an empty-string token, or a value that's clearly not an on-chain identifier — **still surface it under `NEEDS_ANALYST_REVIEW` with the note `"appears to be a sentinel (<chain-name | category | separator | …>) — please confirm before treating as non-actionable"`**. Do NOT silently filter sentinels out. The analyst should explicitly discern each one. This is intentional: silent filtering on the LLM side risks hiding a real finding that happens to look like a sentinel at first glance (e.g., a small base58 string that's actually a token-address shorthand).
> 6. **Confidence**: high / medium / low.
>
> Output a structured list. Empty list is a valid response (and the common case for fully-aligned chains). Do NOT hallucinate findings — only report literals you can find in the provided file content.

Pass the Agent's full file content, not an excerpt — context size is fine, and lookups for structural context are easier with the whole file.

#### Step 3.5 — Surface findings

Aggregate the Agent's structured output across all scanned files. Filter to findings where `proposed_action` is not `ALREADY_COVERED` (those are noise). Group by `proposed_action`:

- **Crosswalk row candidates** (`relationship_type=...`): surface in PR body section "Inline legacy macro literals — proposed crosswalk rows for analyst review", each with file:line, literal, paired identifier, Agent's intent + confidence + classification, plus a pre-formatted CSV row to paste into `protocol_contracts_token_relationships_seed.csv`.
- **Macro-design quirks**: surface in PR body section "Macro-design quirks — no crosswalk action, track for legacy cleanup". Each with file:line, literal, Agent's reasoning. These don't block the PR but accumulate as input for future legacy-macro refactors (e.g., splitting an over-broad `{% if chain in ('ethereum', 'tron') %}` branch into per-chain literals).
- **Needs analyst review**: surface separately with a clear "Agent couldn't classify confidently — please review."

**Do not auto-stage rows for any Phase 3 finding.** Agent output is informational; analyst judgment is mandatory before committing crosswalk rows.

### Phase 4 — Deduplicate vs. existing crosswalk + emit deltas

For each proposed row, check against the Phase 1 snapshot:
- `protocol_contracts_seed.csv` proposal: skip if `(chain, contract_address)` already present
- `protocol_contracts_token_relationships_seed.csv` proposal: skip if `(chain, contract_address, linked_chain, linked_token_address, relationship_type)` already present

No-op exit requires BOTH conditions:
- 0 new rows from Phase 2 (legacy authority fully covered)
- 0 hygiene findings from Phase 1.5 (no inferable corrections on existing rows)

If both hold → emit the no-op message and exit cleanly:
> "Chain `<chain>` is fully covered against legacy authority and existing rows pass hygiene audit. 0 new rows proposed, 0 hygiene corrections. Forward phases (on-chain top-holders, web research) may still find gaps — see SKILL.md Future phases."

If only Phase 2 = 0 but Phase 1.5 has findings → DO NOT no-op exit. Continue to Phase 5+ with the hygiene corrections as the sole work surface (see Phase 1.5 "When hygiene findings exist but Phase 2 yields 0 new rows").

If `--dry-run` was passed → print the delta summary table (new rows + hygiene corrections, separated) and exit before any file edits.

### Phase 5 — Stage CSV edits + run dbt seed locally

1. Create or check out a feature branch: `expand-stablecoin-universe/<chain>` for the standard append-mode case, or `fix-stablecoin-hygiene/<chain>` for hygiene-only PRs (Phase 2 = 0, Phase 1.5 > 0). Use the current branch if it already matches either pattern.
2. **For new rows (Phase 2 output):** append proposed rows to both CSVs. Preserve column order exactly as the header line (see existing files for the canonical order).
3. **For hygiene corrections (Phase 1.5 output):** apply in-place edits via `Edit` tool calls on the seed CSV. Edits MUST stay within the bounded column set declared in the guardrails (`protocol_code`, `description`, `token_symbol`, `token_name`, `peg_currency`, `decimals`). Use precise `old_string` matches that include enough surrounding context (entire line is safest) to ensure the edit lands on the exactly intended row. Never use `replace_all` for hygiene edits — every correction is row-specific. After each edit, the same row's surrogate-affecting columns (`chain`, `vm_type`, `contract_address`) MUST be byte-identical to the pre-edit state, so the SCD2 mechanism produces a clean attribute-update (new row with fresh `effective_start_ts`, prior row demoted to `is_current=FALSE`) rather than a stranded surrogate.
4. Run dbt seed via `/dbt` skill — **use the seed names (with `_seed` suffix), not the gold model names**:
   ```
   dbt seed --project-dir nextgen_dbt --select protocol_contracts_seed protocol_contracts_token_relationships_seed --full-refresh
   ```
   Expected: parse succeeds, both seeds load with the new row counts. dbt's log shows `CREATE <n>` per seed where `<n>` is the data-row count (header excluded). If you accidentally use `gold_protocol_contracts` or `gold_protocol_contracts_token_relationships` (model names), dbt emits `"No nodes selected!"` — silent no-op, NOT an error you'll spot without checking the row count.
5. Validate the seed loaded correctly. **dbt's log itself is the local-iteration check** — it prints `CREATE <n>` per seed where `<n>` is the data-row count (header excluded). For pure-append runs, confirm `<n>` matches `pre-edit row count + rows appended`. For hygiene-only runs, the row count is UNCHANGED (in-place edits don't shift the count); confirm `<n>` matches the pre-edit count and spot-check the corrected rows by `grep`ing for the address + new value. If either check fails, inspect the CSV before going further.

   The local clone surfaces that `dbt seed` writes to are zero-copy snapshots refreshed daily by Dagster — implementation detail of the dev workflow, **not the canonical surface to document or anchor validation on**. For validation worth recording in the PR body, query prod directly:

   ```sql
   -- Pre-merge baseline: what's currently in prod for this chain.
   -- Run this BEFORE editing the CSV so you have a comparison number.
   SELECT relationship_type, COUNT(*) AS n
   FROM RAW.PROTOCOLS_METADATA.protocol_contracts_token_relationships_seed
   WHERE chain = '<chain>'
   GROUP BY relationship_type ORDER BY n DESC;

   -- Post-merge verification: after Dagster re-materializes the bronze/silver/gold
   -- model stack downstream of the merged seed. Query against the gold-layer view
   -- consumers actually read.
   SELECT relationship_type, COUNT(*) AS n
   FROM GOLD.PROTOCOLS_METADATA.PROTOCOL_CONTRACTS_TOKEN_RELATIONSHIPS
   WHERE chain = '<chain>'
   GROUP BY relationship_type ORDER BY n DESC;
   ```

   Post-merge counts should differ from pre-merge baseline by exactly the rows added in the PR — partitioned by `relationship_type` so misclassified rows surface (e.g. all rows landing as `token_issuer_held` when some should be `token_bridge_lock` — a flat `COUNT(*)` would silently miss this). If the gold-view count hasn't moved post-merge, Dagster's downstream models haven't picked up the seed yet — the gold view is a VIEW layered on the materialized model stack, not directly on the seed table. Wait for the next Dagster cycle.

   Note: the seeded crosswalk table doesn't carry an `is_current` flag — it's already the deduped current state. The `is_current` filter applies to `PROTOCOL_CONTRACTS` (the dim with SCD2 history), not to the relationships crosswalk.

### Phase 6 — Emit per-chain inventory doc

Target path: `nextgen_dbt/documentation/metrics/dim_tables_by_chain/<chain>.md`. Template: `nextgen_dbt/documentation/metrics/dim_tables_by_chain/ethereum.md`.

**Critical: check whether the file already exists before writing.**

- **If the file does NOT exist** (new chain inventory): use `Write` to create from scratch with the structural template below.
- **If the file EXISTS with substantive content** (common — chains like ethereum, solana, polygon already have Lens 1 / Lens 3 work filled by Peter / Joanna): **do NOT use `Write` — it would overwrite the existing content and destroy hand-curated analyst work.** Use targeted `Edit` calls instead to AUGMENT:
  - Update the status line to note the skill run that added new rows (`"Crosswalk coverage closure (<date>) via /expand-stablecoin-universe <chain> — see § ... below"`)
  - Insert a NEW section near the bottom (before "Cross-references" if present) titled `## <Topic> gap closure (<date>)` — e.g. `## EURC shared-authority gap closure (2026-05-25)` — that documents the specific gap found, the rows added, and expected drift impact.
  - Fix any clearly outdated metadata if it's adjacent to your change (e.g. an issuer marked "TBD by Peter" that the skill's investigation has identified) — but stay narrow; don't restructure unrelated sections.
  - Leave all other existing sections (Lens 1 file:line citations, Lens 3 per-contract breakdowns, drift correlation, etc.) untouched.

**When creating from scratch, required sections:**
- **Header** with chain name, purpose ("legacy premint/bridge dim-table file references + per-contract breakdown for `<chain>`"), and current status (Lens 1 / Lens 3 fill state).
- **Per-stablecoin breakdown**: for each stablecoin contract on the chain, list the premint + bridge addresses now staged in the crosswalk, with notes from the source comments.
- **Legacy source SQL refs** with file paths and line ranges for `_premint_addresses` + `_bridge_addresses` files.
- **Macro coverage notes**: which macros UNION which legacy tables, plus any inline literals surfaced in Phase 3 (and their disposition).
- **Drift contribution placeholders**: leave as `<TBD — populate after first Quality Hub round-trip>` — this is the Phase 7 forward-extension to fill in from QH parity tightening.

### Phase 7 — Open PR

Commit, push, and open a PR. Title depends on the work shape:
- Append-mode (Phase 2 added rows, with or without hygiene corrections):
  ```
  feat(stablecoins): expand <chain> universe — premint + bridge translation from legacy
  ```
- Hygiene-only (Phase 2 = 0, Phase 1.5 > 0):
  ```
  fix(stablecoins): correct <chain> protocol_contracts hygiene — <N> rows
  ```

PR body structure (use a HEREDOC per CLAUDE.md commit guidance):
- **Summary** — counts: N new `protocol_contracts` rows, M new crosswalk rows (both grouped by `relationship_type`), K hygiene corrections (grouped by rule: H1 protocol_code, H2 description).
- **Hygiene corrections** (when Phase 1.5 staged in-place edits): one bullet per edited row with `(chain, contract_address)` + `column: before → after` + the inference path (e.g. "Rule H1.1 — same-address-cross-chain match against ethereum + avalanche `tether`"). Mark each entry HIGH / MEDIUM / `[REVIEW REQUIRED]` per the auto-stage criteria. Reviewers can revert any specific row by removing the line from the commit.
- **Cross-chain hygiene patterns** (when Phase 1.5 detected the same issue on chains not being fixed in this PR): one bullet per pattern, naming the affected chains and the suggested next invocation (e.g. "Same `unknown` protocol_code issue on `celo` for `0x5754...`. Suggest running `/expand-stablecoin-universe celo` to close the parallel gap.").
- **Inventory doc** — link to `dim_tables_by_chain/<chain>.md`.
- **Manual-review queue** — every row flagged in Phase 2.D step 4, Phase 3, or Phase 1.5 LOW confidence, with the specific concern (e.g., "USDT bridges inherited `protocol_code='tether'` — refine to `wormhole` / `polygon_pos` / `axelar` per source comments"). 
- **Post-merge checklist**:
  - [ ] User runs production rebuild for the two dims: `dbt seed --project-dir nextgen_dbt --select protocol_contracts_seed protocol_contracts_token_relationships_seed --full-refresh --target prod`
  - [ ] Dagster re-materializes downstream cubes (`fact_evm_address_balances` + `agg_daily_evm_token_supply` + Quality Hub views) — see `nextgen_dbt/documentation/planning/2026-05-25-evm-pipeline-hardening-initiative.md` for the upstream-change detection plumbing that makes this propagate
  - [ ] Re-run `/expand-stablecoin-universe <chain>` to confirm idempotent no-op
  - [ ] Spot-check Quality Hub parity for affected contracts: query `CORE.QUALITY_HUB` for `chain='<chain>'` and the touched stablecoin contracts, confirm `status_legacy_vs_scrubbed` tightens

## Re-entry / Idempotence

On every invocation:
- Re-read seed state (Phase 1)
- Re-audit existing rows for hygiene findings (Phase 1.5)
- Re-pull legacy authority (Phase 2)
- Re-grep macros (Phase 3)
- Dedupe (Phase 4)
- If 0 new rows AND 0 hygiene findings → no-op exit before touching anything
- Otherwise → continue to Phase 5+. Append new rows; apply hygiene corrections only to bounded attribute columns per the guardrails.

Hygiene corrections become idempotent once applied: a row that was `protocol_code='unknown'` and got corrected to `'tether'` will not re-surface on the next run because Rule H1 only matches `unknown`/blank values. Re-runs across many chains will progressively close the same-address-cross-chain inference gaps without needing operator coordination.

The user will invoke this multiple times during a chain rollout. Each invocation must be cheap and side-effect-free when there's nothing to add.

## Future phases (out of scope for v1, tracked as GitHub issues)

Stubbed here so this SKILL.md is honest about what it does *not* do today. Each forward phase is filed as a separate GitHub issue against the dbt repo, linked from this section once filed.

1. **On-chain top-holder analysis** — query nextgen `fact_evm_address_balances` (or per-VM equivalent) for each stablecoin's top N holders by `balance_native`, flag concentration outliers not yet in the crosswalk. Catches addresses legacy never knew about (especially for chains that lack a legacy parity table at all). Issue: [#5154](https://github.com/Artemis-xyz/dbt/issues/5154).
2. **Web research validation** — fetch issuer transparency docs (Tether, Circle, MakerDAO, Ethena), block-explorer labels (Etherscan and family via API), and bridge protocol docs (Wormhole, LayerZero, Stargate, native bridges). Validates and justifies proposed rows; required when there's no legacy parity table. Issue: [#5155](https://github.com/Artemis-xyz/dbt/issues/5155).
3. **Bridge protocol enumeration** — sweep known bridge deployments (LayerZero V2, Wormhole, Axelar, Stargate, CCIP) for stablecoin custody contracts. Catches non-obvious bridges that issuer docs don't mention. Issue: [#5156](https://github.com/Artemis-xyz/dbt/issues/5156).
4. **Quality Hub parity post-check** — auto-run `vw_comparison_stablecoin_supply` for the affected chain after merge and report tightening / regression as a PR comment. Issue: [#5157](https://github.com/Artemis-xyz/dbt/issues/5157).
5. **Cross-VM consistency audit** — extend beyond EVM (SVM, Cosmos, etc.) to ensure `relationship_type` coverage stays consistent across VMs for multi-chain stablecoins. Issue: [#5158](https://github.com/Artemis-xyz/dbt/issues/5158).

## Reference files (read on every invocation)

- `references/relationship-type-mapping.md` — canonical legacy → nextgen `(contract_type, relationship_type)` mapping table, including edge cases (USD1 BSC exemption, MakerDAO USDC PSM).
- `references/legacy-source-queries.sql` — parameterized Snowflake queries against `PC_DBT_DB.PROD.FACT_<CHAIN>_STABLECOIN_*`.

## Reference files (read for context, not on every invocation)

- `nextgen_dbt/documentation/metrics/protocol_contracts_unified_design.md` — schema authority for `relationship_type`.
- `nextgen_dbt/documentation/metrics/flavors/scrubbed.md` — the exclusion umbrella definition (`reserve_address_exclusion`).
- `nextgen_dbt/documentation/metrics/dim_tables_by_chain/ethereum.md` — template for Phase 6 inventory doc output.
- `nextgen_dbt/models/dimensions/protocol_contracts/CLAUDE.md` — directionality + vocabulary table.
- `nextgen_dbt/documentation/planning/2026-05-25-evm-pipeline-hardening-initiative.md` — coordination context for post-merge cube refresh.

## Tooling

- Use `/snowflake-query` for all SQL.
- Use `/dbt` for `dbt seed` invocations.
- Use `gh pr create` per CLAUDE.md guidance (HEREDOC body, no `--no-verify`).
