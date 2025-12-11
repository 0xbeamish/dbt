CREATE OR REPLACE FUNCTION decode_aave_config(config_str VARCHAR, version VARCHAR)
RETURNS OBJECT
LANGUAGE PYTHON
RUNTIME_VERSION = '3.9'
HANDLER = 'decode_full_config'
AS $$
def decode_full_config(config_str, version):
    if config_str is None:
        return None
    
    try:
        # Convert string to Python int (unlimited precision)
        config_int = int(config_str)
        
        if version.lower() == 'v2':
            # V2 bitmap structure (simpler, no protocol fees)
            result = {
                'ltv_percent': round((config_int & 0xFFFF) / 100.0, 2),  # bits 0-15
                'liquidation_threshold_percent': round(((config_int >> 16) & 0xFFFF) / 100.0, 2),  # bits 16-31
                'liquidation_bonus_percent': round(((config_int >> 32) & 0xFFFF) / 100.0, 2),  # bits 32-47
                'decimals': (config_int >> 48) & 0xFF,  # bits 48-55
                'reserve_factor_percent': round(((config_int >> 64) & 0xFFFF) / 100.0, 2),  # bits 64-79
                
                # V2-specific boolean flags
                'active': bool((config_int >> 56) & 1),
                'frozen': bool((config_int >> 57) & 1),
                'borrowing_enabled': bool((config_int >> 58) & 1),
                'stable_rate_borrowing_enabled': bool((config_int >> 59) & 1),
                
                # V2 doesn't have these features - set to defaults
                'protocol_fee_decimal': None,  # V2 has no protocol fees
                'borrow_cap': None,  # V2 has no caps
                'supply_cap': None,  # V2 has no caps
                'debt_ceiling': None,  # V2 has no isolation mode
                'paused': None,
                'borrowable_in_isolation': None,
                'siloed_borrowing': None,
                'flashloanable': None,  # V2 supports flash loans
                
                # Computed fields for compatibility
                'liquidation_bonus_decimal': round(((config_int >> 32) & 0xFFFF) / 10000.0, 5),
                'version': 'v2'
            }
            
        elif version.lower() == 'v3':
            # V3 bitmap structure (full feature set)
            result = {
                'ltv_percent': round((config_int & 0xFFFF) / 100.0, 2),  # bits 0-15
                'liquidation_threshold_percent': round(((config_int >> 16) & 0xFFFF) / 100.0, 2),  # bits 16-31
                'liquidation_bonus_percent': round(((config_int >> 32) & 0xFFFF) / 100.0, 2),  # bits 32-47
                'decimals': (config_int >> 48) & 0xFF,  # bits 48-55
                'reserve_factor_percent': round(((config_int >> 64) & 0xFFFF) / 100.0, 2),  # bits 64-79
                'borrow_cap': int((config_int >> 80) & ((1 << 36) - 1)),  # bits 80-115
                'supply_cap': int((config_int >> 116) & ((1 << 36) - 1)),  # bits 116-151
                'protocol_fee_decimal': round(((config_int >> 152) & 0xFFFF) / 100000.0, 5),  # bits 152-167
                'debt_ceiling': int((config_int >> 212) & ((1 << 40) - 1)),  # bits 212-251
                
                # V3 boolean flags
                'active': bool((config_int >> 56) & 1),
                'frozen': bool((config_int >> 57) & 1),
                'borrowing_enabled': bool((config_int >> 58) & 1),
                'stable_rate_borrowing_enabled': bool((config_int >> 59) & 1),  # DEPRECATED in V3
                'paused': bool((config_int >> 60) & 1),
                'borrowable_in_isolation': bool((config_int >> 61) & 1),
                'siloed_borrowing': bool((config_int >> 62) & 1),
                'flashloanable': bool((config_int >> 63) & 1),
                
                # Computed fields
                'liquidation_bonus_decimal': round(((config_int >> 32) & 0xFFFF) / 10000.0, 5),
                'version': 'v3'
            }
            
        else:
            # Unknown version
            return {'error': f'Unknown version: {version}. Use "v2" or "v3"'}
        
        return result
        
    except (ValueError, TypeError) as e:
        return {'error': str(e)}
$$;