# Adding a New Stablecoin to the Backend

This guide documents the steps to add a new stablecoin to the backend services after adding it to the dbt pipeline.

## Prerequisites

- Stablecoin already added to the dbt pipeline (see `add_new_stablecoin_to_existing_chain.md`)
- Access to the gokustats-back-end repository
- Access to the artemis-data-svc repository

---

## Step 1: Create the Catalog Adapter

Check if an adapter file already exists for the stablecoin:

**Directory**: `gokustats-back-end/artemis/catalog/adapters/`

If the file `{stablecoin_symbol}.py` does not exist, create it following this pattern:

```python
from ..base_asset import BaseAsset


class {STABLECOIN_SYMBOL}(
    BaseAsset,
):
    def __init__(self):
        super().__init__("{stablecoin_symbol}", None, "{stablecoin_symbol}", 1, None, None, None)
```

**Example** (jupUSD):
```python
from ..base_asset import BaseAsset


class JUPUSD(
    BaseAsset,
):
    def __init__(self):
        super().__init__("jupusd", None, "jupusd", 1, None, None, None)
```

---

## Step 2: Add Symbol to StablecoinSymbols Class

Check if the stablecoin symbol exists in the `StablecoinSymbols` class:

**File**: `gokustats-back-end/artemis/core/stablecoins/utils.py`

If the symbol is not present, add it to the `StablecoinSymbols` enum class:

```python
class StablecoinSymbols(ExtendedEnum):
    __query_param__ = "symbols"
    # ... existing symbols ...
    JUPUSD = "jupusd"  # Add new symbol here (alphabetically or at end)
    # ... rest of symbols ...
```

> **Note**: The symbol value should be lowercase.

---

## Step 3: Update Pegged Currency (Non-USD Stablecoins Only)

**Skip this step if the stablecoin is USD-denominated.**

If the stablecoin is pegged to a non-USD currency, update the `get_pegged_currency` method in **two files**:

### 3.1 Update gokustats-back-end

**File**: `gokustats-back-end/artemis/core/stablecoins/utils.py`

Add the symbol to the appropriate currency case in the `get_pegged_currency` method:

```python
@classmethod
def get_pegged_currency(cls, symbol):
    match symbol:
        # ... existing cases ...
        case StablecoinSymbols.CAUD.value:  # If currency already exists
            return "aud"
        # OR create new case if currency doesn't exist:
        # NEW_CURRENCY stablecoins
        case StablecoinSymbols.NEW_SYMBOL.value:
            return "new_currency_code"
```

### 3.2 Update artemis-data-svc

**File**: `artemis-data-svc/src/app/helpers/stablecoin_helpers.py`

Add the symbol to the `get_pegged_currency` method in the `StablecoinSymbols` class:

```python
@classmethod
def get_pegged_currency(cls, symbol: str) -> str:
    """Get the pegged currency for a stablecoin symbol"""
    # Add to existing currency condition:
    if symbol in ["existing_symbol", "new_symbol"]:
        return "currency_code"
    # OR create new condition:
    # NEW_CURRENCY stablecoins
    elif symbol == "new_symbol":
        return "new_currency_code"
```

---

## Currency Code Reference

| Currency | Code | Example Stablecoins |
|----------|------|---------------------|
| US Dollar | `usd` | USDC, USDT, DAI (default) |
| Euro | `eur` | EURC, cEUR, EURT, AEUR |
| Brazilian Real | `brl` | cREAL, BRLA, BRZ |
| Kenyan Shilling | `kes` | cKES |
| Indonesian Rupiah | `idr` | IDRT, IDRX |
| Turkish Lira | `try` | TRYB |
| Singapore Dollar | `sgd` | XSGD |
| Japanese Yen | `jpy` | GYEN, CJPY |
| Swiss Franc | `chf` | CCHF, VCHF |
| British Pound | `gbp` | CGBP, VGBP |
| Australian Dollar | `aud` | CAUD |
| Canadian Dollar | `cad` | CCAD |
| South African Rand | `zar` | CZAR, ZARP |
| Nigerian Naira | `ngn` | CNGN |
| Philippine Peso | `php` | PUSO |
| Ghanaian Cedi | `ghs` | CGHS |
| Mexican Peso | `mxn` | MXNE |

---

## Summary Checklist

- [ ] Created adapter file in `gokustats-back-end/artemis/catalog/adapters/{symbol}.py`
- [ ] Added symbol to `StablecoinSymbols` class in `gokustats-back-end/artemis/core/stablecoins/utils.py`
- [ ] (Non-USD only) Updated `get_pegged_currency` in `gokustats-back-end/artemis/core/stablecoins/utils.py`
- [ ] (Non-USD only) Updated `get_pegged_currency` in `artemis-data-svc/src/app/helpers/stablecoin_helpers.py`

