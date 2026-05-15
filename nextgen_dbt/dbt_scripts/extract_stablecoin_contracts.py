#!/usr/bin/env python3
"""
Extract stablecoin contract data from legacy VALUES statements.

This script parses all fact_*_stablecoin_contracts.sql files to extract
contract information and generate protocol_contracts_seed.csv.

Usage:
    python3 extract_stablecoin_contracts.py
"""

import glob
import re
import csv
from typing import List, Dict, Optional
from pathlib import Path
from datetime import datetime

# Chain name to VM type mapping
CHAIN_VM_TYPES = {
    'ethereum': 'evm',
    'polygon': 'evm',
    'arbitrum': 'evm',
    'optimism': 'evm',
    'base': 'evm',
    'bsc': 'evm',
    'avalanche': 'evm',
    'kaia': 'evm',
    'blast': 'evm',
    'celo': 'evm',
    'plasma': 'evm',
    'mantle': 'evm',
    'katana': 'evm',
    'linea': 'evm',
    'hyperevm': 'evm',
    'sonic': 'evm',
    'monad': 'evm',
    'sei': 'evm',
    'aptos': 'movevm',
    'sui': 'movevm',
    'solana': 'svm',
    'ton': 'tvm',
    'tron': 'tvm',
    'stellar': 'stellar',
    'ripple': 'xrpl',
    'near': 'nearvm',
}

# Symbol to protocol mapping (natural key slugs)
#
# NOTE: Multiple tokens can map to the same protocol (intentional):
# - Protocols may issue multiple stablecoins (USDC/EURC → circle, USDT/EURT → tether)
# - Different capitalizations of same token (USDe/USDE → ethena)
# - Protocol variations (FRAX/FRXUSD → frax)
#
SYMBOL_TO_PROTOCOL = {
    # Major stablecoins
    'USDC': 'circle',        # Circle USD Coin
    'USDT': 'tether',        # Tether USD
    'DAI': 'dai',
    'BUSD': 'busd',
    'USDe': 'ethena',        # Ethena USDe (alternative capitalization)
    'USDE': 'ethena',        # Ethena USDe (alternative capitalization)

    # Other USD stablecoins
    'PYUSD': 'paypal',
    'EURC': 'circle',        # Circle Euro Coin (same protocol as USDC)
    'USDP': 'paxos',
    'AUSD': 'agora',
    'USDS': 'makerdao',
    'FDUSD': 'first_digital',
    'USDY': 'ondo',
    'USD0': 'usual',
    'USDX': 'usdx_money',
    'USR': 'resolv',
    'TUSD': 'trueusd',
    'FRAX': 'frax',
    'RLUSD': 'ripple',
    'USDA': 'usda',
    'DEUSD': 'elixir',
    'GHO': 'aave',
    'DOLA': 'inverse',
    'FLEXUSD': 'flexusd',
    'USDZ': 'anzen',
    'USDTB': 'usdtb',
    'CRVUSD': 'curve',
    'GUSD': 'gemini',
    'S_USD': 'synthetix',
    'USDD': 'tron_dao',
    'FRXUSD': 'frax',        # Frax USD (same protocol as FRAX above)
    'MIM': 'abracadabra',
    'USN': 'noon',
    'USD3': 'web3_dollar',
    'USDG': 'global_dollar',
    'ANGLE_USD': 'angle',
    'FXUSD': 'fx_protocol',

    # Euro stablecoins
    'EURT': 'tether',        # Tether Euro (same protocol as USDT)
    'AEUR': 'anchored_coins',
    'EURA': 'angle',
    'EURS': 'stasis',
    'EURCV': 'societe_generale',

    # Celo currencies (Mento protocol)
    'CREAL': 'mento',
    'CUSD': 'mento',
    'CEUR': 'mento',
    'CKES': 'mento',
    'CGHS': 'mento',
    'CJPY': 'mento',
    'CNGN': 'mento',
    'CCHF': 'mento',
    'CGBP': 'mento',
    'CAUD': 'mento',
    'CCAD': 'mento',
    'CZAR': 'mento',

    # Other stablecoins
    'LUSD': 'liquity',       # Liquity USD (liquity protocol issues multiple tokens)
    'BOLD': 'liquity',       # Liquity BOLD (same protocol as LUSD)
    'IDRT': 'rupiah_token',
    'IDRX': 'idrx',
    'TRYB': 'bilira',
    'LVLUSD': 'level',
    'USDFALCON': 'falcon_finance',
    'USD1': 'wlfi',
    'XSGD': 'xsgd',
    'XUSD': 'straitsx',
    'GYEN': 'gyen',
    'MUSD': 'metamask',
    'USYC': 'hashnote',
    'BRLA': 'brla',
    'USDAI': 'usdai',
    'USDGLO': 'glo_dollar',
    'PUSO': 'puso',
    'SYRUPUSDT': 'syrup_finance',

    # Chain-specific stablecoins
    'USDB': 'blast',  # Blast native USD
    'USDF': 'stakestone',  # StakeStone USD
    'LISUSD': 'lista_dao',  # Lista DAO
    'CGUSD': 'coinbase',  # Coinbase Global USD
    'USDH': 'hyperevm',  # HyperEVM USD (hyperevm protocol issues multiple tokens)
    'FEUSD': 'hyperevm',  # HyperEVM feUSD (same protocol as USDH)
    'USDXL': 'hyperevm',  # HyperEVM USDXL (same protocol as USDH)
    'AZND': 'monad',  # Monad AZND (monad protocol issues multiple tokens)
    'USDT0': 'monad',  # Monad USDT variant (same protocol as AZND)

    # RWA / Yield-bearing tokens
    'BUIDL': 'blackrock',
    'WTGXX': 'wisdomtree',
    'BENJI': 'franklin_templeton',
    'MONY': 'mony',
    'OUSG': 'ondo',          # Ondo Short-Term US Government Bond (same protocol as USDY)
    'FDIT': 'fidelity',
    'JTRSY': 'janus_henderson',
    'VBILL': 'vaneck',
    'A7A5': 'a7a5',
}


def extract_chain_from_path(file_path: str) -> Optional[str]:
    """Extract chain name from file path."""
    match = re.search(r'fact_(\w+)_stablecoin_contracts\.sql$', file_path)
    if match:
        return match.group(1)
    return None


def parse_values_statement(content: str) -> List[tuple]:
    """
    Parse VALUES statement from SQL file.

    Expected format:
    VALUES
        ('USDC', '0xAddress...', 6, 'usd-coin', 0),
        ('USDT', '0xAddress...', 6, 'tether', 0)

    Returns list of tuples: (symbol, address, decimals, coingecko_id, initial_supply)
    """
    values_pattern = r'values\s+(.*?)\)\s+as\s+results'
    values_match = re.search(values_pattern, content, re.IGNORECASE | re.DOTALL)

    if not values_match:
        return []

    values_block = values_match.group(1)

    # Parse each row
    row_pattern = r"\(\s*'([^']+)',\s*'(0x[a-fA-F0-9]+)',\s*(\d+),\s*'([^']*)',\s*(\d+)\s*\)"
    matches = re.findall(row_pattern, values_block)
    return matches


def extract_contracts() -> List[Dict]:
    """Extract all stablecoin contracts from legacy SQL files."""
    contracts = []

    # Use relative path from script location to repository root
    script_dir = Path(__file__).parent
    base_path = script_dir.parent  # Go up from dbt_scripts/ to nextgen_dbt/
    repo_root = base_path.parent   # Go up from nextgen_dbt/ to repository root

    pattern = 'models/staging/*/fact_*_stablecoin_contracts.sql'
    files = list(repo_root.glob(pattern))

    # Also check metrics folder
    metrics_pattern = 'models/metrics/stablecoins/contracts/fact_*_stablecoin_contracts.sql'
    files.extend(repo_root.glob(metrics_pattern))

    # Add ethereum file explicitly
    ethereum_file = repo_root / 'models/staging/ethereum/fact_ethereum_stablecoin_contracts.sql'
    if ethereum_file.exists() and ethereum_file not in files:
        files.append(ethereum_file)

    print(f"Found {len(files)} stablecoin contract files")

    for file_path in files:
        chain = extract_chain_from_path(str(file_path))

        if not chain:
            print(f"Warning: Could not extract chain from {file_path}")
            continue

        if chain not in CHAIN_VM_TYPES:
            print(f"Warning: Unknown chain '{chain}' in {file_path}")
            continue

        vm_type = CHAIN_VM_TYPES[chain]

        try:
            with open(file_path, 'r') as f:
                content = f.read()
        except Exception as e:
            print(f"Error reading {file_path}: {e}")
            continue

        values_data = parse_values_statement(content)

        if not values_data:
            print(f"Warning: No VALUES found in {file_path}")
            continue

        print(f"  {chain}: {len(values_data)} contracts")

        for symbol, address, decimals, coingecko_id, initial_supply in values_data:
            # Determine protocol
            protocol = SYMBOL_TO_PROTOCOL.get(symbol.upper())

            if not protocol:
                # Fallback: use lowercased symbol
                protocol = symbol.lower()
                print(f"    Warning: No protocol mapping for symbol '{symbol}', using '{protocol}'")

            contracts.append({
                'protocol_code': protocol,
                'chain': chain,
                'vm_type': vm_type,
                'contract_address': address.lower(),
                'contract_type': 'token',
                'contract_subtype': 'erc20',
                'asset_class': 'stablecoin',  # All contracts extracted by this script are stablecoins
                'token_symbol': symbol,
                'token_name': None,
                'decimals': int(decimals),
                'deployment_block': None,
                'deployment_date': None,
                'deployment_tx_hash': None,
                'deployer_address': None,
                'description': f"{symbol} stablecoin contract on {chain}",
                'parent_contract_address': None,  # Tokens don't have parents
                'destination_chain_id': None,  # Not applicable for tokens
                'destination_chain': None,  # Not applicable for tokens
                'destination_vm_type': None,  # Not applicable for tokens
                'bridge_direction': None,  # Not applicable for tokens
                'is_proxy': None,
                'implementation_address': None,
                'is_active': True,
                'deprecated_date': None,
                'replacement_contract_id': None,
                'source_system': 'legacy_migration',
                'source_identifier': f"{chain}_{symbol.lower()}",
                'first_observed_run_id': None,
                'coingecko_id': coingecko_id if coingecko_id else None,
            })

    return contracts


def write_seed_csv(contracts: List[Dict], output_path: str):
    """Write contracts to seed CSV."""
    fieldnames = [
        'protocol_code',
        'chain',
        'vm_type',
        'contract_address',
        'contract_type',
        'contract_subtype',
        'asset_class',
        'token_symbol',
        'token_name',
        'decimals',
        'deployment_block',
        'deployment_date',
        'deployment_tx_hash',
        'deployer_address',
        'description',
        'parent_contract_address',
        'destination_chain_id',
        'destination_chain',
        'destination_vm_type',
        'bridge_direction',
        'is_proxy',
        'implementation_address',
        'is_active',
        'deprecated_date',
        'replacement_contract_id',
        'source_system',
        'source_identifier',
        'first_observed_run_id'
    ]

    with open(output_path, 'w', newline='') as f:
        writer = csv.DictWriter(f, fieldnames=fieldnames, extrasaction='ignore')
        writer.writeheader()
        writer.writerows(contracts)

    print(f"\nWrote {len(contracts)} contracts to {output_path}")


def generate_summary_report(contracts: List[Dict]):
    """Generate summary statistics."""
    print("\n" + "=" * 60)
    print("EXTRACTION SUMMARY")
    print("=" * 60)

    print(f"Total contracts extracted: {len(contracts)}")

    # By chain
    print("\nContracts by chain:")
    chain_counts = {}
    for contract in contracts:
        chain = contract['chain']
        chain_counts[chain] = chain_counts.get(chain, 0) + 1

    for chain in sorted(chain_counts.keys()):
        vm = CHAIN_VM_TYPES.get(chain, 'unknown')
        print(f"  {chain:20s} ({vm:4s}): {chain_counts[chain]:3d}")

    # By protocol
    print("\nContracts by protocol (top 20):")
    protocol_counts = {}
    for contract in contracts:
        protocol = contract['protocol_code']
        protocol_counts[protocol] = protocol_counts.get(protocol, 0) + 1

    for protocol, count in sorted(protocol_counts.items(), key=lambda x: x[1], reverse=True)[:20]:
        print(f"  {protocol:20s}: {count:3d}")

    # Unique symbols
    unique_symbols = set(contract['token_symbol'] for contract in contracts)
    print(f"\nUnique token symbols: {len(unique_symbols)}")

    # Unmapped symbols (now should be fewer with Mento mapping)
    unmapped = []
    for contract in contracts:
        symbol = contract['token_symbol'].upper()
        if symbol not in SYMBOL_TO_PROTOCOL and contract['protocol_code'] == contract['token_symbol'].lower():
            unmapped.append(symbol)

    if unmapped:
        unmapped_unique = sorted(set(unmapped))
        print(f"\nWARNING: {len(unmapped_unique)} unmapped symbols (fallback to lowercase):")
        for symbol in unmapped_unique[:20]:
            print(f"  - {symbol}")
        if len(unmapped_unique) > 20:
            print(f"  ... and {len(unmapped_unique) - 20} more")


def main():
    """Main extraction workflow."""
    print("=" * 60)
    print("STABLECOIN CONTRACT EXTRACTION (v2)")
    print("=" * 60)
    print(f"Timestamp: {datetime.now().isoformat()}")
    print("\nChanges in v2:")
    print("- Using natural keys: protocol, chain, vm_type")
    print("- artemis_chain_id will be generated via JOIN to dim_chains")
    print()

    contracts = extract_contracts()

    if not contracts:
        print("ERROR: No contracts extracted!")
        return

    generate_summary_report(contracts)

    # Use relative path from script location
    script_dir = Path(__file__).parent      # nextgen_dbt/dbt_scripts/
    base_path = script_dir.parent           # nextgen_dbt/
    output_dir = script_dir / 'output'
    output_dir.mkdir(parents=True, exist_ok=True)
    
    output_path = output_dir / 'stablecoin_contracts.csv'
    write_seed_csv(contracts, output_path)

    print("\n" + "=" * 60)
    print("EXTRACTION COMPLETE")
    print("=" * 60)
    print(f"\nOutput: {output_path}")
    print(f"\nNext steps:")
    print(f"1. Review {output_path}")
    print(f"2. Verify protocol mappings")
    print(f"3. Append to: nextgen_dbt/models/dimensions/protocol_contracts/seeds/protocol_contracts_seed.csv")
    print(f"4. Run: dbt seed --select protocol_contracts_seed --full-refresh")


if __name__ == "__main__":
    main()
