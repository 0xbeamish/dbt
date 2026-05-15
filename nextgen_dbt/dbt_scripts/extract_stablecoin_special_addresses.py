#!/usr/bin/env python3
"""
Extract special stablecoin addresses from legacy SQL files.

⚠️ DORMANT — one-off migration script. Last used 2026-01-10 to seed
protocol_contracts_seed.csv from legacy stablecoin pipeline. No live callers:
not invoked by any Dagster job, dbt model, macro, CI step, or schedule.
Preserved for reference only. Do not update internal mappings (e.g.,
get_vm_type) in response to changes elsewhere in the codebase — they affect
nothing.

This script extracts bridge and premint/treasury addresses from legacy stablecoin pipeline
and formats them as CSV rows ready to append to protocol_contracts_seed.csv.

Usage:
    python3 dbt_scripts/extract_stablecoin_special_addresses.py

Output:
    - bridge_addresses.csv: Bridge addresses ready to append
    - premint_addresses.csv: Premint/treasury addresses ready to append
    - special_addresses_combined.csv: All addresses combined

Author: Claude Code
Date: 2026-01-10
"""

import re
import os
import csv
from pathlib import Path
from typing import List, Dict, Optional, Tuple
from dataclasses import dataclass, asdict


@dataclass
class ProtocolContract:
    """Protocol contract entry matching the seed CSV schema."""
    protocol_code: str
    chain: str
    vm_type: str
    contract_address: str
    contract_type: str
    contract_subtype: str
    asset_class: str = ""
    token_symbol: str = ""
    token_name: str = ""
    decimals: str = ""
    deployment_block: str = ""
    deployment_date: str = ""
    deployment_tx_hash: str = ""
    deployer_address: str = ""
    description: str = ""
    parent_contract_address: str = ""
    destination_chain_id: str = ""
    destination_chain: str = ""
    destination_vm_type: str = ""
    bridge_direction: str = ""
    is_proxy: str = ""
    implementation_address: str = ""
    is_active: str = "True"
    deprecated_date: str = ""
    replacement_contract_id: str = ""
    source_system: str = "legacy_migration"
    source_identifier: str = ""
    first_observed_run_id: str = ""


def get_vm_type(chain: str) -> str:
    """Map chain name to VM type."""
    vm_mapping = {
        "ethereum": "evm",
        "arbitrum": "evm",
        "optimism": "evm",
        "base": "evm",
        "polygon": "evm",
        "bsc": "evm",
        "avalanche": "evm",
        "celo": "evm",
        "kaia": "evm",
        "katana": "evm",
        "sei": "evm",
        "plasma": "evm",
        "tron": "tvm",
        "solana": "svm",
        "sui": "movevm",
        "aptos": "movevm",
        "ton": "ton",
        "near": "nearvm",
    }
    return vm_mapping.get(chain, "evm")  # Default to EVM


def normalize_address(address: str, vm_type: str) -> str:
    """Normalize address to lowercase (except for Tron/Near which are case-sensitive)."""
    if vm_type in ["tvm", "nearvm"]:
        return address.lower()  # Tron/Near addresses have specific casing rules
    return address.lower()


def extract_values_from_sql(sql_content: str) -> List[Tuple[str, str]]:
    """
    Extract VALUES tuples from SQL file.

    Returns list of (token_address, special_address) tuples.
    """
    # Pattern to match VALUES clause with tuples
    # Handles both formats:
    #   ('0xabc...', '0xdef...')
    #   (contract_address, premint_address)

    # Find all tuples in the VALUES clause
    pattern = r"\(\s*'([^']+)'\s*,\s*'([^']+)'\s*\)"
    matches = re.findall(pattern, sql_content)

    return matches


def parse_comments_for_metadata(sql_content: str, address: str) -> Dict[str, str]:
    """
    Parse SQL comments near address to extract metadata (destination chain, bridge type, etc).

    Returns dict with keys: destination_chain, bridge_type, description
    """
    metadata = {
        "destination_chain": "",
        "bridge_type": "",
        "description": ""
    }

    # Split into lines and find the address
    lines = sql_content.split("\n")
    address_line_idx = None

    for idx, line in enumerate(lines):
        if address in line:
            address_line_idx = idx
            break

    if address_line_idx is None:
        return metadata

    # Look at comments in previous 5 lines
    comment_lines = []
    for i in range(max(0, address_line_idx - 5), address_line_idx):
        line = lines[i].strip()
        if line.startswith("--"):
            comment_text = line.replace("--", "").strip()
            comment_lines.append(comment_text)

    # Parse comments for destination chains
    all_comments = " ".join(comment_lines).lower()

    # Detect destination chains
    chains = ["polygon", "arbitrum", "optimism", "base", "bsc", "avalanche", "ethereum"]
    for chain in chains:
        if chain in all_comments:
            metadata["destination_chain"] = chain
            break

    # Detect bridge types
    bridge_types = ["wormhole", "axelar", "hypercore", "matic"]
    for bridge_type in bridge_types:
        if bridge_type in all_comments:
            metadata["bridge_type"] = bridge_type
            break

    # Combine comments for description
    if comment_lines:
        metadata["description"] = " - ".join(comment_lines)

    return metadata


def identify_protocol_from_token(token_address: str) -> str:
    """Identify protocol based on known token addresses."""
    # Known stablecoin contract addresses
    known_tokens = {
        "0xdac17f958d2ee523a2206206994597c13d831ec7": "tether",  # USDT Ethereum
        "0xa0b86991c6218b36c1d19d4a2e9eb0ce3606eb48": "circle",  # USDC Ethereum
        "0xaf88d065e77c8cc2239327c5edb3a432268e5831": "circle",  # USDC Arbitrum
        "0xf939e0a03fb07f59a73314e73794be0e57ac1b4e": "curve",  # crvUSD
        "tr7nhqjekqxgtci8q8zy4pl8otszgjlj6t": "tether",  # USDT Tron
    }

    normalized = token_address.lower()
    return known_tokens.get(normalized, "unknown")


def classify_premint_address(comments: str, token_address: str) -> Tuple[str, str]:
    """
    Classify premint address type based on comments and context.

    Returns: (contract_subtype, description_prefix)
    """
    comments_lower = comments.lower()

    if "unreleased" in comments_lower or "reserve" in comments_lower:
        return "reserve", "Reserve/Unreleased Supply"
    elif "pegkeeper" in comments_lower or "peg keeper" in comments_lower:
        return "pegkeeper", "PegKeeper"
    elif "controller" in comments_lower:
        return "controller", "Controller"
    elif "bridge" in comments_lower:
        return "bridge_reserve", "Bridge Reserve"
    else:
        return "treasury", "Treasury"


def extract_bridge_addresses(legacy_dir: Path) -> List[ProtocolContract]:
    """Extract bridge addresses from fact_*_stablecoin_bridge_addresses.sql files."""
    bridge_files = list(legacy_dir.glob("staging/*/fact_*_stablecoin_bridge_addresses.sql"))

    contracts = []

    for file_path in bridge_files:
        # Extract chain name from filename: fact_{chain}_stablecoin_bridge_addresses.sql
        chain = file_path.stem.replace("fact_", "").replace("_stablecoin_bridge_addresses", "")
        vm_type = get_vm_type(chain)

        print(f"Processing bridge file: {file_path.name} (chain={chain}, vm={vm_type})")

        with open(file_path, "r") as f:
            sql_content = f.read()

        # Extract VALUES tuples
        address_pairs = extract_values_from_sql(sql_content)

        for token_address, bridge_address in address_pairs:
            # Parse comments for metadata
            metadata = parse_comments_for_metadata(sql_content, bridge_address)

            # Identify protocol
            protocol_code = identify_protocol_from_token(token_address)

            # Normalize addresses
            token_address_norm = normalize_address(token_address, vm_type)
            bridge_address_norm = normalize_address(bridge_address, vm_type)

            # Determine bridge subtype
            bridge_subtype = metadata["bridge_type"] if metadata["bridge_type"] else "canonical"

            # Build description
            dest_chain = metadata["destination_chain"] if metadata["destination_chain"] else "unknown"
            description = metadata["description"] if metadata["description"] else f"Bridge to {dest_chain}"

            contract = ProtocolContract(
                protocol_code=protocol_code,
                chain=chain,
                vm_type=vm_type,
                contract_address=bridge_address_norm,
                contract_type="bridge",
                contract_subtype=bridge_subtype,
                parent_contract_address=token_address_norm,
                destination_chain=dest_chain,
                bridge_direction="outbound",
                description=description,
                source_identifier=f"{chain}_{bridge_subtype}_bridge_{bridge_address_norm[:10]}"
            )

            contracts.append(contract)

    print(f"Extracted {len(contracts)} bridge addresses from {len(bridge_files)} files")
    return contracts


def extract_premint_addresses(legacy_dir: Path) -> List[ProtocolContract]:
    """Extract premint/treasury addresses from fact_*_stablecoin_premint_addresses.sql files."""
    premint_files = list(legacy_dir.glob("staging/*/fact_*_stablecoin_premint_addresses.sql"))

    contracts = []

    for file_path in premint_files:
        # Extract chain name from filename
        chain = file_path.stem.replace("fact_", "").replace("_stablecoin_premint_addresses", "")
        vm_type = get_vm_type(chain)

        print(f"Processing premint file: {file_path.name} (chain={chain}, vm={vm_type})")

        with open(file_path, "r") as f:
            sql_content = f.read()

        # Extract VALUES tuples
        address_pairs = extract_values_from_sql(sql_content)

        for token_address, premint_address in address_pairs:
            # Parse comments for classification
            metadata = parse_comments_for_metadata(sql_content, premint_address)

            # Identify protocol
            protocol_code = identify_protocol_from_token(token_address)

            # Normalize addresses
            token_address_norm = normalize_address(token_address, vm_type)
            premint_address_norm = normalize_address(premint_address, vm_type)

            # Classify premint type
            contract_subtype, desc_prefix = classify_premint_address(
                metadata["description"], token_address_norm
            )

            # Build description
            description = metadata["description"] if metadata["description"] else f"{desc_prefix} Address"

            contract = ProtocolContract(
                protocol_code=protocol_code,
                chain=chain,
                vm_type=vm_type,
                contract_address=premint_address_norm,
                contract_type="treasury",
                contract_subtype=contract_subtype,
                parent_contract_address=token_address_norm,
                description=description,
                source_identifier=f"{chain}_{contract_subtype}_{premint_address_norm[:10]}"
            )

            contracts.append(contract)

    print(f"Extracted {len(contracts)} premint/treasury addresses from {len(premint_files)} files")
    return contracts


def write_csv(contracts: List[ProtocolContract], output_path: Path):
    """Write contracts to CSV file."""
    if not contracts:
        print(f"No contracts to write to {output_path}")
        return

    # Get all field names from dataclass
    fieldnames = list(asdict(contracts[0]).keys())

    with open(output_path, "w", newline="") as f:
        writer = csv.DictWriter(f, fieldnames=fieldnames)
        writer.writeheader()

        for contract in contracts:
            writer.writerow(asdict(contract))

    print(f"Wrote {len(contracts)} contracts to {output_path}")


def main():
    """Main execution function."""
    print("=" * 80)
    print("Stablecoin Special Address Extraction")
    print("=" * 80)
    print()

    # Use script location to find paths (works regardless of cwd)
    script_dir = Path(__file__).parent      # nextgen_dbt/dbt_scripts/
    base_path = script_dir.parent           # nextgen_dbt/
    project_root = base_path.parent         # outer repo root (where legacy models are)

    print(f"Script location: {script_dir}")
    print(f"NextGen path: {base_path}")
    print(f"Legacy repo root: {project_root}")

    # Set paths
    legacy_dir = project_root / "models"  # Legacy files are in outer repo
    output_dir = base_path / "dbt_scripts" / "output"  # Output to nextgen_dbt
    output_dir.mkdir(parents=True, exist_ok=True)

    # Extract bridge addresses
    print("\n" + "=" * 80)
    print("EXTRACTING BRIDGE ADDRESSES")
    print("=" * 80)
    bridge_contracts = extract_bridge_addresses(legacy_dir)

    # Extract premint addresses
    print("\n" + "=" * 80)
    print("EXTRACTING PREMINT/TREASURY ADDRESSES")
    print("=" * 80)
    premint_contracts = extract_premint_addresses(legacy_dir)

    # Write outputs
    print("\n" + "=" * 80)
    print("WRITING OUTPUT FILES")
    print("=" * 80)

    bridge_output = output_dir / "bridge_addresses.csv"
    premint_output = output_dir / "premint_addresses.csv"
    combined_output = output_dir / "special_addresses_combined.csv"

    write_csv(bridge_contracts, bridge_output)
    write_csv(premint_contracts, premint_output)
    write_csv(bridge_contracts + premint_contracts, combined_output)

    # Summary
    print("\n" + "=" * 80)
    print("EXTRACTION COMPLETE")
    print("=" * 80)
    print(f"Bridge addresses: {len(bridge_contracts)}")
    print(f"Premint/treasury addresses: {len(premint_contracts)}")
    print(f"Total addresses: {len(bridge_contracts) + len(premint_contracts)}")
    print()
    print("Output files:")
    print(f"  - {bridge_output}")
    print(f"  - {premint_output}")
    print(f"  - {combined_output}")
    print()
    print("Next steps:")
    print("  1. Review the CSV files for accuracy")
    print("  2. Append to: nextgen_dbt/models/dimensions/protocol_contracts/seeds/protocol_contracts_seed.csv")
    print("  3. Run: dbt seed --select protocol_contracts_seed --full-refresh")
    print("  4. Run: dbt build --select +gold_protocol_contracts --full-refresh")
    print()

    return 0


if __name__ == "__main__":
    exit(main())
