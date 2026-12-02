# Data

The raw dataset is not stored in this repository.

1. Download `online_retail_II.xlsx` from https://archive.ics.uci.edu/dataset/502/online+retail+ii
2. Place it in `data/raw/`
3. Do not rename or edit the file. Cleaning is done in SQL, with every exclusion logged.

**Licence:** CC BY 4.0. Cite: Chen, D. (2012). Online Retail II [Dataset]. UCI Machine Learning Repository. https://doi.org/10.24432/C5CG6D

**Verified column names:** `Invoice`, `StockCode`, `Description`, `Quantity`, `InvoiceDate`, `Price`, `Customer ID`, `Country`. These differ from the UCI documentation, which uses `InvoiceNo`, `UnitPrice` and `CustomerID`. The workbook has two sheets, which must both be loaded to cover the full period.