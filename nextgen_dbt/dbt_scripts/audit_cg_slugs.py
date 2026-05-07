#!/usr/bin/env python3
"""
audit_cg_slugs.py — audit chains_seed.csv coingecko_id slugs against CoinGecko.

Strategy:
  Pulls the full /coins/list snapshot (~17K ids) in one HTTP call, then checks
  every distinct slug in chains_seed.csv locally. No per-slug rate-limit risk.
  For mismatches, optionally calls /search?query=<symbol> to suggest a
  replacement slug, with backoff on 429s.

Modes:
  --audit          (default) emit findings as JSON to stdout
  --tsv            emit findings as TSV to stdout (audit-readable)
  --file-issues    file one GitHub issue per finding under a parent label

Idempotency for --file-issues:
  Lists open issues with the given label, parses (chain, current_slug) from
  the title, and skips if a matching open child already exists.

Designed to run weekly under Milton cron. See:
  ~/farm-artemis-data/samir/planning/2026-05-07-milton-cron-audit-chain-metadata-cgids.md
"""

from __future__ import annotations

import argparse
import csv
import json
import os
import re
import subprocess
import sys
import time
import urllib.parse
import urllib.request
import urllib.error
from dataclasses import dataclass, asdict
from pathlib import Path
from typing import Iterable

REPO_ROOT = Path(__file__).resolve().parents[2]
SEED_DEFAULT = REPO_ROOT / "nextgen_dbt/models/dimensions/chains/seeds/chains_seed.csv"
CG_BASE = "https://api.coingecko.com/api/v3"
SEARCH_SLEEP_SECONDS = 7.0

PARENT_ISSUE_DEFAULT = 4318
LABEL_DEFAULT = "chain-metadata-validation"

ISSUE_TITLE_PATTERN = re.compile(
    r"\[chain-metadata\]\s+(?P<chain>\S+)\s+chain\s+(?P<field>\S+).*?'(?P<current>[^']+)'",
)


@dataclass
class Finding:
    chain: str
    field: str
    current_slug: str
    suggested_slug: str | None
    suggestion_notes: str
    status: str  # "missing" | "ok"


def _http_get(url: str, timeout: float = 20.0):
    req = urllib.request.Request(url, headers={"User-Agent": "audit-cg-slugs/1.0"})
    try:
        with urllib.request.urlopen(req, timeout=timeout) as r:
            return r.getcode(), json.loads(r.read().decode("utf-8"))
    except urllib.error.HTTPError as e:
        body = e.read().decode("utf-8", errors="replace")
        try:
            return e.code, json.loads(body)
        except Exception:
            return e.code, {"raw": body}
    except Exception as e:
        return -1, {"error": str(e)}


def fetch_coins_list() -> set[str]:
    code, data = _http_get(f"{CG_BASE}/coins/list?include_platform=false")
    if code != 200 or not isinstance(data, list):
        raise RuntimeError(f"unable to fetch /coins/list (http={code})")
    return {c["id"] for c in data}


def fetch_search_suggestions(symbol: str, max_attempts: int = 4) -> list[dict]:
    if not symbol:
        return []
    backoff = SEARCH_SLEEP_SECONDS
    for attempt in range(max_attempts):
        code, data = _http_get(
            f"{CG_BASE}/search?query={urllib.parse.quote(symbol)}"
        )
        if code == 200 and isinstance(data, dict):
            return (data.get("coins") or [])[:5]
        if code == 429:
            time.sleep(backoff * (2 ** attempt))
            continue
        return []
    return []


def parse_seed(seed_path: Path) -> list[dict]:
    with open(seed_path, newline="") as f:
        return list(csv.DictReader(f))


def best_suggestion(symbol: str, hits: list[dict]) -> tuple[str | None, str]:
    if not hits:
        return None, "(no /search hits)"
    sym = (symbol or "").strip().lower()
    same_symbol = [h for h in hits if (h.get("symbol") or "").lower() == sym]
    candidates = same_symbol or hits
    top = candidates[0]
    notes = "; ".join(
        f"{h.get('id')}({h.get('symbol')},rank={h.get('market_cap_rank')})"
        for h in hits
    )
    return top.get("id"), notes


def audit(seed_path: Path) -> list[Finding]:
    rows = parse_seed(seed_path)
    known = fetch_coins_list()

    chain_field_slug: list[tuple[str, str, str, str]] = []  # (chain, field, slug, hint_symbol)
    distinct_slugs: dict[str, str] = {}
    for row in rows:
        chain = row["chain"]
        for field in ("coingecko_id", "gas_token_coingecko_id"):
            slug = (row.get(field) or "").strip()
            if not slug:
                continue
            sym_field = "native_token_symbol" if field == "coingecko_id" else "gas_token_symbol"
            hint = (row.get(sym_field) or "").strip()
            chain_field_slug.append((chain, field, slug, hint))
            distinct_slugs.setdefault(slug, hint)

    findings: list[Finding] = []
    suggestion_cache: dict[str, tuple[str | None, str]] = {}

    for chain, field, slug, hint in chain_field_slug:
        if slug in known:
            findings.append(
                Finding(chain=chain, field=field, current_slug=slug,
                        suggested_slug=None, suggestion_notes="", status="ok")
            )
            continue
        if slug not in suggestion_cache:
            hits = fetch_search_suggestions(hint or slug)
            suggestion_cache[slug] = best_suggestion(hint, hits)
            time.sleep(SEARCH_SLEEP_SECONDS)
        suggested, notes = suggestion_cache[slug]
        findings.append(
            Finding(chain=chain, field=field, current_slug=slug,
                    suggested_slug=suggested, suggestion_notes=notes, status="missing")
        )
    return findings


def existing_open_issues(label: str) -> set[tuple[str, str]]:
    """Return set of (chain, current_slug) already covered by open issues."""
    try:
        out = subprocess.check_output(
            [
                "gh", "issue", "list",
                "--label", label,
                "--state", "open",
                "--limit", "200",
                "--json", "title,number",
            ],
            text=True,
        )
        issues = json.loads(out)
    except Exception as e:
        print(f"warn: couldn't read existing issues ({e}); idempotency disabled",
              file=sys.stderr)
        return set()

    keys: set[tuple[str, str]] = set()
    for issue in issues:
        m = ISSUE_TITLE_PATTERN.search(issue.get("title") or "")
        if m:
            keys.add((m.group("chain"), m.group("current")))
    return keys


def issue_title(f: Finding) -> str:
    suggestion_part = f"'{f.current_slug}' → '{f.suggested_slug}'" if f.suggested_slug \
        else f"'{f.current_slug}' (no suggestion — manual triage required)"
    return f"[chain-metadata] {f.chain} chain {f.field} slug mismatch — {suggestion_part}"


def issue_body(f: Finding, seed_path: Path, parent_issue: int) -> str:
    suggestion_block = (
        f"Suggested: `{f.suggested_slug}`."
        if f.suggested_slug
        else "No CG /search suggestion confidently matched. Manual triage required."
    )
    return f"""Surfaced by `audit-chain-metadata-cgids` weekly sweep. Parent: #{parent_issue}.

## Mismatch

`{seed_path.relative_to(REPO_ROOT)}`, `chain={f.chain}` row:

| field | current | suggested |
|---|---|---|
| `{f.field}` | `{f.current_slug}` | {f"`{f.suggested_slug}`" if f.suggested_slug else "_(none — see below)_"} |

## Why

```bash
$ curl https://api.coingecko.com/api/v3/coins/{f.current_slug}
# (404 — slug does not exist on CoinGecko)
```

{suggestion_block}

CoinGecko `/search?query=<symbol>` hits: `{f.suggestion_notes or '(no hits)'}`

## Fix shape

One-line CSV edit; see #4316 (provenance) and #4319 (story) for the established pattern.

After merge:

```bash
dbt seed --project-dir nextgen_dbt -s chains_seed --target prod
dbt run --project-dir nextgen_dbt -s +silver_chains_metadata gold_chains_metadata --target prod
```

## Layer

Layer 3 — dbt seed metadata. No Layer-2/extraction work needed.

## Effort

Trivial — one-line CSV edit + dbt seed propagation.
"""


def file_issue(f: Finding, *, seed_path: Path, label: str, parent_issue: int) -> str | None:
    title = issue_title(f)
    body = issue_body(f, seed_path, parent_issue)
    try:
        url = subprocess.check_output(
            [
                "gh", "issue", "create",
                "--title", title,
                "--label", label,
                "--label", "tech-debt",
                "--body", body,
            ],
            text=True,
        ).strip().splitlines()[-1]
        return url
    except subprocess.CalledProcessError as e:
        print(f"error filing issue for {f.chain}/{f.field}: {e}", file=sys.stderr)
        return None


def main() -> int:
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument("--seed", default=str(SEED_DEFAULT),
                   help=f"chains_seed.csv path (default: {SEED_DEFAULT})")
    out_group = p.add_mutually_exclusive_group()
    out_group.add_argument("--audit", action="store_true",
                           help="emit findings as JSON (default)")
    out_group.add_argument("--tsv", action="store_true",
                           help="emit findings as TSV")
    p.add_argument("--file-issues", action="store_true",
                   help="file a GitHub issue per missing slug (idempotent)")
    p.add_argument("--label", default=LABEL_DEFAULT,
                   help=f"GitHub label for filed issues (default: {LABEL_DEFAULT})")
    p.add_argument("--parent-issue", type=int, default=PARENT_ISSUE_DEFAULT,
                   help=f"parent issue number (default: #{PARENT_ISSUE_DEFAULT})")
    p.add_argument("--only-missing", action="store_true",
                   help="when emitting JSON/TSV, only include status=missing rows")
    args = p.parse_args()

    seed_path = Path(args.seed)
    findings = audit(seed_path)
    missing = [f for f in findings if f.status == "missing"]

    if args.file_issues:
        existing = existing_open_issues(args.label)
        filed: list[tuple[Finding, str]] = []
        skipped: list[Finding] = []
        for f in missing:
            key = (f.chain, f.current_slug)
            if key in existing:
                skipped.append(f)
                continue
            url = file_issue(
                f, seed_path=seed_path, label=args.label,
                parent_issue=args.parent_issue,
            )
            if url:
                filed.append((f, url))
                existing.add(key)
        print(json.dumps({
            "filed": [{"chain": f.chain, "field": f.field, "current_slug": f.current_slug,
                       "suggested_slug": f.suggested_slug, "url": u} for f, u in filed],
            "skipped_already_open": [{"chain": f.chain, "field": f.field,
                                       "current_slug": f.current_slug} for f in skipped],
            "total_missing": len(missing),
        }, indent=2))
        return 0

    payload = missing if args.only_missing else findings
    if args.tsv:
        print("chain\tfield\tcurrent_slug\tsuggested_slug\tstatus\tnotes")
        for f in payload:
            print(f"{f.chain}\t{f.field}\t{f.current_slug}\t{f.suggested_slug or ''}"
                  f"\t{f.status}\t{f.suggestion_notes}")
    else:
        print(json.dumps([asdict(f) for f in payload], indent=2))
    return 0


if __name__ == "__main__":
    sys.exit(main())
