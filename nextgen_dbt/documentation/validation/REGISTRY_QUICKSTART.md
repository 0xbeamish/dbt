# Registry Orchestration - Quick Start

## TL;DR

Use selectors to automatically run fact tables + registry together:

```bash
# Run blocks + registry
dbt run --selector evm_blocks_with_registry

# Run all fact tables + registry
dbt run --selector evm_facts_with_registry
```

## Available Selectors

| Selector | Description | Models Included |
|----------|-------------|-----------------|
| `evm_facts_with_registry` | All EVM fact tables + registry | fact_evm_blocks, fact_evm_events, fact_evm_traces, fact_evm_transactions, int_evm_fact_chain_registry |
| `evm_blocks_with_registry` | Blocks + registry | fact_evm_blocks, int_evm_fact_chain_registry |
| `evm_events_with_registry` | Events + registry | fact_evm_events, int_evm_fact_chain_registry |
| `evm_traces_with_registry` | Traces + registry | fact_evm_traces, int_evm_fact_chain_registry |
| `evm_transactions_with_registry` | Transactions + registry | fact_evm_transactions, int_evm_fact_chain_registry |

## Verify Selectors

```bash
# List models that will run
dbt list --selector evm_blocks_with_registry

# Expected output:
# artemis_nextgen.chains.evm.all.fact_evm_blocks
# artemis_nextgen.chains.evm.registries.int_evm_fact_chain_registry
```

## How It Works

**Execution Order:**
1. Fact table compiles (queries registry for new chain detection)
2. Fact table runs (inserts/updates data)
3. Registry runs (picks up new data from fact table)
4. Next run: Registry has updated counts

**New Chain Detection:**
- Registry queried at compile time
- Chain not in registry = full load (`where 1=1`)
- Chain in registry = incremental load (date filter)

## Production Usage

```bash
# Incremental run (default)
dbt run --selector evm_blocks_with_registry

# With forced chain reload
dbt run --selector evm_blocks_with_registry --vars '{"force_full_chains": ["ethereum"]}'

# Full refresh (rare - rebuilds everything)
dbt run --selector evm_blocks_with_registry --full-refresh
```

## First Time Setup

```bash
# 1. Create empty registry scaffold
dbt run --select int_evm_fact_chain_registry

# 2. Run fact tables (will populate registry)
dbt run --selector evm_facts_with_registry
```

## Test Predicates

```bash
# Normal incremental
dbt run-operation test_fact_predicates --args '{"fact_type": "blocks"}'

# Forced chain
dbt run-operation test_fact_predicates --args '{"fact_type": "blocks"}' \
    --vars '{"force_full_chains": ["ethereum"]}'
```

---

**Full Documentation**: See [REGISTRY_ORCHESTRATION.md](./REGISTRY_ORCHESTRATION.md)
