USE [EcommerceAnalytics];
GO

-- ============================================================================
-- Project: E-commerce Commercial Intelligence
-- Task 2.7: Invoice and Customer Integrity Validation
-- Source: raw.retail_transactions
-- No permanent data or schema changes; local temporary tables and indexes only.
-- ============================================================================


-- ============================================================================
-- Question 1A: Invoice-level integrity summary
-- ============================================================================
;WITH invoice_profile AS
(
    SELECT
        CONVERT(VARBINARY(40), invoice) AS invoice_key,
        MAX(invoice) AS invoice,
        COUNT_BIG(*) AS transaction_lines,
        COUNT(DISTINCT invoice_date) AS distinct_invoice_timestamps,
        COUNT(DISTINCT CONVERT(DATE, invoice_date))
            AS distinct_invoice_dates,
        MIN(invoice_date) AS earliest_timestamp,
        MAX(invoice_date) AS latest_timestamp,
        COUNT(DISTINCT customer_id) AS distinct_known_customers,
        COUNT(DISTINCT CONVERT(VARBINARY(100), country))
            AS distinct_countries,
        COUNT(DISTINCT CONVERT(VARBINARY(256), source_sheet))
            AS distinct_source_worksheets,
        SUM(
            CAST(quantity AS DECIMAL(19, 0))
            * CAST(unit_price AS DECIMAL(12, 4))
        ) AS signed_line_amount
    FROM raw.retail_transactions
    GROUP BY CONVERT(VARBINARY(40), invoice)
),
classified_invoices AS
(
    SELECT
        *,
        CASE
            WHEN distinct_invoice_dates > 1
                THEN N'Multiple transaction dates'
            WHEN distinct_invoice_timestamps > 1
                THEN N'Multiple timestamps, same date'
            WHEN distinct_invoice_timestamps = 1
                THEN N'Consistent invoice'
            ELSE N'Other'
        END AS invoice_integrity_category
    FROM invoice_profile
),
category_totals AS
(
    SELECT
        invoice_integrity_category,
        COUNT_BIG(*) AS invoice_count,
        SUM(transaction_lines) AS transaction_lines,
        SUM(signed_line_amount) AS signed_line_amount
    FROM classified_invoices
    GROUP BY invoice_integrity_category
)
SELECT
    invoice_integrity_category,
    invoice_count,
    transaction_lines,
    signed_line_amount,
    CAST(
        100.0 * invoice_count
        / NULLIF(SUM(invoice_count) OVER (), 0)
        AS DECIMAL(10, 2)
    ) AS percentage_of_invoices
FROM category_totals
ORDER BY
    CASE invoice_integrity_category
        WHEN N'Consistent invoice' THEN 1
        WHEN N'Multiple timestamps, same date' THEN 2
        WHEN N'Multiple transaction dates' THEN 3
        ELSE 4
    END;
GO


-- ============================================================================
-- Question 1B: Up to 20 invoices with multiple timestamps
-- Elapsed time is measured in seconds and hours between first and last line.
-- ============================================================================
;WITH invoice_profile AS
(
    SELECT
        CONVERT(VARBINARY(40), invoice) AS invoice_key,
        MAX(invoice) AS invoice,
        COUNT_BIG(*) AS transaction_lines,
        COUNT(DISTINCT invoice_date) AS distinct_invoice_timestamps,
        COUNT(DISTINCT CONVERT(DATE, invoice_date))
            AS distinct_invoice_dates,
        MIN(invoice_date) AS earliest_timestamp,
        MAX(invoice_date) AS latest_timestamp,
        COUNT(DISTINCT customer_id) AS distinct_known_customers,
        COUNT(DISTINCT CONVERT(VARBINARY(100), country))
            AS distinct_countries,
        COUNT(DISTINCT CONVERT(VARBINARY(256), source_sheet))
            AS distinct_source_worksheets,
        SUM(
            CAST(quantity AS DECIMAL(19, 0))
            * CAST(unit_price AS DECIMAL(12, 4))
        ) AS signed_line_amount
    FROM raw.retail_transactions
    GROUP BY CONVERT(VARBINARY(40), invoice)
)
SELECT TOP (20)
    invoice,
    transaction_lines,
    distinct_invoice_timestamps,
    distinct_invoice_dates,
    earliest_timestamp,
    latest_timestamp,
    DATEDIFF_BIG(SECOND, earliest_timestamp, latest_timestamp)
        AS elapsed_seconds,
    CAST(
        DATEDIFF_BIG(SECOND, earliest_timestamp, latest_timestamp)
        / 3600.0
        AS DECIMAL(18, 2)
    ) AS elapsed_hours,
    distinct_known_customers,
    distinct_countries,
    distinct_source_worksheets,
    signed_line_amount
FROM invoice_profile
WHERE distinct_invoice_timestamps > 1
ORDER BY
    elapsed_seconds DESC,
    invoice_key;
GO


-- ============================================================================
-- Question 2A: Customer-to-invoice relationship summary
-- ============================================================================
;WITH customer_master AS
(
    SELECT DISTINCT customer_id
    FROM raw.retail_transactions
    WHERE customer_id IS NOT NULL
),
invoice_master AS
(
    SELECT
        CONVERT(VARBINARY(40), invoice) AS invoice_key,
        CASE
            WHEN COUNT(DISTINCT customer_id) = 1
                THEN MAX(customer_id)
            ELSE NULL
        END AS customer_id,
        COUNT(DISTINCT customer_id) AS distinct_known_customers,
        MAX(
            CASE
                WHEN LEFT(
                    invoice COLLATE Latin1_General_100_BIN2,
                    1
                ) = N'C'
                THEN 1 ELSE 0
            END
        ) AS has_cancellation_prefix,
        MAX(
            CASE
                WHEN LEFT(
                    invoice COLLATE Latin1_General_100_BIN2,
                    1
                ) <> N'C'
                THEN 1 ELSE 0
            END
        ) AS has_non_cancellation_prefix
    FROM raw.retail_transactions
    GROUP BY CONVERT(VARBINARY(40), invoice)
),
customer_invoice_counts AS
(
    SELECT
        customer_id,
        SUM(
            CASE WHEN has_non_cancellation_prefix = 1
                 THEN CAST(1 AS BIGINT) ELSE CAST(0 AS BIGINT) END
        ) AS non_cancellation_invoice_count,
        SUM(
            CASE WHEN has_cancellation_prefix = 1
                 THEN CAST(1 AS BIGINT) ELSE CAST(0 AS BIGINT) END
        ) AS cancellation_invoice_count
    FROM invoice_master
    WHERE customer_id IS NOT NULL
      AND distinct_known_customers = 1
    GROUP BY customer_id
),
customer_relationship AS
(
    SELECT
        customers.customer_id,
        COALESCE(counts.non_cancellation_invoice_count, 0)
            AS non_cancellation_invoice_count,
        COALESCE(counts.cancellation_invoice_count, 0)
            AS cancellation_invoice_count
    FROM customer_master AS customers
    LEFT JOIN customer_invoice_counts AS counts
        ON counts.customer_id = customers.customer_id
),
classified_customers AS
(
    SELECT
        *,
        non_cancellation_invoice_count
            + cancellation_invoice_count AS total_invoice_count,
        CASE
            WHEN non_cancellation_invoice_count > 0
             AND cancellation_invoice_count = 0
                THEN N'Non-cancellation invoices only'
            WHEN non_cancellation_invoice_count = 0
             AND cancellation_invoice_count > 0
                THEN N'Cancellation invoices only'
            WHEN non_cancellation_invoice_count > 0
             AND cancellation_invoice_count > 0
                THEN N'Both invoice types'
            ELSE N'Without matching invoices'
        END AS customer_invoice_category
    FROM customer_relationship
)
SELECT
    COUNT_BIG(*) AS total_known_customers,
    COUNT_BIG(
        CASE WHEN customer_invoice_category =
                  N'Non-cancellation invoices only' THEN 1 END
    ) AS customers_with_non_cancellation_invoices_only,
    COUNT_BIG(
        CASE WHEN customer_invoice_category =
                  N'Cancellation invoices only' THEN 1 END
    ) AS customers_with_cancellation_invoices_only,
    COUNT_BIG(
        CASE WHEN customer_invoice_category =
                  N'Both invoice types' THEN 1 END
    ) AS customers_with_both_invoice_types,
    COUNT_BIG(
        CASE WHEN customer_invoice_category =
                  N'Without matching invoices' THEN 1 END
    ) AS customers_without_matching_invoices,
    SUM(total_invoice_count) AS known_customer_invoice_associations,
    CAST(
        AVG(CAST(total_invoice_count AS DECIMAL(19, 4)))
        AS DECIMAL(12, 2)
    ) AS average_invoices_per_known_customer,
    MAX(total_invoice_count) AS maximum_invoices_per_known_customer
FROM classified_customers;
GO


-- ============================================================================
-- Question 2B: Invoice customer referential integrity
-- Unknown-customer invoices and orphaned known-customer invoices are separate.
-- ============================================================================
-- Materialise the two masters once; temporary objects only.
DROP TABLE IF EXISTS #task27_customers;
DROP TABLE IF EXISTS #task27_invoices;

SELECT DISTINCT customer_id
INTO #task27_customers
FROM raw.retail_transactions
WHERE customer_id IS NOT NULL;

CREATE UNIQUE CLUSTERED INDEX IX_task27_customers
    ON #task27_customers (customer_id);

SELECT
    CONVERT(VARBINARY(40), invoice) AS invoice_key,
    MAX(customer_id) AS customer_id,
    COUNT(DISTINCT customer_id) AS distinct_known_customers
INTO #task27_invoices
FROM raw.retail_transactions
GROUP BY CONVERT(VARBINARY(40), invoice);

CREATE UNIQUE CLUSTERED INDEX IX_task27_invoices
    ON #task27_invoices (invoice_key);
CREATE NONCLUSTERED INDEX IX_task27_invoice_customer
    ON #task27_invoices (distinct_known_customers, customer_id);

;WITH invoice_counts AS
(
    SELECT
        COUNT_BIG(*) AS total_invoices,
        SUM(CAST(CASE WHEN distinct_known_customers = 0
                     THEN 1 ELSE 0 END AS BIGINT))
            AS invoices_with_no_known_customer_id,
        SUM(CAST(CASE WHEN distinct_known_customers > 1
                     THEN 1 ELSE 0 END AS BIGINT))
            AS invoices_with_multiple_known_customer_ids,
        SUM(CAST(CASE WHEN distinct_known_customers = 1
                     THEN 1 ELSE 0 END AS BIGINT))
            AS invoices_with_one_known_customer_id
    FROM #task27_invoices
),
orphan_counts AS
(
    SELECT COUNT_BIG(*) AS orphaned_invoices_with_known_customer_id
    FROM #task27_invoices AS i
    WHERE i.distinct_known_customers = 1
      AND NOT EXISTS
      (
          SELECT 1
          FROM #task27_customers AS c
          WHERE c.customer_id = i.customer_id
      )
)
SELECT
    i.total_invoices,
    i.invoices_with_no_known_customer_id,
    i.invoices_with_multiple_known_customer_ids,
    i.invoices_with_one_known_customer_id,
    o.orphaned_invoices_with_known_customer_id
FROM invoice_counts AS i
CROSS JOIN orphan_counts AS o;

DROP TABLE #task27_invoices;
DROP TABLE #task27_customers;
GO


-- ============================================================================
-- Question 3: Cancellation-to-sale candidate matching
-- Candidate counts are reduced to one row per cancellation before summation.
-- ============================================================================
-- Shared Q3/Q4 setup. Run both sections in the same SQL Server session.
-- Only known-customer sales can satisfy the matching criteria.
DROP TABLE IF EXISTS #task27_sales;

SELECT
    raw_transaction_id AS sale_transaction_id,
    CONVERT(VARBINARY(40), stock_code) AS stock_code_key,
    customer_id,
    quantity AS sale_quantity,
    unit_price,
    invoice_date AS sale_timestamp
INTO #task27_sales
FROM raw.retail_transactions
WHERE UNICODE(LEFT(invoice, 1)) <> 67
  AND quantity > 0
  AND unit_price > 0
  AND customer_id IS NOT NULL;

CREATE UNIQUE CLUSTERED INDEX IX_task27_sale_match
    ON #task27_sales
    (customer_id, stock_code_key, unit_price,
     sale_timestamp DESC, sale_transaction_id DESC);

;WITH eligible_cancellations AS
(
    SELECT
        raw_transaction_id AS cancellation_transaction_id,
        invoice AS cancellation_invoice,
        CONVERT(VARBINARY(40), stock_code) AS stock_code_key,
        customer_id,
        quantity,
        unit_price,
        invoice_date,
        ABS(CAST(quantity AS BIGINT)) AS absolute_cancelled_quantity,
        ABS(
            CAST(quantity AS DECIMAL(19, 0))
            * CAST(unit_price AS DECIMAL(12, 4))
        ) AS absolute_cancellation_amount
    FROM raw.retail_transactions
    WHERE UNICODE(LEFT(invoice, 1)) = 67
      AND quantity < 0
      AND unit_price > 0
),
classified_cancellations AS
(
    SELECT
        c.*,
        matches.candidate_sale_count,
        CASE
            WHEN c.customer_id IS NULL THEN N'No customer identifier'
            WHEN matches.candidate_sale_count = 0 THEN N'No candidate sale'
            WHEN matches.candidate_sale_count = 1 THEN N'Single candidate sale'
            ELSE N'Multiple candidate sales'
        END AS matching_classification
    FROM eligible_cancellations AS c
    CROSS APPLY
    (
        SELECT COUNT_BIG(*) AS candidate_sale_count
        FROM #task27_sales AS s
        WHERE s.customer_id = c.customer_id
          AND s.stock_code_key = c.stock_code_key
          AND s.unit_price = c.unit_price
          AND s.sale_timestamp < c.invoice_date
    ) AS matches
),
classification_totals AS
(
    SELECT
        matching_classification,
        COUNT_BIG(*) AS cancellation_lines,
        COUNT(DISTINCT CONVERT(VARBINARY(40), cancellation_invoice))
            AS distinct_cancellation_invoices,
        COUNT(DISTINCT customer_id) AS distinct_known_customers,
        SUM(absolute_cancelled_quantity) AS absolute_cancelled_quantity,
        SUM(absolute_cancellation_amount) AS absolute_cancellation_amount
    FROM classified_cancellations
    GROUP BY matching_classification
),
classification_list AS
(
    SELECT classification, sort_order
    FROM (VALUES
        (N'No customer identifier', 1),
        (N'No candidate sale', 2),
        (N'Single candidate sale', 3),
        (N'Multiple candidate sales', 4)
    ) AS categories(classification, sort_order)
)
SELECT
    categories.classification AS matching_classification,
    COALESCE(totals.cancellation_lines, 0) AS cancellation_lines,
    COALESCE(totals.distinct_cancellation_invoices, 0)
        AS distinct_cancellation_invoices,
    COALESCE(totals.distinct_known_customers, 0)
        AS distinct_known_customers,
    COALESCE(totals.absolute_cancelled_quantity, 0)
        AS absolute_cancelled_quantity,
    COALESCE(
        totals.absolute_cancellation_amount,
        CAST(0 AS DECIMAL(38, 4))
    ) AS absolute_cancellation_amount,
    CAST(
        100.0 * COALESCE(totals.cancellation_lines, 0)
        / NULLIF(SUM(COALESCE(totals.cancellation_lines, 0)) OVER (), 0)
        AS DECIMAL(10, 2)
    ) AS percentage_of_eligible_cancellation_lines
FROM classification_list AS categories
LEFT JOIN classification_totals AS totals
    ON totals.matching_classification = categories.classification
ORDER BY categories.sort_order;
GO


-- ============================================================================
-- Question 4: Most recent candidate sale and cancellation interval
-- Each cancellation line selects one preceding sale deterministically.
-- Indexed TOP (1) is equivalent to ROW_NUMBER() = 1 for this ordering.
-- Intervals use completed elapsed days: 1-7 means [1,8) days, etc.
-- Requires the shared #task27_sales setup in Q3 in the same session.
-- ============================================================================
;WITH eligible_cancellations AS
(
    SELECT
        raw_transaction_id AS cancellation_transaction_id,
        invoice AS cancellation_invoice,
        source_sheet AS cancellation_source_sheet,
        source_row_num AS cancellation_source_row_num,
        CONVERT(VARBINARY(40), stock_code) AS stock_code_key,
        customer_id,
        quantity,
        unit_price,
        invoice_date AS cancellation_timestamp,
        ABS(CAST(quantity AS BIGINT)) AS absolute_cancelled_quantity,
        ABS(
            CAST(quantity AS DECIMAL(19, 0))
            * CAST(unit_price AS DECIMAL(12, 4))
        ) AS absolute_cancellation_amount
    FROM raw.retail_transactions
    WHERE UNICODE(LEFT(invoice, 1)) = 67
      AND quantity < 0
      AND unit_price > 0
),
candidate_pairs AS
(
    SELECT
        c.cancellation_transaction_id,
        c.cancellation_invoice,
        c.cancellation_source_sheet,
        c.cancellation_source_row_num,
        c.customer_id,
        c.quantity AS cancellation_quantity,
        c.cancellation_timestamp,
        c.absolute_cancelled_quantity,
        c.absolute_cancellation_amount,
        s.sale_transaction_id,
        s.sale_quantity,
        s.sale_timestamp,
        DATEDIFF_BIG(SECOND, s.sale_timestamp, c.cancellation_timestamp)
            AS elapsed_seconds
    FROM eligible_cancellations AS c
    CROSS APPLY
    (
        SELECT TOP (1)
            sale_transaction_id,
            sale_quantity,
            sale_timestamp
        FROM #task27_sales AS sales
        WHERE sales.customer_id = c.customer_id
          AND sales.stock_code_key = c.stock_code_key
          AND sales.unit_price = c.unit_price
          AND sales.sale_timestamp < c.cancellation_timestamp
        ORDER BY sale_timestamp DESC, sale_transaction_id DESC
    ) AS s
    WHERE c.customer_id IS NOT NULL
),
selected_matches AS
(
    SELECT
        *,
        CASE
            WHEN elapsed_seconds < 86400
                THEN N'Less than 24 hours'
            WHEN elapsed_seconds < 691200
                THEN N'1-7 days'
            WHEN elapsed_seconds < 2678400
                THEN N'8-30 days'
            WHEN elapsed_seconds < 7862400
                THEN N'31-90 days'
            ELSE N'More than 90 days'
        END AS elapsed_interval,
        CASE
            WHEN sale_quantity = absolute_cancelled_quantity
                THEN N'Equal quantity'
            WHEN sale_quantity > absolute_cancelled_quantity
                THEN N'Potential partial cancellation'
            ELSE N'Insufficient candidate quantity'
        END AS quantity_compatibility
    FROM candidate_pairs
),
interval_totals AS
(
    SELECT
        elapsed_interval,
        COUNT_BIG(*) AS matched_cancellation_lines,
        COUNT(DISTINCT customer_id) AS distinct_known_customers,
        SUM(absolute_cancelled_quantity) AS absolute_cancelled_quantity,
        SUM(absolute_cancellation_amount) AS absolute_cancellation_amount,
        AVG(CAST(elapsed_seconds AS DECIMAL(19, 4)) / 86400)
            AS average_elapsed_days,
        SUM(CASE WHEN quantity_compatibility = N'Equal quantity'
                 THEN CAST(1 AS BIGINT) ELSE CAST(0 AS BIGINT) END)
            AS equal_quantity_lines,
        SUM(CASE WHEN quantity_compatibility =
                       N'Potential partial cancellation'
                 THEN CAST(1 AS BIGINT) ELSE CAST(0 AS BIGINT) END)
            AS potential_partial_cancellation_lines,
        SUM(CASE WHEN quantity_compatibility =
                       N'Insufficient candidate quantity'
                 THEN CAST(1 AS BIGINT) ELSE CAST(0 AS BIGINT) END)
            AS insufficient_candidate_quantity_lines
    FROM selected_matches
    GROUP BY elapsed_interval
),
interval_list AS
(
    SELECT interval_category, sort_order
    FROM (VALUES
        (N'Less than 24 hours', 1),
        (N'1-7 days', 2),
        (N'8-30 days', 3),
        (N'31-90 days', 4),
        (N'More than 90 days', 5)
    ) AS intervals(interval_category, sort_order)
)
SELECT
    intervals.interval_category,
    COALESCE(totals.matched_cancellation_lines, 0)
        AS matched_cancellation_lines,
    COALESCE(totals.distinct_known_customers, 0)
        AS distinct_known_customers,
    COALESCE(totals.absolute_cancelled_quantity, 0)
        AS absolute_cancelled_quantity,
    COALESCE(
        totals.absolute_cancellation_amount,
        CAST(0 AS DECIMAL(38, 4))
    ) AS absolute_cancellation_amount,
    CAST(
        100.0 * COALESCE(totals.matched_cancellation_lines, 0)
        / NULLIF(SUM(COALESCE(totals.matched_cancellation_lines, 0)) OVER (), 0)
        AS DECIMAL(10, 2)
    ) AS percentage_of_matched_cancellation_lines,
    CAST(totals.average_elapsed_days AS DECIMAL(12, 2))
        AS average_elapsed_days,
    COALESCE(totals.equal_quantity_lines, 0) AS equal_quantity_lines,
    COALESCE(totals.potential_partial_cancellation_lines, 0)
        AS potential_partial_cancellation_lines,
    COALESCE(totals.insufficient_candidate_quantity_lines, 0)
        AS insufficient_candidate_quantity_lines
FROM interval_list AS intervals
LEFT JOIN interval_totals AS totals
    ON totals.elapsed_interval = intervals.interval_category
ORDER BY intervals.sort_order;
GO

-- Release the shared matching index and temporary data.
DROP TABLE IF EXISTS #task27_sales;
GO
