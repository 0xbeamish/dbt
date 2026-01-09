#!/usr/bin/env python3
"""
Enhance applications seed file with new protocol fields.

Adds:
- protocol_name_clean: Normalized name for matching
- aliases: JSON array of alternative names
- protocol_type: Classification based on category_code
- metadata_json: Flexible metadata storage
"""

import csv
import json
import re
from pathlib import Path
from typing import List, Dict, Any


def clean_protocol_name(name: str) -> str:
    """
    Generate normalized protocol name for matching.

    Rules:
    - Lowercase
    - Remove special characters except underscore
    - Replace spaces with underscores
    - Remove common suffixes like "Protocol", "Network"
    """
    if not name:
        return ""

    # Lowercase
    cleaned = name.lower()

    # Remove common suffixes
    suffixes = [' protocol', ' network', ' finance', ' app', ' dao']
    for suffix in suffixes:
        if cleaned.endswith(suffix):
            cleaned = cleaned[:-len(suffix)]

    # Replace spaces with underscores
    cleaned = cleaned.replace(' ', '_')

    # Remove special characters (keep alphanumeric and underscore)
    cleaned = re.sub(r'[^a-z0-9_]', '', cleaned)

    # Remove duplicate underscores
    cleaned = re.sub(r'_+', '_', cleaned)

    # Remove leading/trailing underscores
    cleaned = cleaned.strip('_')

    return cleaned


def generate_aliases(protocol_name: str, symbol: str, protocol_id: str) -> List[str]:
    """
    Generate common aliases for protocol.

    Includes:
    - Original protocol name
    - Symbol variations (upper/lower)
    - Name without spaces
    - Name without common suffixes
    """
    aliases = []

    # Add protocol name
    if protocol_name:
        aliases.append(protocol_name)

        # Add name without spaces
        no_space = protocol_name.replace(' ', '')
        if no_space != protocol_name:
            aliases.append(no_space)

        # Add variations without suffixes
        suffixes = [' Protocol', ' Network', ' Finance', ' App', ' DAO']
        for suffix in suffixes:
            if protocol_name.endswith(suffix):
                without_suffix = protocol_name[:-len(suffix)]
                aliases.append(without_suffix)

    # Add symbol variations
    if symbol:
        aliases.append(symbol.upper())
        aliases.append(symbol.lower())
        aliases.append(symbol.capitalize())

    # Add protocol_id as alias
    if protocol_id:
        aliases.append(protocol_id)
        # Add capitalized version
        aliases.append(protocol_id.capitalize())

    # Deduplicate while preserving order
    seen = set()
    unique_aliases = []
    for alias in aliases:
        if alias and alias not in seen:
            seen.add(alias)
            unique_aliases.append(alias)

    return unique_aliases


def infer_protocol_type(category_code: str, sub_category_code: str) -> str:
    """
    Map category_code to protocol_type.

    Protocol types:
    - token: Stablecoins, governance tokens, wrapped assets
    - defi_app: DeFi applications with UI
    - bridge: Cross-chain bridges
    - dao: Governance DAOs
    - nft_collection: NFT projects
    - infrastructure: Chain infrastructure
    - cefi: Centralized exchanges/services
    - gaming: Gaming/metaverse
    - social: Social/communication platforms
    """
    if not category_code:
        # Check sub_category for hints
        if sub_category_code:
            sub_lower = sub_category_code.lower()
            if any(x in sub_lower for x in ['token', 'coin']):
                return 'token'
            elif any(x in sub_lower for x in ['bridge', 'router']):
                return 'bridge'
        return 'defi_app'  # Default

    category = category_code.lower()

    # Token-related
    if category in ['stablecoin', 'token']:
        return 'token'

    # DeFi applications
    if category in ['defi', 'dex', 'amm', 'lending', 'perpetuals', 'synthetics',
                    'asset_management', 'staking', 'payments', 'insurance']:
        return 'defi_app'

    # Bridges
    if category in ['bridge', 'cross_chain_bridge', 'messaging_protocol']:
        return 'bridge'

    # DAOs
    if category == 'dao':
        return 'dao'

    # NFT
    if category in ['nft_app', 'nft_marketplace', 'collectible']:
        return 'nft_collection'

    # Infrastructure
    if category in ['infrastructure', 'oracle', 'indexer', 'wallet', 'depin']:
        return 'infrastructure'

    # CEX/CeFi
    if category in ['cefi', 'cex']:
        return 'cefi'

    # Gaming
    if category in ['gaming', 'metaverse', 'gambling']:
        return 'gaming'

    # Social
    if category == 'social':
        return 'social'

    # Default
    return 'defi_app'


def build_metadata_json(row: Dict[str, str]) -> Dict[str, Any]:
    """
    Build metadata JSON from row data.

    Includes legacy fields and external IDs.
    """
    metadata = {}

    # Add legacy ARTEMIS_ID if present
    if row.get('ARTEMIS_ID'):
        metadata['legacy_artemis_id'] = row['ARTEMIS_ID']

    # Add external IDs
    external_ids = {}
    if row.get('COINGECKO_ID'):
        external_ids['coingecko'] = row['COINGECKO_ID']
    if row.get('ECOSYSTEM_ID'):
        external_ids['ecosystem'] = row['ECOSYSTEM_ID']
    if row.get('DEFILLAMA_PROTOCOL_ID'):
        external_ids['defillama'] = row['DEFILLAMA_PROTOCOL_ID']

    if external_ids:
        metadata['external_ids'] = external_ids

    return metadata if metadata else {}


def enhance_seed_file(
    input_path: Path,
    output_path: Path
) -> None:
    """
    Enhance seed file with new protocol fields.
    """
    print(f"Reading seed file: {input_path}")

    with open(input_path, 'r', encoding='utf-8') as f:
        reader = csv.DictReader(f)
        rows = list(reader)

    print(f"Processing {len(rows)} rows...")

    enhanced_rows = []
    for row in rows:
        protocol_id = row['ARTEMIS_APPLICATION_ID']
        protocol_name = row['APP_NAME']
        category_code = row['ARTEMIS_CATEGORY_ID']
        sub_category_code = row['ARTEMIS_SUB_CATEGORY_ID']
        symbol = row['SYMBOL']

        # Generate new fields
        protocol_name_clean = clean_protocol_name(protocol_name)
        aliases = generate_aliases(protocol_name, symbol, protocol_id)
        protocol_type = infer_protocol_type(category_code, sub_category_code)
        metadata = build_metadata_json(row)

        # Create enhanced row
        enhanced_row = {
            'PROTOCOL_ID': protocol_id,
            'PROTOCOL_NAME': protocol_name,
            'PROTOCOL_NAME_CLEAN': protocol_name_clean,
            'ALIASES': json.dumps(aliases),
            'PROTOCOL_TYPE': protocol_type,
            'CATEGORY_CODE': category_code,
            'SUB_CATEGORY_CODE': sub_category_code,
            'COINGECKO_ID': row['COINGECKO_ID'],
            'ECOSYSTEM_ID': row['ECOSYSTEM_ID'],
            'DEFILLAMA_PROTOCOL_ID': row['DEFILLAMA_PROTOCOL_ID'],
            'IS_VISIBLE': row['VISIBILITY'],
            'TOKEN_SYMBOL': symbol,
            'ICON_URL': row['ICON'],
            'DESCRIPTION': row['DESCRIPTION'],
            'WEBSITE_URL': row['WEBSITE_URL'],
            'GITHUB_URL': row['GITHUB_URL'],
            'X_HANDLE': row['X_HANDLE'],
            'DISCORD_HANDLE': row['DISCORD_HANDLE'],
            'DEVELOPER_ORG': row['DEVELOPER_NAME'],
            'DEVELOPER_CONTACT_EMAIL': row['DEVELOPER_EMAIL'],
            'DEVELOPER_CONTACT_X': row['DEVELOPER_X_HANDLE'],
            'LAST_UPDATED_BY': row['LAST_UPDATED_BY'],
            'SOURCE_SYSTEM': 'legacy_seed',
            'METADATA_JSON': json.dumps(metadata) if metadata else ''
        }

        enhanced_rows.append(enhanced_row)

    # Write enhanced file
    print(f"Writing enhanced file: {output_path}")

    fieldnames = [
        'PROTOCOL_ID', 'PROTOCOL_NAME', 'PROTOCOL_NAME_CLEAN', 'ALIASES',
        'PROTOCOL_TYPE', 'CATEGORY_CODE', 'SUB_CATEGORY_CODE',
        'COINGECKO_ID', 'ECOSYSTEM_ID', 'DEFILLAMA_PROTOCOL_ID',
        'IS_VISIBLE', 'TOKEN_SYMBOL', 'ICON_URL', 'DESCRIPTION',
        'WEBSITE_URL', 'GITHUB_URL', 'X_HANDLE', 'DISCORD_HANDLE',
        'DEVELOPER_ORG', 'DEVELOPER_CONTACT_EMAIL', 'DEVELOPER_CONTACT_X',
        'LAST_UPDATED_BY', 'SOURCE_SYSTEM', 'METADATA_JSON'
    ]

    with open(output_path, 'w', newline='', encoding='utf-8') as f:
        writer = csv.DictWriter(f, fieldnames=fieldnames)
        writer.writeheader()
        writer.writerows(enhanced_rows)

    print(f"✅ Enhanced {len(enhanced_rows)} rows")

    # Print sample statistics
    protocol_types = {}
    for row in enhanced_rows:
        pt = row['PROTOCOL_TYPE']
        protocol_types[pt] = protocol_types.get(pt, 0) + 1

    print("\nProtocol Type Distribution:")
    for pt, count in sorted(protocol_types.items(), key=lambda x: x[1], reverse=True):
        print(f"  {pt}: {count}")


def main():
    """Main execution."""
    repo_root = Path(__file__).parent.parent

    input_path = repo_root / "models/dimensions/applications/seeds/dim_applications_seed.csv"
    output_path = repo_root / "models/dimensions/applications/seeds/protocols_seed.csv"

    if not input_path.exists():
        print(f"❌ Input file not found: {input_path}")
        return

    enhance_seed_file(input_path, output_path)

    print("\n✅ Seed enhancement complete!")
    print(f"   Input:  {input_path.name}")
    print(f"   Output: {output_path.name}")


if __name__ == "__main__":
    main()
