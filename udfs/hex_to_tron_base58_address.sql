-- Tron Address Conversion UDF
-- Converts Tron hex addresses (0x...) to base58 addresses (T...)
--
-- Usage:
--   SELECT hex_to_tron_base58_address('0xa614f803B6FD780986A42c78Ec9c7f77e6DeD13C')
--   Returns: 'TR7NHqjeKQxGTCi8q8ZY4pL8otSzgjLj6t'
--
-- This implements Tron's base58check encoding:
-- 1. Strip 0x prefix
-- 2. Add 0x41 Tron mainnet prefix
-- 3. Calculate double SHA256 checksum
-- 4. Append first 4 bytes of checksum
-- 5. Base58 encode

CREATE OR REPLACE FUNCTION hex_to_tron_base58_address(hex_address VARCHAR)
RETURNS VARCHAR
LANGUAGE PYTHON
RUNTIME_VERSION = '3.9'
HANDLER = 'convert'
AS $$
import hashlib

def convert(hex_address):
    """Convert Tron hex address to base58 address"""

    def base58_encode(data):
        """Manual base58 encoding implementation"""
        alphabet = '123456789ABCDEFGHJKLMNPQRSTUVWXYZabcdefghijkmnopqrstuvwxyz'
        num = int.from_bytes(data, 'big')
        if num == 0:
            return alphabet[0]
        result = ''
        while num > 0:
            num, remainder = divmod(num, 58)
            result = alphabet[remainder] + result
        for byte in data:
            if byte == 0:
                result = alphabet[0] + result
            else:
                break
        return result

    if hex_address is None:
        return None
    if hex_address.lower() in ['native_token', 'native']:
        return 'native'
    if hex_address.startswith('0x') or hex_address.startswith('0X'):
        hex_address = hex_address[2:]
    address_with_prefix = '41' + hex_address.lower()
    try:
        address_bytes = bytes.fromhex(address_with_prefix)
    except ValueError:
        return None
    hash1 = hashlib.sha256(address_bytes).digest()
    hash2 = hashlib.sha256(hash1).digest()
    checksum = hash2[:4]
    address_with_checksum = address_bytes + checksum
    return base58_encode(address_with_checksum)
$$;

-- Test cases
-- SELECT hex_to_tron_base58_address('0xa614f803B6FD780986A42c78Ec9c7f77e6DeD13C');
-- SELECT hex_to_tron_base58_address('0xE91A7411e56Ce79E83570570f49B9FC35B7727c5');
-- SELECT hex_to_tron_base58_address('native_token');
