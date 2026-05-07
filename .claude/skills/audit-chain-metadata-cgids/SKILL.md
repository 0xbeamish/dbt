---
name: audit-chain-metadata-cgids
description: Use when you want to audit chains_seed.csv coingecko_id and gas_token_coingecko_id slugs against the live CoinGecko /coins/list snapshot, optionally filing a GitHub issue per mismatch under the chain-metadata-validation initiative (parent #4318). Designed for weekly Milton cron sweeps; also runnable on-demand.
---

# Audit Chain Metadata CoinGecko Slugs

Sweep `nextgen_dbt/models/dimensions/chains/seeds/chains_seed.csv` for CoinGecko slugs that no longer resolve. The same failure shape that #4250 (provenance-blockchain → hash-2) revealed: the slug typoed at onboarding or got renamed by CoinGecko later, silently zero-coverage'ing the chain's USD pricing across all three pricing paths until someone runs a non-stablecoin scan.

## When to use

- **Scheduled (weekly):** Milton cron fires this every Sunday 06:00 UTC. See planning doc `samir/planning/2026-05-07-milton-cron-audit-chain-metadata-cgids.md`.
- **On-demand:** when you want to verify the seed before/after editing it, after a chain onboarding, or as a sanity check before a metrics-mart cutover.

## Inputs (script flags)

The skill is a thin wrapper around `nextgen_dbt/dbt_scripts/audit_cg_slugs.py`. Flags:

| Flag | Default | Purpose |
|------|---------|---------|
| `--seed <path>` | `nextgen_dbt/models/dimensions/chains/seeds/chains_seed.csv` | Path to the seed |
| `--audit` | (default) | Emit findings as JSON to stdout |
| `--tsv` | off | Emit findings as TSV instead of JSON |
| `--only-missing` | off | Suppress `status=ok` rows in the audit output |
| `--file-issues` | off | File a GitHub issue per missing slug, idempotent against open issues with the label |
| `--label <name>` | `chain-metadata-validation` | Label applied to filed child issues; idempotency keys off this label |
| `--parent-issue <N>` | `4318` | Parent issue referenced in the body of every child issue |

## Workflow

### Phase 1 — Snapshot CoinGecko's universe

Single HTTP call to `https://api.coingecko.com/api/v3/coins/list?include_platform=false`. Response is a JSON array of `{id, symbol, name}` objects (~17K entries). No per-slug rate-limit risk. The script caches nothing — every run is a fresh snapshot, so CoinGecko-side renames surface immediately.

### Phase 2 — Cross-check seed

Read every row of `chains_seed.csv`. For each chain, check both `coingecko_id` (col 10) and `gas_token_coingecko_id` (col 14). For each distinct slug, look up presence in the snapshot's id set. Status is `ok` or `missing`.

### Phase 3 — Suggest replacements

For every `missing` slug, call `https://api.coingecko.com/api/v3/coins/search?query=<symbol>` once. Pick the top hit whose CG `symbol` matches the seed's `native_token_symbol` / `gas_token_symbol`. If no symbol-match, fall back to the top-ranked search hit. Record both the suggested slug and the full search-hit list (for audit trail). Search calls are spaced 7s with exponential backoff on 429.

### Phase 4 — Output

Default: JSON array of `Finding` records to stdout. Each record:

```json
{
  "chain": "story",
  "field": "coingecko_id",
  "current_slug": "story",
  "suggested_slug": "story-2",
  "suggestion_notes": "story-2(IP,rank=193); flying-tulip(FT,rank=255); …",
  "status": "missing"
}
```

`--tsv` emits the same columns as a tab-separated stream — easier for grep/awk in Milton's logs.

### Phase 5 (optional) — Auto-file issues

When `--file-issues` is set:

1. List open issues with `--label chain-metadata-validation` via `gh issue list --json title,number`.
2. Parse each title against `[chain-metadata] <chain> chain <field>...'<current>'` to build the `(chain, current_slug)` idempotency key set.
3. For every `missing` finding whose key is **not** in the set, file a new child issue with:
   - Title: `[chain-metadata] <chain> chain <field> slug mismatch — '<current>' → '<suggested>'`
   - Body: `audit_cg_slugs.py:issue_body()` template — references parent #4318, includes the curl proof, the suggested replacement (if any), and the standard one-line CSV + dbt seed propagation pattern.
   - Labels: `chain-metadata-validation`, `tech-debt`.

The script emits a JSON summary to stdout listing `filed` (with URLs) and `skipped_already_open` (just the keys).

## Verification

After running with `--file-issues`:

```bash
gh issue list --label chain-metadata-validation --state open --json number,title --limit 50
```

Expected: parent #4318 + one child per current mismatch. Re-running without seed changes should produce zero new issues (idempotency check).

After someone fixes a slug and propagates the seed:

```bash
gh issue close <child-issue-number> --comment "Fixed in #<PR-number>"
```

The next sweep won't re-file because the seed slug now resolves; even if the issue had been left open, the title-match would dedupe.

## Anti-patterns

- **Don't widen the script to audit `protocol_contracts_seed.csv`.** That's a separate (much larger) initiative — different inputs, different validators (on-chain state, not CG API).
- **Don't skip the `/search` call for missings.** A missing slug without a suggested replacement still needs a child issue, but with a "manual triage required" body — never a silent skip.
- **Don't lower `SEARCH_SLEEP_SECONDS` below ~6.** CG public API caps at ~30 RPM; one sweep typically has 0–5 missings, so 7s is plenty. The script already uses exponential backoff on 429s.
- **Don't bypass idempotency.** If a child issue already exists for `(chain, current_slug)`, a second issue is noise. Trust the title-match dedupe.
- **Don't run with `--file-issues` against a non-default `--label`.** The idempotency check parses titles for child issues *with that label*; mixing labels would file duplicates.

## Output template — one-shot audit (no issues filed)

```bash
$ python nextgen_dbt/dbt_scripts/audit_cg_slugs.py --only-missing
[
  {
    "chain": "story",
    "field": "coingecko_id",
    "current_slug": "story",
    "suggested_slug": "story-2",
    "suggestion_notes": "story-2(IP,rank=193); flying-tulip(FT,rank=255); …",
    "status": "missing"
  },
  …
]
```

## Output template — Milton's weekly run (issues filed)

```bash
$ python nextgen_dbt/dbt_scripts/audit_cg_slugs.py --file-issues
{
  "filed": [
    {"chain": "story", "field": "coingecko_id", "current_slug": "story",
     "suggested_slug": "story-2",
     "url": "https://github.com/Artemis-xyz/dbt/issues/4319"}
  ],
  "skipped_already_open": [
    {"chain": "codex", "field": "coingecko_id", "current_slug": "codex"}
  ],
  "total_missing": 2
}
```

Milton should pipe this JSON to `~/farm-artemis-data/milton/state/cg-audit-history/audit-<YYYY-MM-DD>.json` for trend tracking.

## Feedback prompts

If the audit reports 0 missings: "Seed is clean — no action needed."

If new mismatches surfaced this week: "Filed N child issues — see #4318 for the running list. Each is sized trivial (one-line CSV edit; no Layer-2 work)."

If `total_missing > 0` but `filed = 0` (idempotency): "All current mismatches already have open child issues. Reminder: parent #4318 still tracks them."

## References

- Parent issue: `Artemis-xyz/dbt#4318`
- Earlier fixes (template for child issues): `#4316` (provenance), `#4319` (story), `#4320` (codex)
- Planning doc (project scope): `samir/planning/2026-05-06-chain-metadata-validation-project.md`
- Cron-onboarding doc (Milton): `samir/planning/2026-05-07-milton-cron-audit-chain-metadata-cgids.md`
- Helper script: `nextgen_dbt/dbt_scripts/audit_cg_slugs.py`
