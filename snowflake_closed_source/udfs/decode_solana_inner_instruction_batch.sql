-- Batch variant of the Solana decoder UDF that is a vectorized option
-- https://docs.snowflake.com/en/developer-guide/udf/python/udf-python-batch#dataframe-encoding
CREATE OR REPLACE FUNCTION PC_DBT_DB.PROD.DECODE_SOLANA_INNER_INSTRUCTION_BATCH("IDL" VARCHAR, "INSTRUCTION_DATA" VARCHAR)
RETURNS VARCHAR
LANGUAGE PYTHON
RUNTIME_VERSION = '3.11'
ARTIFACT_REPOSITORY=snowflake.snowpark.pypi_shared_repository
PACKAGES = ('snowflake-snowpark-python','snowflake-sqlalchemy','rich','httpx','idna','toolz','toml','attrs', 'anchorpy', 'solders', 'base58', 'pandas')
HANDLER = 'main'
IMPORTS = ('@PC_DBT_DB.PROD.ARTEMISPYTHONWHEELS/decode_inner_instruction.py')
AS '
import pandas as pd
from _snowflake import vectorized

@vectorized(input=pd.DataFrame)
def main(df: pd.DataFrame):
    import decode_inner_instruction
    df[\'decoded_output\'] = df.apply(lambda x: decode_inner_instruction.main(x[0], x[1]), axis=1)
    return df[\'decoded_output\']
';
