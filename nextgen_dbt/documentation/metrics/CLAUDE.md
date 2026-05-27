# Metrics Documentation — CLAUDE.md

Guidance for agents working in `nextgen_dbt/documentation/metrics/`.

## Navigation

`INDEX.md` is the entry point — it routes to flavor specs, pipeline-arm framework, QH stack, decision logs, and the data-flow diagrams. Read it first when asked a question about metrics/QH and you don't already know which doc applies.

## Data-flow diagrams

`data_flow/` holds a machine-readable JSON + interactive HTML viewer of the EVM metrics + Quality Hub lineage. Regenerate with:

```bash
cd nextgen_dbt
python3 documentation/metrics/data_flow/generate.py
```

The script walks `models/core/evm`, `models/metrics/evm`, `models/quality_hub`, extracts `ref()` / `source()` / config keys directly from the `.sql` files (no `dbt parse` needed), and rewrites both `evm_metrics_data_flow.json` and `evm_metrics_data_flow.html`. Run it ad hoc whenever those model trees change and the diagram needs to reflect it. See `data_flow/README.md` for the JSON schema and viewer details.

## When extending the metrics docs

- Add new docs as their own `.md` file, not by appending to existing ones. Cross-link liberally.
- Update `INDEX.md`'s START HERE table and Doc hierarchy table when adding anything that future readers should discover.
- Frontmatter convention: `title`, `description`, `audience`, `last_updated` (ISO date). See existing docs for examples.
- Don't duplicate content across docs — link to the canonical one (e.g., `flavors/filtered.md` for the `_filtered` filter set, `pipeline_arms.md` for the arm-by-arm filter inventory).
