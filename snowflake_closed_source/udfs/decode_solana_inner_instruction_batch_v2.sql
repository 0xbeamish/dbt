-- Optimized batch variant of the Solana decoder UDF with LRU-cached IDL parsing
-- https://docs.snowflake.com/en/developer-guide/udf/python/udf-python-batch#dataframe-encoding
CREATE OR REPLACE FUNCTION PC_DBT_DB.PROD.DECODE_SOLANA_INNER_INSTRUCTION_BATCH_V2("IDL" VARCHAR, "INSTRUCTION_DATA" VARCHAR)
RETURNS VARCHAR
LANGUAGE PYTHON
RUNTIME_VERSION = '3.11'
ARTIFACT_REPOSITORY=snowflake.snowpark.pypi_shared_repository
PACKAGES = ('anchorpy', 'solders', 'base58', 'pandas')
HANDLER = 'main'
IMPORTS = ('@PC_DBT_DB.PROD.ARTEMISPYTHONWHEELS/decode_inner_instruction_batch_v2.py')
AS '
import pandas as pd
from _snowflake import vectorized

@vectorized(input=pd.DataFrame)
def main(df: pd.DataFrame):
    import decode_inner_instruction_batch_v2
    df[\'decoded_output\'] = df.apply(
        lambda x: decode_inner_instruction_batch_v2.decode_single(x[0], x[1]), axis=1
    )
    return df[\'decoded_output\']
';
