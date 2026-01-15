# Chain Names Reference for force_full_chains

## Available Chain Names

The `force_full_chains` variable now accepts **human-readable chain names** instead of Artemis chain IDs.

### Query to Find Available Chains

```sql
-- Get list of all available chain names
SELECT
    chain as chain_name,
    artemis_chain_id,
    chain_id,
    vm_type
FROM GOLD.CHAIN_METADATA.chains
ORDER BY chain;
```

### Common Chain Names (as of 2026-01-12)

| Chain Name | Artemis Chain ID | Chain ID | VM Type |
|------------|------------------|----------|---------|
| `ethereum` | `eip155:1` | 1 | evm |
| `kaia` | `eip155:8217` | 8217 | evm |
| `abstract` | `eip155:?` | ? | evm |
| `arbitrum` | `eip155:42161` | 42161 | evm |
| `optimism` | `eip155:10` | 10 | evm |
| `polygon` | `eip155:137` | 137 | evm |
| `base` | `eip155:8453` | 8453 | evm |
| `avalanche` | `eip155:43114` | 43114 | evm |

*Note: This list may not be complete. Run the query above to get the current list.*

## Usage Examples

### Force Full Refresh for Single Chain

```bash
# Ethereum only
dbt run --select fact_evm_decoded_events \
  --vars '{"force_full_chains": ["ethereum"]}'

# Kaia only
dbt run --select fact_evm_decoded_events \
  --vars '{"force_full_chains": ["kaia"]}'
```

### Force Full Refresh for Multiple Chains

```bash
# Ethereum and Kaia
dbt run --select fact_evm_decoded_events \
  --vars '{"force_full_chains": ["ethereum", "kaia"]}'

# All L2s
dbt run --select fact_evm_decoded_events \
  --vars '{"force_full_chains": ["arbitrum", "optimism", "base"]}'
```

### Case Insensitive

Chain names are **case insensitive**, so these all work:

```bash
--vars '{"force_full_chains": ["ethereum"]}'
--vars '{"force_full_chains": ["Ethereum"]}'
--vars '{"force_full_chains": ["ETHEREUM"]}'
```

## How It Works

The `forced_chain_ids` CTE maps chain names to artemis_chain_id:

```sql
forced_chain_ids as (
    select distinct artemis_chain_id
    from GOLD.CHAIN_METADATA.chains
    where lower(chain) in ('ethereum', 'kaia', 'abstract')  -- Your input
)
```

## Backward Compatibility

**Old syntax (Artemis chain IDs) is NO LONGER SUPPORTED**:
```bash
# ❌ This will NOT work anymore
--vars '{"force_full_chains": ["eip155:1"]}'
```

**New syntax (human-readable names)**:
```bash
# ✅ Use this instead
--vars '{"force_full_chains": ["ethereum"]}'
```

If you need to use Artemis chain IDs directly for some reason, you would need to modify the `forced_chain_ids` CTE to support both formats.

## Troubleshooting

### Chain Not Found

If you specify a chain name that doesn't exist:

```bash
dbt run --select fact_evm_decoded_events \
  --vars '{"force_full_chains": ["invalid_chain"]}'
```

**Result**: The `forced_chain_ids` CTE will return 0 rows, effectively ignoring the invalid chain name. No error will be raised.

**Fix**: Check available chain names with the query at the top of this document.

### Typos

Common typos to watch for:
- `etherum` → `ethereum`
- `arbiturm` → `arbitrum`
- `optimisim` → `optimism`

### Verify Chain Mapping

To verify what artemis_chain_id your chain name maps to:

```sql
SELECT
    chain,
    artemis_chain_id
FROM GOLD.CHAIN_METADATA.chains
WHERE lower(chain) = 'ethereum';  -- Replace with your chain name
```

---

**Last Updated**: 2026-01-12
**Related**: See `decoded_events_refactoring_summary.md` for full configuration documentation
