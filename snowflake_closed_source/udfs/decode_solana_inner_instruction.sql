CREATE OR REPLACE FUNCTION PC_DBT_DB.PROD.DECODE_SOLANA_INNER_INSTRUCTION("IDL" VARCHAR, "INSTRUCTION_DATA" VARCHAR)
RETURNS VARCHAR
LANGUAGE PYTHON
RUNTIME_VERSION = '3.9'
PACKAGES = ('snowflake-snowpark-python','snowflake-sqlalchemy','rich','httpx','idna','toolz','toml','attrs')
HANDLER = 'main'
IMPORTS = ('@PC_DBT_DB.PROD.ARTEMISPYTHONWHEELS/wheel_loader.py','@PC_DBT_DB.PROD.ARTEMISPYTHONWHEELS/decode_inner_instruction.py','@PC_DBT_DB.PROD.ARTEMISPYTHONWHEELS/anchorpy_core_wheel.whl','@PC_DBT_DB.PROD.ARTEMISPYTHONWHEELS/base58_wheel.whl','@PC_DBT_DB.PROD.ARTEMISPYTHONWHEELS/anchorpy_wheel.whl','@PC_DBT_DB.PROD.ARTEMISPYTHONWHEELS/solders_wheel.whl','@PC_DBT_DB.PROD.ARTEMISPYTHONWHEELS/solana_wheel.whl','@PC_DBT_DB.PROD.ARTEMISPYTHONWHEELS/construct_wheel.whl','@PC_DBT_DB.PROD.ARTEMISPYTHONWHEELS/borsh_construct_wheel.whl','@PC_DBT_DB.PROD.ARTEMISPYTHONWHEELS/sumtypes_wheel.whl','@PC_DBT_DB.PROD.ARTEMISPYTHONWHEELS/pyheck_wheel.whl','@PC_DBT_DB.PROD.ARTEMISPYTHONWHEELS/based58_wheel.whl')
AS '
import wheel_loader
wheel_loader.add_wheels()
def main(idl, instruction_data):
    import decode_inner_instruction
    return decode_inner_instruction.main(idl, instruction_data)
';