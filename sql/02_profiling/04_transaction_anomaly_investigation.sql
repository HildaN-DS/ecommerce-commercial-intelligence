USE [EcommerceAnalytics];
GO

-- Task 2.6: Transaction Anomaly Investigation
-- Question 1: Comprehensive transaction classification
-- Read-only profiling of raw source records.
;WITH classified_transactions AS
(
    SELECT
        CASE
            WHEN UNICODE(LEFT(invoice, 1)) = 67
            THEN 1
            ELSE 0
        END AS has_cancellation_prefix,
        invoice,
        stock_code,
        customer_id,
        quantity,
        unit_price,
        CAST(quantity AS DECIMAL(19, 0))
            * CAST(unit_price AS DECIMAL(12, 4)) AS signed_line_amount
    FROM raw.retail_transactions
),
transaction_categories AS
(
    SELECT
        CASE
            WHEN unit_price < 0
                THEN N'Negative-price transaction'

            WHEN quantity > 0 AND unit_price = 0
                THEN N'Zero-price positive quantity'

            WHEN quantity < 0 AND unit_price = 0
                THEN N'Zero-price negative quantity'

            WHEN has_cancellation_prefix = 1
             AND quantity > 0
             AND unit_price > 0
                THEN N'Positive-quantity cancellation'

            WHEN has_cancellation_prefix = 0
             AND quantity < 0
             AND unit_price > 0
                THEN N'Negative-quantity non-cancellation'

            WHEN has_cancellation_prefix = 0
             AND quantity > 0
             AND unit_price > 0
                THEN N'Potential sale'

            WHEN has_cancellation_prefix = 1
             AND quantity < 0
             AND unit_price > 0
                THEN N'Potential cancellation'

            ELSE N'Other'
        END AS transaction_category,
        invoice,
        stock_code,
        customer_id,
        quantity,
        signed_line_amount
    FROM classified_transactions
),
category_totals AS
(
    SELECT
        transaction_category,
        COUNT_BIG(*) AS transaction_lines,
        COUNT(DISTINCT CONVERT(VARBINARY(40), invoice))
            AS distinct_invoices,
        COUNT(DISTINCT customer_id) AS distinct_known_customers,
        COUNT(DISTINCT CONVERT(VARBINARY(40), stock_code))
            AS distinct_stock_codes,
        SUM(CAST(quantity AS BIGINT)) AS total_signed_quantity,
        SUM(signed_line_amount) AS signed_line_amount
    FROM transaction_categories
    GROUP BY transaction_category
),
category_results AS
(
    SELECT
        transaction_category,
        transaction_lines,
        distinct_invoices,
        distinct_known_customers,
        distinct_stock_codes,
        total_signed_quantity,
        signed_line_amount,
        CAST(
            100.0 * transaction_lines
            / NULLIF(SUM(transaction_lines) OVER (), 0)
            AS DECIMAL(10, 2)
        ) AS percentage_of_transaction_lines,
        CASE transaction_category
            WHEN N'Potential sale' THEN 1
            WHEN N'Potential cancellation' THEN 2
            WHEN N'Zero-price positive quantity' THEN 3
            WHEN N'Zero-price negative quantity' THEN 4
            WHEN N'Negative-price transaction' THEN 5
            WHEN N'Positive-quantity cancellation' THEN 6
            WHEN N'Negative-quantity non-cancellation' THEN 7
            ELSE 8
        END AS sort_order
    FROM category_totals
),
overall_total AS
(
    SELECT
        COUNT_BIG(*) AS transaction_lines,
        COUNT(DISTINCT CONVERT(VARBINARY(40), invoice))
            AS distinct_invoices,
        COUNT(DISTINCT customer_id) AS distinct_known_customers,
        COUNT(DISTINCT CONVERT(VARBINARY(40), stock_code))
            AS distinct_stock_codes,
        SUM(CAST(quantity AS BIGINT)) AS total_signed_quantity,
        SUM(signed_line_amount) AS signed_line_amount
    FROM transaction_categories
)
SELECT
    transaction_category,
    transaction_lines,
    distinct_invoices,
    distinct_known_customers,
    distinct_stock_codes,
    total_signed_quantity,
    signed_line_amount,
    percentage_of_transaction_lines
FROM
(
    SELECT
        transaction_category,
        transaction_lines,
        distinct_invoices,
        distinct_known_customers,
        distinct_stock_codes,
        total_signed_quantity,
        signed_line_amount,
        percentage_of_transaction_lines,
        sort_order
    FROM category_results

    UNION ALL

    SELECT
        N'TOTAL',
        transaction_lines,
        distinct_invoices,
        distinct_known_customers,
        distinct_stock_codes,
        total_signed_quantity,
        signed_line_amount,
        CAST(100.00 AS DECIMAL(10, 2)),
        99 AS sort_order
    FROM overall_total
) AS final_results
ORDER BY sort_order;
GO

-- ============================================================================
-- Question 2A: Inspect individual anomaly records
-- ============================================================================
SELECT
    raw_transaction_id,
    invoice,
    stock_code,
    description,
    quantity,
    invoice_date,
    unit_price,
    customer_id,
    country,
    CAST(quantity AS DECIMAL(19, 0))
        * CAST(unit_price AS DECIMAL(12, 4)) AS signed_line_amount,
    CASE
        WHEN unit_price < 0
            THEN N'Negative unit price'

        WHEN UNICODE(LEFT(invoice, 1)) = 67
         AND quantity > 0
            THEN N'Positive quantity with cancellation prefix'

        WHEN COALESCE(UNICODE(LEFT(invoice, 1)), -1) <> 67
         AND quantity < 0
         AND unit_price <> 0
            THEN N'Negative quantity without cancellation prefix, non-zero price'

        WHEN quantity = 0
            THEN N'Zero quantity'
    END AS anomaly_category,
    source_sheet,
    source_row_num
FROM raw.retail_transactions
WHERE unit_price < 0
   OR (
        UNICODE(LEFT(invoice, 1)) = 67
        AND quantity > 0
   )
   OR (
        COALESCE(UNICODE(LEFT(invoice, 1)), -1) <> 67
        AND quantity < 0
        AND unit_price <> 0
   )
   OR quantity = 0
ORDER BY raw_transaction_id;
GO

-- ============================================================================
-- Question 2B: Zero-price activity by stock code
-- ============================================================================
;WITH zero_price_by_stock_code AS
(
    SELECT
        CONVERT(VARBINARY(40), stock_code) AS stock_code_key,
        MAX(CONVERT(NVARCHAR(20), stock_code)) AS stock_code,
        COUNT_BIG(*) AS zero_price_transaction_lines,

        COUNT_BIG(
            CASE WHEN quantity > 0 THEN 1 END
        ) AS positive_quantity_lines,

        COUNT_BIG(
            CASE WHEN quantity < 0 THEN 1 END
        ) AS negative_quantity_lines,

        COUNT_BIG(
            CASE WHEN quantity = 0 THEN 1 END
        ) AS zero_quantity_lines,

        COUNT(DISTINCT CONVERT(VARBINARY(200), description))
            AS distinct_non_null_descriptions,

        COUNT_BIG(
            CASE WHEN description IS NULL THEN 1 END
        ) AS missing_description_lines,

        COUNT_BIG(
            CASE WHEN customer_id IS NOT NULL THEN 1 END
        ) AS known_customer_lines,

        COUNT_BIG(
            CASE WHEN customer_id IS NULL THEN 1 END
        ) AS unknown_customer_lines
    FROM raw.retail_transactions
    WHERE unit_price = 0
    GROUP BY CONVERT(VARBINARY(40), stock_code)
)
SELECT TOP (20)
    stock_code,
    zero_price_transaction_lines,
    positive_quantity_lines,
    negative_quantity_lines,
    zero_quantity_lines,
    distinct_non_null_descriptions,
    missing_description_lines,
    known_customer_lines,
    unknown_customer_lines,
    CAST(
        100.0 * known_customer_lines
        / NULLIF(zero_price_transaction_lines, 0)
        AS DECIMAL(10, 2)
    ) AS customer_identification_coverage_pct
FROM zero_price_by_stock_code
ORDER BY
    zero_price_transaction_lines DESC,
    stock_code_key;
GO

-- ============================================================================
-- Question 3: Statistical outlier detection using IQR
-- Potential sales only: non-cancellation, positive quantity and price.
-- ============================================================================
;WITH potential_sales AS
(
    SELECT
        raw_transaction_id,
        CONVERT(VARBINARY(40), stock_code) AS stock_code_key,
        quantity,
        unit_price,
        CAST(quantity AS DECIMAL(19, 0))
            * CAST(unit_price AS DECIMAL(12, 4)) AS signed_line_amount
    FROM raw.retail_transactions
    WHERE COALESCE(UNICODE(LEFT(invoice, 1)), -1) <> 67
      AND quantity > 0
      AND unit_price > 0
),
percentile_values AS
(
    SELECT
        *,
        CAST(
            PERCENTILE_CONT(0.25)
            WITHIN GROUP (ORDER BY quantity) OVER ()
            AS DECIMAL(18, 4)
        ) AS quantity_q1,
        CAST(
            PERCENTILE_CONT(0.50)
            WITHIN GROUP (ORDER BY quantity) OVER ()
            AS DECIMAL(18, 4)
        ) AS quantity_median,
        CAST(
            PERCENTILE_CONT(0.75)
            WITHIN GROUP (ORDER BY quantity) OVER ()
            AS DECIMAL(18, 4)
        ) AS quantity_q3,
        CAST(
            PERCENTILE_CONT(0.25)
            WITHIN GROUP (ORDER BY unit_price) OVER ()
            AS DECIMAL(18, 4)
        ) AS price_q1,
        CAST(
            PERCENTILE_CONT(0.50)
            WITHIN GROUP (ORDER BY unit_price) OVER ()
            AS DECIMAL(18, 4)
        ) AS price_median,
        CAST(
            PERCENTILE_CONT(0.75)
            WITHIN GROUP (ORDER BY unit_price) OVER ()
            AS DECIMAL(18, 4)
        ) AS price_q3
    FROM potential_sales
),
overall_statistics AS
(
    SELECT
        MIN(quantity_q1) AS quantity_q1,
        MIN(quantity_median) AS quantity_median,
        MIN(quantity_q3) AS quantity_q3,
        MIN(price_q1) AS price_q1,
        MIN(price_median) AS price_median,
        MIN(price_q3) AS price_q3
    FROM percentile_values
),
iqr_boundaries AS
(
    SELECT
        *,
        quantity_q3 - quantity_q1 AS quantity_iqr,
        price_q3 - price_q1 AS price_iqr,
        quantity_q1
            - CAST(1.5 AS DECIMAL(2, 1))
              * (quantity_q3 - quantity_q1) AS quantity_lower_boundary,
        quantity_q3
            + CAST(1.5 AS DECIMAL(2, 1))
              * (quantity_q3 - quantity_q1) AS quantity_upper_boundary,
        price_q1
            - CAST(1.5 AS DECIMAL(2, 1))
              * (price_q3 - price_q1) AS price_lower_boundary,
        price_q3
            + CAST(1.5 AS DECIMAL(2, 1))
              * (price_q3 - price_q1) AS price_upper_boundary
    FROM overall_statistics
),
classified_sales AS
(
    SELECT
        ps.raw_transaction_id,
        ps.stock_code_key,
        ps.quantity,
        ps.unit_price,
        ps.signed_line_amount,
        CASE
            WHEN ps.quantity < b.quantity_lower_boundary
              OR ps.quantity > b.quantity_upper_boundary
            THEN 1 ELSE 0
        END AS quantity_is_outlier,
        CASE
            WHEN ps.unit_price < b.price_lower_boundary
              OR ps.unit_price > b.price_upper_boundary
            THEN 1 ELSE 0
        END AS price_is_outlier
    FROM percentile_values AS ps
    CROSS JOIN iqr_boundaries AS b
),
categorized_sales AS
(
    SELECT
        *,
        CASE
            WHEN quantity_is_outlier = 1 AND price_is_outlier = 1
                THEN N'Both quantity and price outliers'
            WHEN quantity_is_outlier = 1
                THEN N'Quantity outlier only'
            WHEN price_is_outlier = 1
                THEN N'Price outlier only'
            ELSE N'Neither quantity nor price outlier'
        END AS outlier_category
    FROM classified_sales
),
category_names AS
(
    SELECT category, sort_order
    FROM (VALUES
        (N'Neither quantity nor price outlier', 1),
        (N'Quantity outlier only', 2),
        (N'Price outlier only', 3),
        (N'Both quantity and price outliers', 4)
    ) AS categories(category, sort_order)
),
category_totals AS
(
    SELECT
        outlier_category,
        COUNT_BIG(*) AS transaction_lines,
        COUNT(DISTINCT stock_code_key) AS distinct_stock_codes,
        SUM(signed_line_amount) AS signed_line_amount
    FROM categorized_sales
    GROUP BY outlier_category
),
potential_sales_total AS
(
    SELECT COUNT_BIG(*) AS total_potential_sales_lines
    FROM potential_sales
)
SELECT
    categories.category AS outlier_category,
    COALESCE(totals.transaction_lines, 0) AS transaction_lines,
    CAST(
        100.0 * COALESCE(totals.transaction_lines, 0)
        / NULLIF(total.total_potential_sales_lines, 0)
        AS DECIMAL(10, 2)
    ) AS percentage_of_potential_sales_lines,
    COALESCE(totals.distinct_stock_codes, 0) AS distinct_stock_codes,
    COALESCE(
        totals.signed_line_amount,
        CAST(0 AS DECIMAL(38, 4))
    ) AS signed_line_amount,

    boundaries.quantity_q1,
    boundaries.quantity_median,
    boundaries.quantity_q3,
    boundaries.quantity_iqr,
    boundaries.quantity_lower_boundary,
    boundaries.quantity_upper_boundary,

    boundaries.price_q1,
    boundaries.price_median,
    boundaries.price_q3,
    boundaries.price_iqr,
    boundaries.price_lower_boundary,
    boundaries.price_upper_boundary
FROM category_names AS categories
LEFT JOIN category_totals AS totals
    ON totals.outlier_category = categories.category
CROSS JOIN iqr_boundaries AS boundaries
CROSS JOIN potential_sales_total AS total
ORDER BY categories.sort_order;
GO

-- ============================================================================
-- Question 4: Candidate non-merchandise stock code investigation
-- Format is a screening criterion only; descriptions require interpretation.
-- Match Task 2.4D: append allowed sentinels to detect trailing spaces.
-- ============================================================================
;WITH stock_code_rows AS
(
    SELECT
        CONVERT(NVARCHAR(20), stock_code) AS stock_code,
        CONVERT(VARBINARY(40), stock_code) AS stock_code_key,
        description,
        CONVERT(VARBINARY(200), description) AS description_key,
        invoice,
        quantity,
        unit_price,
        customer_id,
        CASE
            WHEN UNICODE(LEFT(invoice, 1)) = 67
            THEN 1 ELSE 0
        END AS is_cancellation
    FROM raw.retail_transactions
),
classified_stock_codes AS
(
    SELECT
        *,
        CASE
            WHEN DATALENGTH(stock_code) = 0
              OR PATINDEX(
                    N'%[^0-9A-Za-z]%',
                    (stock_code + N'0') COLLATE Latin1_General_100_BIN2
                 ) > 0
                THEN N'Other format'
            WHEN PATINDEX(
                    N'%[^0-9]%',
                    (stock_code + N'0') COLLATE Latin1_General_100_BIN2
                 ) = 0
                THEN N'Numeric only'
            WHEN PATINDEX(
                    N'%[0-9]%',
                    stock_code COLLATE Latin1_General_100_BIN2
                 ) > 0
              AND PATINDEX(
                    N'%[A-Za-z]%',
                    stock_code COLLATE Latin1_General_100_BIN2
                 ) > 0
                THEN N'Alphanumeric'
            WHEN PATINDEX(
                    N'%[^A-Za-z]%',
                    (stock_code + N'A') COLLATE Latin1_General_100_BIN2
                 ) = 0
                THEN N'Alphabetic only'
            ELSE N'Other format'
        END AS stock_code_format
    FROM stock_code_rows
),
selected_rows AS
(
    SELECT *
    FROM classified_stock_codes
    WHERE stock_code_format IN (N'Alphabetic only', N'Other format')
),
stock_code_profiles AS
(
    SELECT
        stock_code_key,
        MAX(stock_code) AS stock_code,
        COUNT(DISTINCT description_key) AS distinct_descriptions,
        MIN(description COLLATE Latin1_General_100_BIN2)
            AS representative_non_null_description,
        COUNT_BIG(*) AS transaction_lines,

        COUNT_BIG(
            CASE WHEN unit_price > 0 THEN 1 END
        ) AS positive_price_lines,

        COUNT_BIG(
            CASE WHEN unit_price = 0 THEN 1 END
        ) AS zero_price_lines,

        COUNT_BIG(
            CASE WHEN unit_price < 0 THEN 1 END
        ) AS negative_price_lines,

        COUNT_BIG(
            CASE WHEN is_cancellation = 1 THEN 1 END
        ) AS cancellation_prefixed_lines,

        COUNT(DISTINCT customer_id) AS distinct_known_customers,

        SUM(
            CASE
                WHEN is_cancellation = 0
                THEN CAST(quantity AS DECIMAL(19, 0))
                    * CAST(unit_price AS DECIMAL(12, 4))
                ELSE CAST(0 AS DECIMAL(19, 4))
            END
        ) AS non_cancellation_signed_line_amount,

        SUM(
            CASE
                WHEN is_cancellation = 1
                THEN CAST(quantity AS DECIMAL(19, 0))
                    * CAST(unit_price AS DECIMAL(12, 4))
                ELSE CAST(0 AS DECIMAL(19, 4))
            END
        ) AS cancellation_signed_line_amount,
        SUM(
            CAST(quantity AS DECIMAL(19, 0))
            * CAST(unit_price AS DECIMAL(12, 4))
        ) AS combined_signed_line_amount
    FROM selected_rows
    GROUP BY stock_code_key
)
SELECT
    stock_code,
    distinct_descriptions,
    representative_non_null_description,
    transaction_lines,
    positive_price_lines,
    zero_price_lines,
    negative_price_lines,
    cancellation_prefixed_lines,
    distinct_known_customers,
    non_cancellation_signed_line_amount,
    cancellation_signed_line_amount,
    combined_signed_line_amount
FROM stock_code_profiles
ORDER BY
    stock_code_key;
GO