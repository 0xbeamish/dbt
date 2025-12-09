create or replace function PC_DBT_DB.PROD.HEX_TO_INT(hex varchar)
returns varchar
language python runtime_version = '3.9'
handler = 'hex_to_int'
as
    $$
def hex_to_int(hex) -> str:
    """
    Converts hex (of any size) to int (as a string). Snowflake and java script can only handle up to 64-bit (38 digits of precision)
    hex_to_int('200000000000000000000000000000211');
    >> 680564733841876926926749214863536423441
    hex_to_int('0x200000000000000000000000000000211');
    >> 680564733841876926926749214863536423441
    hex_to_int(NULL);
    >> NULL
    """
    try:
        return str(int(hex, 16)) if hex and hex != "0x" else None
    except:
        return None
$$
;

create or replace function PC_DBT_DB.PROD.HEX_TO_INT_WITH_ENCODING(encoding varchar, hex varchar)
returns varchar
language python runtime_version = '3.9'
handler = 'hex_to_int_with_encoding'
as
    $$
def hex_to_int_with_encoding(encoding, hex) -> str:
    """
    Converts hex (of any size) to int (as a string). Snowflake and java script can only handle up to 64-bit (38 digits of precision)
    hex_to_int('hex', '200000000000000000000000000000211');
    >> 680564733841876926926749214863536423441
    hex_to_int('hex', '0x200000000000000000000000000000211');
    >> 680564733841876926926749214863536423441
    hex_to_int('hex', NULL);
    >> NULL
    hex_to_int('s2c', 'ffffffffffffffffffffffffffffffffffffffffffffffffffffffffe5b83acf');
    >> -440911153
    """
    try:
        if not hex:
            return None
        if encoding.lower() == 's2c':
            if hex[0:2].lower() != '0x':
                hex = f'0x{hex}'

            bits = len(hex[2:]) * 4
            value = int(hex, 0)
            if value & (1 << (bits - 1)):
                value -= 1 << bits
            return str(value)
        else:
            return str(int(hex, 16))
    except:
        return None
$$
;

CREATE OR REPLACE FUNCTION PC_DBT_DB.PROD.HEX_TO_SIGNED_INT(hex VARCHAR)
RETURNS VARCHAR
LANGUAGE PYTHON RUNTIME_VERSION = '3.9'
HANDLER = 'hex_to_signed_int'
AS
$$
def hex_to_signed_int(hex) -> str:
    """
    Converts hex to signed integer using two's complement for 256-bit values.
    Handles Ethereum's signed integer representation.
    """
    try:
        if not hex or hex == "0x":
            return None
            
        # Convert hex to unsigned integer
        unsigned_val = int(hex, 16)
        
        # Check if this is a negative number (first bit = 1)
        # For 256-bit integers, check if >= 2^255
        if unsigned_val >= 2**255:
            # Convert from unsigned to signed using two's complement
            signed_val = unsigned_val - 2**256
            return str(signed_val)
        else:
            return str(unsigned_val)
    except:
        return None
$$;