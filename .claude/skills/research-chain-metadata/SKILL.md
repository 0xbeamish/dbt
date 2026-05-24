---
name: research-chain-metadata
description: Use when onboarding a new chain and you need to discover chain identity (chain_id, native token, coingecko_id), gas token details, protocol contracts, and validate seed data before setup.
---

# Research Chain Metadata

Discover and validate chain metadata required for onboarding. Produces a research summary that `/setup-chain-prerequisites` consumes to write seed rows.

## Arguments

- `chain` (required): Chain name (e.g., `monad`, `berachain`)

## Workflow

### Phase 1: Chain Identity

Use web search to discover:

| Field | Source | Example |
|-------|--------|---------|
| `chain_id_reference` | ChainList.org, block explorer (numeric for EVM, string ID for Cosmos/other) | `130` |
| `chain_id_format` | Always `eip155` for EVM | `eip155` |
| `native_token_symbol` | CoinGecko, block explorer | `ETH` |
| `native_token_decimals` | Token contract, CoinGecko (usually 18) | `18` |
| `coingecko_id` | CoinGecko search | `ethereum` |
| `gas_token_symbol` | Block explorer (often same as native) | `ETH` |
| `gas_token_decimals` | Token contract | `18` |
| `gas_token_coingecko_id` | CoinGecko search | `ethereum` |
| `display_name` | Official site | `Ethereum` |
| `block_explorer_url` | Official site | `https://etherscan.io/` |

For L2 chains, also discover:

| Field | Source |
|-------|--------|
| `chain_type` | `layer-2` |
| `tech_stack` | `op-stack`, `zk-stack`, `arbitrum-nitro`, etc. |
| `settlement_chain_id` | Usually `1` (Ethereum mainnet) |
| `da_layer` | `ethereum`, `eigenda`, `celestia`, etc. |

### Phase 2: Validate CoinGecko IDs

For both `coingecko_id` and `gas_token_coingecko_id`, verify they resolve via web search or API check. If the ID doesn't resolve, search CoinGecko for the correct ID. Note any discrepancies.

### Phase 3: Protocol Contracts Discovery

Search for known protocols deployed on this chain:
- **DEXes**: Uniswap, SushiSwap, PancakeSwap, etc.
- **Bridges**: Official bridge, LayerZero, Wormhole, etc.
- **Stablecoins**: USDC, USDT, DAI contract addresses
- **Lending**: Aave, Compound forks

For each discovered contract:
1. Verify address on block explorer (contract exists, is verified)
2. Note: `contract_address`, `protocol_code`, `contract_type`, `contract_subtype`, `asset_class`
3. Cross-check `protocol_code` exists in `nextgen_dbt/models/dimensions/protocols/seeds/protocols_seed.csv`
4. If protocol_code is MISSING from protocols_seed.csv, note it — it must be added

### Phase 4: Check Existing Seeds

Check if the chain already has any seed data:

```bash
grep "<chain>" nextgen_dbt/models/dimensions/chains/seeds/chains_seed.csv
grep "<chain>" nextgen_dbt/models/dimensions/protocol_contracts/seeds/protocol_contracts_seed.csv
```

If entries exist, validate them against the research above. Flag any discrepancies.

### Phase 5: Research Summary

Display a summary for user review:

```
## Chain Metadata Research: <chain>

### Identity
- chain_id: eip155:<N>
- native_token: <SYMBOL> (decimals: 18, coingecko: <id>)
- gas_token: <SYMBOL> (decimals: <N>, coingecko: <id>)
- type: layer-1 | layer-2 (<tech_stack>)
- block_explorer: <url>

### Protocol Contracts Found
| Protocol | Address | Type | Subtype |
|----------|---------|------|---------|
| uniswap_v3 | 0x... | dex | router |
| usdc | 0x... | token | stablecoin |

### Missing from protocols_seed.csv
- <protocol_code> (needs to be added)

### Seed Status
- chains_seed.csv: [EXISTS / MISSING]
- protocol_contracts_seed.csv: [N contracts found / NONE]

Approve research to proceed to /setup-chain-prerequisites? (y/n)
```

## Key Rules

- All contract addresses must be lowercase, 42 characters (0x + 40 hex)
- Verify coingecko IDs actually resolve before reporting
- Cross-check every protocol_code against protocols_seed.csv
- Reference: `nextgen_dbt/documentation/agents/DIM_CHAINS_SETUP.md` for the full 26-field specification
