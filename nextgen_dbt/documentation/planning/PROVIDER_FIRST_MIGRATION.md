# Provider-First Directory Structure Migration Plan

## Overview

This document provides a comprehensive, step-by-step migration plan to restructure the NextGen dbt project from chain-first organization (`models/chains/evm/<chain>/<provider>/<tier>`) to provider-first organization (`models/crypto/<provider>/evm/<chain>/<tier>`).

**Status:** Ready for Execution - Awaiting Team Approval
**Estimated Duration:** 4-5 weeks
**Risk Level:** Medium (with proper testing and rollback procedures)
**Priority:** High (blocks equities launch with consistent structure)

---

## Table of Contents

1. [Migration Overview](#migration-overview)
2. [Pre-Migration Checklist](#pre-migration-checklist)
3. [Phase 1: Foundation Setup](#phase-1-foundation-setup)
4. [Phase 2: Provider-by-Provider Migration](#phase-2-provider-by-provider-migration)
5. [Phase 3: Verification & Cleanup](#phase-3-verification--cleanup)
6. [Phase 4: Documentation & Training](#phase-4-documentation--training)
7. [Rollback Procedures](#rollback-procedures)
8. [Testing Strategy](#testing-strategy)
9. [Risk Mitigation](#risk-mitigation)
10. [Post-Migration Validation](#post-migration-validation)

---

## Migration Overview

### Goals

1. **Restructure directory organization** from chain-first to provider-first
2. **Maintain 100% data continuity** throughout migration
3. **Preserve git history** using `git mv` commands
4. **Enable consistent multi-domain structure** (crypto + equities + future)
5. **Minimize downtime** and disruption to active development

### Success Criteria

- ✅ All models compile successfully in new structure
- ✅ All tests pass (schema tests, data tests, custom tests)
- ✅ All downstream dependencies (CI/CD, dashboards) updated
- ✅ Git history preserved for moved files
- ✅ Zero data loss or corruption
- ✅ Team trained on new structure

### Migration Strategy

**Incremental Migration:** Migrate one provider at a time (Goldsky → Dune → Flipside) to:
- Reduce blast radius of potential issues
- Allow testing and validation at each step
- Enable rollback of individual providers if needed
- Maintain system availability throughout process

---

## Pre-Migration Checklist

### 1. Team Coordination

- [ ] **Announce migration timeline** to all team members
- [ ] **Freeze new chain additions** during migration window
- [ ] **Coordinate with active PRs** - merge or pause work on affected models
- [ ] **Schedule migration window** during low-activity period
- [ ] **Assign migration lead** and backup contact

### 2. Backup & Safety

- [ ] **Create full database backup** of all RAW/BRONZE/SILVER/GOLD schemas
- [ ] **Tag current state** in git: `git tag pre-provider-migration`
- [ ] **Document current state** of all models and dependencies
- [ ] **Export current lineage** using `dbt docs generate` (save for comparison)
- [ ] **Snapshot current test results** for baseline comparison

### 3. Dependency Mapping

- [ ] **Identify all downstream consumers** (dashboards, APIs, other systems)
- [ ] **Map all `ref()` dependencies** between models
- [ ] **Document all `source()` configurations** that may be affected
- [ ] **Check for hardcoded paths** in CI/CD, scripts, or documentation
- [ ] **Review selector configurations** in `selectors.yml`

### 4. Tool Preparation

- [ ] **Update dbt version** to latest stable (if not already)
- [ ] **Test `git mv`** on sample files to ensure history preservation
- [ ] **Prepare migration scripts** (see Phase 2 for details)
- [ ] **Set up parallel environment** for testing (if possible)
- [ ] **Prepare rollback scripts** for each phase

### 5. Communication

- [ ] **Create migration announcement** for team Slack/email
- [ ] **Schedule daily standups** during migration week
- [ ] **Prepare migration status dashboard** (simple spreadsheet or doc)
- [ ] **Document rollback procedures** and make accessible
- [ ] **Set up migration war room** (Slack channel or similar)

---

## Phase 1: Foundation Setup

**Duration:** Week 1 (3-5 days)
**Risk Level:** Low
**Rollback:** Easy (just delete new directories)

### Goals

1. Create new directory structure
2. Establish tagging standards
3. Create chain registry
4. Set up migration tooling

### 1.1 Create New Directory Structure

```bash
# Navigate to models directory
cd /Users/chris/Projects/dbt/nextgen_dbt/models/

# Create new crypto directory structure
mkdir -p crypto/goldsky/evm
mkdir -p crypto/dune/evm
mkdir -p crypto/flipside/evm

# Create provider-level documentation directories
mkdir -p crypto/goldsky/_docs
mkdir -p crypto/dune/_docs
mkdir -p crypto/flipside/_docs

# Create provider-level testing directories (future use)
mkdir -p crypto/goldsky/_tests
mkdir -p crypto/dune/_tests
mkdir -p crypto/flipside/_tests

# Verify structure
tree crypto/ -L 3
```

**Expected Output:**
```
crypto/
├── dune/
│   ├── _docs/
│   ├── _tests/
│   └── evm/
├── flipside/
│   ├── _docs/
│   ├── _tests/
│   └── evm/
└── goldsky/
    ├── _docs/
    ├── _tests/
    └── evm/
```

### 1.2 Create Chain Registry

Create `models/crypto/_chain_registry.yml`:

```yaml
# Chain Registry
# Documents which providers serve which chains
# Updated: 2026-01-16

chains:
  abstract:
    vm_type: evm
    status: active
    providers:
      goldsky:
        location: crypto/goldsky/evm/abstract/
        status: active
        tiers: [raw, bronze, silver, gold]
        primary: true
        notes: "Primary data provider for Abstract"

  kaia:
    vm_type: evm
    status: active
    providers:
      dune:
        location: crypto/dune/evm/kaia/
        status: active
        tiers: [raw, bronze, silver, gold]
        primary: true
        notes: "Primary data provider for Kaia"

  ethereum:
    vm_type: evm
    status: active
    providers:
      flipside:
        location: crypto/flipside/evm/ethereum/
        status: active
        tiers: [raw, bronze, silver, gold]
        primary: true
        notes: "Primary data provider for Ethereum"

# Provider summary
providers:
  goldsky:
    chains: [abstract]
    documentation: crypto/goldsky/_docs/README.md

  dune:
    chains: [kaia]
    documentation: crypto/dune/_docs/README.md

  flipside:
    chains: [ethereum]
    documentation: crypto/flipside/_docs/README.md
```

### 1.3 Create Provider Documentation Templates

**Create `crypto/goldsky/_docs/README.md`:**

```markdown
# Goldsky Data Provider

## Overview

Goldsky is a real-time blockchain data streaming service that provides parquet files with JSON-encoded columns.

## Chains

- Abstract (EVM)

## Data Format

- **Source Format:** Parquet files with `parquet_raw` JSON column
- **Update Frequency:** Real-time streaming
- **Complexity:** High (requires hex string parsing and type coercion)

## Common Patterns

### Hex String Parsing

All numeric fields from Goldsky require handling both hex strings (0x prefix) and decimal strings:

\`\`\`sql
coalesce(
    case
        when field is null or trim(field) = '' then null
        when upper(trim(field)) like '0X%' then try_to_number(trim(field), 16)
        else try_cast(trim(field) as number)
    end,
    0
)::number(38,0) as field_name
\`\`\`

### Parquet JSON Extraction

\`\`\`sql
parquet_raw:block_timestamp::timestamp_ntz as block_timestamp
parquet_raw:gas_used::varchar(16777216) as gas_used
\`\`\`

## Known Issues

- Goldsky sometimes provides hex values, sometimes decimal - must handle both
- NULL handling requires explicit coalesce patterns
- String fields need trimming before conversion

## Contact

- Provider: Goldsky
- Integration Owner: [Team Name]
- Slack Channel: #data-goldsky
```

**Repeat for `crypto/dune/_docs/README.md` and `crypto/flipside/_docs/README.md`** with provider-specific details.

### 1.4 Establish Tagging Standards

Create `documentation/standards/TAGGING_STANDARDS.md`:

```markdown
# dbt Tagging Standards

## Overview

All models must include standardized tags for cross-cutting selections and operations.

## Required Tags

Every model config must include:

\`\`\`sql
{{ config(
    tags=[
        "chain:<chain_name>",     # e.g., "chain:abstract", "chain:ethereum"
        "provider:<provider>",    # e.g., "provider:goldsky", "provider:dune"
        "vm:<vm_type>",           # e.g., "vm:evm", "vm:movevm"
        "tier:<tier>"             # e.g., "tier:raw", "tier:bronze"
    ]
) }}
\`\`\`

## Tag Format

- **Lowercase only:** `chain:abstract` (not `chain:Abstract`)
- **No spaces:** `provider:goldsky` (not `provider: goldsky`)
- **Consistent naming:** Use chain registry as source of truth

## Usage Examples

### Select all Abstract models
\`\`\`bash
dbt ls --select tag:chain:abstract
\`\`\`

### Build all Goldsky models
\`\`\`bash
dbt build --select tag:provider:goldsky
\`\`\`

### Test all Bronze models
\`\`\`bash
dbt test --select tag:tier:bronze
\`\`\`

### Build Abstract Gold models only
\`\`\`bash
dbt build --select tag:chain:abstract,tag:tier:gold
\`\`\`
```

### 1.5 Create Migration Scripts

**Create `scripts/migration/migrate_provider.sh`:**

```bash
#!/bin/bash

# migrate_provider.sh
# Migrates a single provider from old to new structure
# Usage: ./migrate_provider.sh <provider> <chain>
# Example: ./migrate_provider.sh goldsky abstract

set -e

PROVIDER=$1
CHAIN=$2

if [ -z "$PROVIDER" ] || [ -z "$CHAIN" ]; then
    echo "Usage: ./migrate_provider.sh <provider> <chain>"
    exit 1
fi

# Define paths
OLD_PATH="models/chains/evm/${CHAIN}/${PROVIDER}"
NEW_PATH="models/crypto/${PROVIDER}/evm/${CHAIN}"

echo "========================================="
echo "Provider Migration Script"
echo "========================================="
echo "Provider: $PROVIDER"
echo "Chain: $CHAIN"
echo "Old Path: $OLD_PATH"
echo "New Path: $NEW_PATH"
echo "========================================="

# Verify old path exists
if [ ! -d "$OLD_PATH" ]; then
    echo "ERROR: Old path does not exist: $OLD_PATH"
    exit 1
fi

# Verify new parent path exists
if [ ! -d "models/crypto/${PROVIDER}/evm" ]; then
    echo "ERROR: New parent path does not exist: models/crypto/${PROVIDER}/evm"
    echo "Run Phase 1 foundation setup first"
    exit 1
fi

# Perform git mv (preserves history)
echo "Moving directory with git mv..."
git mv "$OLD_PATH" "$NEW_PATH"

echo "✅ Migration complete: $PROVIDER $CHAIN"
echo "Next steps:"
echo "  1. Update model configs with tags"
echo "  2. Test compilation: dbt compile --select tag:provider:${PROVIDER}"
echo "  3. Run tests: dbt test --select tag:provider:${PROVIDER}"
echo "  4. Commit changes: git commit -m 'Migrate ${PROVIDER} ${CHAIN} to provider-first structure'"
```

Make executable:
```bash
chmod +x scripts/migration/migrate_provider.sh
```

### 1.6 Create Custom dbt Selectors

Update `selectors.yml` (create if doesn't exist):

```yaml
selectors:
  # Chain-based selectors
  - name: abstract_all
    description: All Abstract chain models across all providers
    definition:
      method: tag
      value: chain:abstract

  - name: ethereum_all
    description: All Ethereum chain models across all providers
    definition:
      method: tag
      value: chain:ethereum

  - name: kaia_all
    description: All Kaia chain models across all providers
    definition:
      method: tag
      value: chain:kaia

  # Provider-based selectors
  - name: goldsky_all
    description: All Goldsky provider models
    definition:
      method: tag
      value: provider:goldsky

  - name: dune_all
    description: All Dune provider models
    definition:
      method: tag
      value: provider:dune

  - name: flipside_all
    description: All Flipside provider models
    definition:
      method: tag
      value: provider:flipside

  # Tier-based selectors
  - name: raw_all
    description: All RAW tier models
    definition:
      method: tag
      value: tier:raw

  - name: gold_all
    description: All GOLD tier models
    definition:
      method: tag
      value: tier:gold
```

### Phase 1 Deliverables Checklist

- [ ] New directory structure created (`crypto/` with subdirectories)
- [ ] Chain registry file created and populated
- [ ] Provider documentation templates created
- [ ] Tagging standards documented
- [ ] Migration scripts created and tested
- [ ] Custom selectors configured
- [ ] Team briefed on Phase 1 completion

---

## Phase 2: Provider-by-Provider Migration

**Duration:** Weeks 2-4 (1 week per provider)
**Risk Level:** Medium
**Rollback:** Medium complexity (revert git commits)

### Migration Order

1. **Week 2: Goldsky** (smallest, 12 models)
2. **Week 3: Dune** (medium, 16 models)
3. **Week 4: Flipside** (largest, 18 models)

### 2.1 Goldsky Migration (Week 2)

#### Day 1-2: Move Files & Add Tags

**Step 1: Move directory structure**

```bash
# Navigate to project root
cd /Users/chris/Projects/dbt/nextgen_dbt/

# Run migration script
./scripts/migration/migrate_provider.sh goldsky abstract

# Verify move
ls -la models/crypto/goldsky/evm/abstract/
```

**Expected structure after move:**
```
models/crypto/goldsky/evm/abstract/
├── raw/
│   ├── raw_abstract_blocks.sql
│   ├── raw_abstract_events.sql
│   └── raw_abstract_transactions.sql
├── bronze/
│   ├── bronze_abstract_blocks.sql
│   ├── bronze_abstract_events.sql
│   └── bronze_abstract_transactions.sql
├── silver/
│   └── silver_abstract_*.sql
└── gold/
    └── gold_abstract_*.sql
```

**Step 2: Add tags to all models**

For each model file, add tags to config block:

```sql
-- Before:
{{ config(
    alias="fact_blocks",
    materialized="incremental",
    ...
) }}

-- After:
{{ config(
    alias="fact_blocks",
    materialized="incremental",
    tags=["chain:abstract", "provider:goldsky", "vm:evm", "tier:raw"],
    ...
) }}
```

**Tagging script** (create `scripts/migration/add_tags.py`):

```python
#!/usr/bin/env python3
"""
Add standardized tags to dbt model configs
Usage: python add_tags.py <provider> <chain> <vm_type>
"""

import sys
import re
from pathlib import Path

def add_tags_to_model(file_path, chain, provider, vm_type, tier):
    """Add tags to a single model file"""
    with open(file_path, 'r') as f:
        content = f.read()

    # Build tags list
    tags_str = f'tags=["chain:{chain}", "provider:{provider}", "vm:{vm_type}", "tier:{tier}"],'

    # Find config block and add tags
    config_pattern = r'({{\s*config\([^}]+)\s*\)\s*}}'

    def add_tags(match):
        config_content = match.group(1)
        # Check if tags already exist
        if 'tags=' in config_content:
            return match.group(0)  # Skip if tags already present
        # Add tags before closing paren
        return config_content + '\n    ' + tags_str + '\n) }}'

    new_content = re.sub(config_pattern, add_tags, content, flags=re.DOTALL)

    # Write back
    with open(file_path, 'w') as f:
        f.write(new_content)

    print(f"✅ Added tags to {file_path}")

def main():
    if len(sys.argv) < 4:
        print("Usage: python add_tags.py <provider> <chain> <vm_type>")
        sys.exit(1)

    provider = sys.argv[1]
    chain = sys.argv[2]
    vm_type = sys.argv[3]

    base_path = Path(f"models/crypto/{provider}/{vm_type}/{chain}")

    if not base_path.exists():
        print(f"ERROR: Path does not exist: {base_path}")
        sys.exit(1)

    # Process each tier
    for tier in ['raw', 'bronze', 'silver', 'gold']:
        tier_path = base_path / tier
        if not tier_path.exists():
            continue

        for sql_file in tier_path.glob('*.sql'):
            add_tags_to_model(sql_file, chain, provider, vm_type, tier)

    print(f"\n✅ Tagging complete for {provider} {chain}")

if __name__ == '__main__':
    main()
```

Run tagging:
```bash
python scripts/migration/add_tags.py goldsky abstract evm
```

**Step 3: Update ref() calls (if needed)**

Check if any models reference Goldsky Abstract models:

```bash
# Search for refs to Abstract models
grep -r "ref.*abstract" models/ --include="*.sql"
```

Most `ref()` calls should work without changes since dbt uses model names, not paths. However, verify compilation:

```bash
dbt compile --select tag:provider:goldsky
```

#### Day 3: Testing & Validation

**Compile all Goldsky models:**
```bash
dbt compile --select tag:provider:goldsky
```

**Run all Goldsky tests:**
```bash
dbt test --select tag:provider:goldsky
```

**Build Goldsky models (dry run):**
```bash
# Use --dry-run flag if available, or build to dev schema
dbt build --select tag:provider:goldsky --target dev
```

**Validate data:**
```sql
-- Compare row counts before/after
SELECT 'raw_abstract_blocks' as model, count(*) as row_count
FROM RAW.ABSTRACT.fact_blocks
UNION ALL
SELECT 'bronze_abstract_blocks', count(*)
FROM BRONZE.ABSTRACT.fact_blocks
-- ... repeat for all tiers
```

#### Day 4: Update Dependencies

**Update dbt_project.yml** (if path-specific configs exist):

```yaml
# Before:
models:
  artemis_nextgen:
    chains:
      evm:
        abstract:
          goldsky:
            +materialized: incremental

# After:
models:
  artemis_nextgen:
    crypto:
      goldsky:
        evm:
          abstract:
            +materialized: incremental
```

**Update sources.yml** (if needed):

No changes needed unless sources reference model paths.

**Update documentation:**
```bash
dbt docs generate
# Verify lineage graph shows correct paths
```

#### Day 5: Commit & Deploy

**Commit changes:**
```bash
git add models/crypto/goldsky/
git add models/crypto/_chain_registry.yml
git commit -m "Migrate Goldsky Abstract to provider-first structure

- Move models/chains/evm/abstract/goldsky → models/crypto/goldsky/evm/abstract
- Add standardized tags (chain:abstract, provider:goldsky, vm:evm, tier:*)
- Update dbt_project.yml paths
- Create chain registry
- All tests passing

Ref: PROVIDER_FIRST_MIGRATION.md Phase 2.1"
```

**Deploy to dev:**
```bash
dbt build --select tag:provider:goldsky --target dev
```

**Deploy to prod** (if ready):
```bash
dbt build --select tag:provider:goldsky --target prod
```

#### Goldsky Migration Checklist

- [ ] Files moved using `git mv`
- [ ] Tags added to all model configs
- [ ] Compilation successful
- [ ] All tests passing
- [ ] Data validation complete (row counts match)
- [ ] dbt_project.yml updated
- [ ] Documentation generated and verified
- [ ] Changes committed to git
- [ ] Deployed to dev environment
- [ ] Deployed to production
- [ ] Team notified of completion

---

### 2.2 Dune Migration (Week 3)

Follow same process as Goldsky migration:

**Day 1-2: Move & Tag**
```bash
./scripts/migration/migrate_provider.sh dune kaia
python scripts/migration/add_tags.py dune kaia evm
```

**Day 3: Test**
```bash
dbt compile --select tag:provider:dune
dbt test --select tag:provider:dune
dbt build --select tag:provider:dune --target dev
```

**Day 4: Update Dependencies**
- Update dbt_project.yml
- Update any Dune-specific macros (`macros/dune/`)
- Generate and verify documentation

**Day 5: Commit & Deploy**
```bash
git commit -m "Migrate Dune Kaia to provider-first structure"
dbt build --select tag:provider:dune --target prod
```

#### Dune-Specific Considerations

**Macro location:** Move `macros/dune/` content if it's provider-specific:
```bash
# Consider moving provider-specific macros
mkdir -p models/crypto/dune/_macros/
mv macros/dune/transactions/get_tx_success_status.sql models/crypto/dune/_macros/
```

Or leave in `macros/dune/` if preferred (both locations work).

#### Dune Migration Checklist

- [ ] Files moved using `git mv`
- [ ] Tags added to all model configs
- [ ] Dune-specific macros reviewed and relocated (if needed)
- [ ] Compilation successful
- [ ] All tests passing
- [ ] Data validation complete
- [ ] Dependencies updated
- [ ] Changes committed
- [ ] Deployed to dev and production
- [ ] Team notified

---

### 2.3 Flipside Migration (Week 4)

Follow same process as previous providers:

**Day 1-2: Move & Tag**
```bash
./scripts/migration/migrate_provider.sh flipside ethereum
python scripts/migration/add_tags.py flipside ethereum evm
```

**Day 3: Test**
```bash
dbt compile --select tag:provider:flipside
dbt test --select tag:provider:flipside
dbt build --select tag:provider:flipside --target dev
```

**Day 4: Update Dependencies**
- Update dbt_project.yml
- Check for Ethereum-specific configurations
- Update builder enrichment logic if path-dependent

**Day 5: Commit & Deploy**
```bash
git commit -m "Migrate Flipside Ethereum to provider-first structure"
dbt build --select tag:provider:flipside --target prod
```

#### Flipside-Specific Considerations

**Ethereum is the largest chain** with most downstream dependencies:
- Double-check all `ref()` calls to Ethereum models
- Verify builder enrichment logic still works
- Test cross-chain unification in `models/chains/evm/all/`

**Ancillary models:** Check if any ancillary models reference Ethereum:
```bash
grep -r "ethereum" models/chains/evm/ethereum/ancillary/ --include="*.sql"
```

#### Flipside Migration Checklist

- [ ] Files moved using `git mv`
- [ ] Tags added to all model configs
- [ ] All `ref()` dependencies verified
- [ ] Builder enrichment logic tested
- [ ] Compilation successful
- [ ] All tests passing
- [ ] Data validation complete
- [ ] Ancillary models checked
- [ ] Dependencies updated
- [ ] Changes committed
- [ ] Deployed to dev and production
- [ ] Team notified

---

## Phase 3: Verification & Cleanup

**Duration:** Week 5
**Risk Level:** Low
**Rollback:** N/A (verification phase)

### 3.1 Remove Old Directory Structure

**Day 1: Verify old structure is empty**

```bash
# Check if any files remain in old location
find models/chains/evm/abstract/ -type f 2>/dev/null
find models/chains/evm/kaia/ -type f 2>/dev/null
find models/chains/evm/ethereum/ -type f 2>/dev/null
```

**Should return nothing.** If files found, investigate why they weren't migrated.

**Remove old chain directories:**
```bash
# Remove provider subdirectories (now empty)
rmdir models/chains/evm/abstract/goldsky
rmdir models/chains/evm/abstract/

rmdir models/chains/evm/kaia/dune
rmdir models/chains/evm/kaia/

rmdir models/chains/evm/ethereum/flipside
rmdir models/chains/evm/ethereum/
```

**Keep `models/chains/evm/all/`** - this contains cross-chain unification models.

### 3.2 Update models/chains/evm/all/ References

**Check if `all/` models need path updates:**

```bash
cd models/chains/evm/all/
grep -r "ref(" *.sql
```

The `build_evm_union_all_sql()` macro should handle references by model name, not path. Verify:

```bash
dbt compile --select models/chains/evm/all/*
```

### 3.3 Full Regression Testing

**Compile entire project:**
```bash
dbt compile
```

**Run all tests:**
```bash
dbt test
```

**Build all models (dev):**
```bash
dbt build --target dev
```

**Validate row counts match production:**
```sql
-- Compare dev vs prod row counts for key models
SELECT
    'GOLD.ABSTRACT.fact_blocks' as table_name,
    'DEV' as environment,
    count(*) as row_count
FROM DEV_GOLD.ABSTRACT.fact_blocks
UNION ALL
SELECT
    'GOLD.ABSTRACT.fact_blocks',
    'PROD',
    count(*)
FROM GOLD.ABSTRACT.fact_blocks
-- Repeat for all chains/tiers
```

### 3.4 Update CI/CD Pipelines

**Check CI/CD for path dependencies:**

Common places to check:
- GitHub Actions workflows (`.github/workflows/`)
- Deployment scripts (`scripts/deploy/`)
- Model selection patterns in CI

**Example CI/CD updates:**

```yaml
# Before:
- name: Test Abstract models
  run: dbt test --select models/chains/evm/abstract/goldsky/*

# After:
- name: Test Abstract models
  run: dbt test --select tag:chain:abstract
```

### 3.5 Update Monitoring & Observability

**Check monitoring for path-based alerts:**

- Snowflake queries that reference old paths
- Data quality dashboards filtering by old schema names
- Alerting rules based on model paths

**Update as needed** to use new paths or tags.

### 3.6 Update Documentation

**Update README files:**
- `models/chains/README.md` - Document new structure
- Root README - Update architecture diagrams
- Onboarding docs - Update navigation instructions

**Regenerate dbt docs:**
```bash
dbt docs generate
dbt docs serve
```

Verify lineage graph shows correct structure.

### Phase 3 Deliverables Checklist

- [ ] Old directory structure removed
- [ ] Cross-chain unification models (`all/`) updated
- [ ] Full regression testing complete
- [ ] CI/CD pipelines updated
- [ ] Monitoring and alerts updated
- [ ] Documentation updated and regenerated
- [ ] All models compile successfully
- [ ] All tests passing in dev and prod
- [ ] Data validation complete

---

## Phase 4: Documentation & Training

**Duration:** Week 5-6 (overlaps with Phase 3)
**Risk Level:** Low

### 4.1 Update Architecture Documentation

**Update key documents:**

1. **`models/chains/README.md`** - Reflect new structure
2. **`CLAUDE.md`** - Update directory examples
3. **Architecture diagrams** - Show provider-first organization
4. **Onboarding guides** - Update navigation instructions

### 4.2 Create Training Materials

**Create `documentation/training/PROVIDER_FIRST_STRUCTURE.md`:**

```markdown
# Provider-First Structure Training

## Overview

As of [DATE], the NextGen dbt project uses a provider-first directory structure.

## New Structure

\`\`\`
models/crypto/
├── goldsky/evm/
│   └── abstract/
│       ├── raw/
│       ├── bronze/
│       ├── silver/
│       └── gold/
├── dune/evm/
│   └── kaia/
└── flipside/evm/
    └── ethereum/
\`\`\`

## Navigation Guide

### Finding Models by Chain

Use dbt tags to find all models for a specific chain:

\`\`\`bash
# Show all Abstract models
dbt ls --select tag:chain:abstract

# Build all Kaia models
dbt build --select tag:chain:kaia
\`\`\`

### Finding Models by Provider

Navigate to provider directory or use tags:

\`\`\`bash
# Show all Goldsky models
dbt ls --select tag:provider:goldsky

# Test all Dune models
dbt test --select tag:provider:dune
\`\`\`

### Working on Specific Tiers

\`\`\`bash
# Build all Bronze models
dbt build --select tag:tier:bronze

# Test Gold Abstract models
dbt test --select tag:chain:abstract,tag:tier:gold
\`\`\`

## Common Tasks

### Add New Chain to Existing Provider

\`\`\`bash
# Example: Add Base chain to Goldsky
cp -r models/crypto/goldsky/evm/abstract/ models/crypto/goldsky/evm/base/

# Update model files for Base
# Update tags: chain:base
# Update chain registry
\`\`\`

### Add New Provider

\`\`\`bash
# Create provider directory
mkdir -p models/crypto/newprovider/evm/chainname/

# Add provider docs
mkdir -p models/crypto/newprovider/_docs/

# Update chain registry
\`\`\`

## Chain Registry

See `models/crypto/_chain_registry.yml` for complete mapping of chains to providers.
```

### 4.3 Team Training Sessions

**Schedule training sessions:**

- **Session 1: Overview** (30 min)
  - Why we migrated
  - New structure walkthrough
  - Q&A

- **Session 2: Hands-On** (60 min)
  - Navigate new structure
  - Practice using tags
  - Build/test exercises
  - Troubleshooting

- **Session 3: Advanced Topics** (30 min)
  - Adding new chains/providers
  - Custom selectors
  - Best practices

### 4.4 Update Code Review Guidelines

**Add to PR template:**

```markdown
## Provider-First Checklist

For new models or changes:

- [ ] Model placed in correct provider directory (`models/crypto/<provider>/...`)
- [ ] Tags added to config (chain, provider, vm, tier)
- [ ] Chain registry updated (if new chain/provider)
- [ ] Provider docs updated (if new patterns)
```

### Phase 4 Deliverables Checklist

- [ ] Architecture documentation updated
- [ ] Training materials created
- [ ] Training sessions scheduled and completed
- [ ] Code review guidelines updated
- [ ] PR templates updated
- [ ] Team comfortable with new structure
- [ ] Questions answered and documented

---

## Rollback Procedures

### When to Rollback

Rollback if:
- ❌ Critical tests failing after migration
- ❌ Data corruption detected
- ❌ Production systems broken
- ❌ Blocking bugs discovered
- ❌ Team cannot continue work

### Rollback by Phase

#### Phase 1 Rollback (Easy)

```bash
# Simply delete new directories
rm -rf models/crypto/
git reset --hard HEAD
```

#### Phase 2 Rollback (Medium)

**Single provider rollback:**

```bash
# Find the migration commit
git log --oneline | grep "Migrate.*goldsky"

# Revert the commit
git revert <commit-hash>

# Or hard reset if not pushed
git reset --hard HEAD~1
```

**All providers rollback:**

```bash
# Find the pre-migration tag
git tag | grep pre-provider-migration

# Reset to pre-migration state
git reset --hard pre-provider-migration

# Force push if necessary (DANGEROUS - coordinate with team)
git push --force origin main
```

#### Phase 3 Rollback (Complex)

If in Phase 3 (verification), rolling back is more complex:

```bash
# Restore old directory structure
git revert <range-of-commits>

# May need to manually restore some files
# Use git log to find original locations
```

### Rollback Testing

**Test rollback procedure before starting migration:**

```bash
# Create test branch
git checkout -b test-rollback

# Perform fake migration on one model
git mv models/chains/evm/abstract/goldsky/raw/raw_abstract_blocks.sql \
       models/crypto/goldsky/evm/abstract/raw/

# Commit
git add .
git commit -m "Test migration"

# Test rollback
git revert HEAD

# Verify file is back in original location
ls models/chains/evm/abstract/goldsky/raw/raw_abstract_blocks.sql

# Clean up test branch
git checkout main
git branch -D test-rollback
```

---

## Testing Strategy

### Unit Testing (Per Model)

**For each migrated model:**

```bash
# Compile single model
dbt compile --select <model_name>

# Run tests for single model
dbt test --select <model_name>

# Build single model
dbt run --select <model_name>
```

### Integration Testing (Per Provider)

**For each provider migration:**

```bash
# Compile all provider models
dbt compile --select tag:provider:<provider>

# Test all provider models
dbt test --select tag:provider:<provider>

# Build all provider models
dbt build --select tag:provider:<provider>
```

### System Testing (Full Project)

**After all migrations:**

```bash
# Full compile
dbt compile

# Full test suite
dbt test

# Full build (dev)
dbt build --target dev

# Compare results to prod
# (See data validation queries above)
```

### Data Validation Testing

**Row count validation:**

```sql
-- Create validation view
CREATE OR REPLACE VIEW OBSERVABILITY.MIGRATION_VALIDATION AS
SELECT
    'ABSTRACT_RAW' as model,
    (SELECT count(*) FROM RAW.ABSTRACT.fact_blocks) as row_count,
    current_timestamp() as checked_at
UNION ALL
SELECT
    'ABSTRACT_BRONZE',
    (SELECT count(*) FROM BRONZE.ABSTRACT.fact_blocks),
    current_timestamp()
-- ... add all models
;

-- Query validation view before and after migration
SELECT * FROM OBSERVABILITY.MIGRATION_VALIDATION;
```

**Hash validation:**

```sql
-- Compare data hashes before/after
SELECT
    'BEFORE' as phase,
    md5(array_agg(block_number)::string) as data_hash
FROM RAW.ABSTRACT.fact_blocks
UNION ALL
SELECT
    'AFTER',
    md5(array_agg(block_number)::string)
FROM RAW.ABSTRACT.fact_blocks
;
-- Hashes should match
```

---

## Risk Mitigation

### Risk Matrix

| Risk | Impact | Likelihood | Mitigation |
|------|--------|------------|------------|
| Breaking `ref()` calls | High | Low | Test compilation at each step |
| Data corruption | Critical | Very Low | Full backups before starting |
| Git history loss | Medium | Very Low | Use `git mv`, test on sample first |
| Active PR conflicts | Medium | Medium | Freeze PRs during migration |
| CI/CD breakage | High | Medium | Update CI/CD in parallel |
| Team confusion | Low | High | Training sessions + documentation |
| Downstream system breakage | High | Low | Map dependencies beforehand |

### Mitigation Strategies

**1. Incremental Migration**
- Migrate one provider at a time
- Test thoroughly before next provider
- Allows rollback of single provider

**2. Parallel Development**
- Use feature branch for migration
- Allow team to continue work on main
- Merge when fully tested

**3. Communication**
- Daily standups during migration
- Clear status updates
- Migration war room (Slack channel)

**4. Testing**
- Unit tests per model
- Integration tests per provider
- Full regression after all migrations

**5. Rollback Planning**
- Document rollback for each phase
- Test rollback procedures beforehand
- Keep backups accessible

---

## Post-Migration Validation

### Week 6: Post-Migration Monitoring

**Day 1-3: Intensive Monitoring**

Monitor:
- Model build times (should be unchanged)
- Test failure rates (should be unchanged)
- Data freshness (should be unchanged)
- Error rates in logs
- Team feedback

**Day 4-5: Performance Analysis**

Compare:
- dbt compile times (before vs after)
- dbt build times (before vs after)
- CI/CD pipeline durations
- Query performance in Snowflake

**Week 2-4: Extended Monitoring**

Continue monitoring for:
- Unexpected issues
- Edge cases
- Team adaptation
- Process improvements

### Success Metrics

**Technical Metrics:**
- ✅ 0 test failures
- ✅ 0 data discrepancies
- ✅ <5% compile time increase
- ✅ <5% build time increase
- ✅ 0 production incidents

**Team Metrics:**
- ✅ 100% team trained
- ✅ >80% team satisfaction
- ✅ <1 day average adaptation time
- ✅ 0 rollbacks needed

**Process Metrics:**
- ✅ Migration completed on time
- ✅ All documentation updated
- ✅ CI/CD pipelines working
- ✅ Monitoring systems updated

---

## Appendix A: Migration Checklist Master

### Pre-Migration
- [ ] Team coordination complete
- [ ] Backups created
- [ ] Dependencies mapped
- [ ] Tools prepared
- [ ] Communication plan executed

### Phase 1: Foundation (Week 1)
- [ ] Directory structure created
- [ ] Chain registry created
- [ ] Provider docs created
- [ ] Tagging standards established
- [ ] Migration scripts ready
- [ ] Custom selectors configured

### Phase 2: Migration (Weeks 2-4)
- [ ] Goldsky migrated and validated
- [ ] Dune migrated and validated
- [ ] Flipside migrated and validated
- [ ] All tests passing
- [ ] All data validated

### Phase 3: Verification (Week 5)
- [ ] Old structure removed
- [ ] Full regression complete
- [ ] CI/CD updated
- [ ] Monitoring updated
- [ ] Documentation updated

### Phase 4: Training (Week 5-6)
- [ ] Training materials created
- [ ] Team trained
- [ ] Code review guidelines updated
- [ ] Questions answered

### Post-Migration
- [ ] Week 1 monitoring complete
- [ ] Performance validated
- [ ] Extended monitoring ongoing
- [ ] Success metrics achieved

---

## Appendix B: Contact Information

### Migration Team

- **Migration Lead:** [Name]
- **Backup Contact:** [Name]
- **dbt Expert:** [Name]
- **DevOps Contact:** [Name]

### Communication Channels

- **Slack Channel:** #provider-migration
- **Daily Standup:** [Time]
- **War Room:** [Link]
- **Status Doc:** [Link]

### Emergency Contacts

- **On-Call Engineer:** [Contact]
- **Tech Lead:** [Contact]
- **VP Engineering:** [Contact]

---

## Appendix C: Migration Timeline

```
Week 1: Foundation Setup
├─ Day 1-2: Directory structure + chain registry
├─ Day 3-4: Documentation templates + tagging standards
└─ Day 5: Scripts + selectors + team briefing

Week 2: Goldsky Migration
├─ Day 1-2: Move files + add tags
├─ Day 3: Testing + validation
├─ Day 4: Update dependencies
└─ Day 5: Commit + deploy

Week 3: Dune Migration
├─ Day 1-2: Move files + add tags
├─ Day 3: Testing + validation
├─ Day 4: Update dependencies
└─ Day 5: Commit + deploy

Week 4: Flipside Migration
├─ Day 1-2: Move files + add tags
├─ Day 3: Testing + validation
├─ Day 4: Update dependencies
└─ Day 5: Commit + deploy

Week 5: Verification & Cleanup
├─ Day 1: Remove old structure
├─ Day 2: Full regression testing
├─ Day 3: Update CI/CD + monitoring
├─ Day 4-5: Documentation + training prep

Week 6+: Training & Monitoring
├─ Training sessions
├─ Post-migration monitoring
└─ Performance analysis
```

---

**Document Version:** 1.0
**Last Updated:** 2026-01-16
**Status:** Ready for Execution
**Owner:** Architecture Team
