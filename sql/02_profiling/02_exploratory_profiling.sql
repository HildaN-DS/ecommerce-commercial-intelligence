USE [EcommerceAnalytics];
GO

-- ============================================================================
-- Project: E-commerce Commercial Intelligence
-- Task A: Temporal Profiling
-- Purpose: Analyse transaction activity and reporting period coverage
-- Source: raw.retail_transactions
-- ============================================================================


-- ============================================================================
-- 1. Monthly Transaction Activity and Month-on-Month Changes
-- ============================================================================

;WITH monthly_activity AS
(
    SELECT
        DATEFROMPARTS(YEAR(invoice_date), MONTH(invoice_date), 1)
            AS month_start,
        COUNT_BIG(*) AS transaction_lines,
        COUNT(DISTINCT CONVERT(VARBINARY(40), invoice))
            AS distinct_invoices,
        COUNT(DISTINCT customer_id) AS distinct_known_customers,
        SUM(CAST(quantity AS BIGINT)) AS total_signed_quantity,
        SUM(
            CAST(quantity AS DECIMAL(19, 0))
            * CAST(unit_price AS DECIMAL(12, 4))
        ) AS signed_line_amount
    FROM raw.retail_transactions
    GROUP BY DATEFROMPARTS(YEAR(invoice_date), MONTH(invoice_date), 1)
),
monthly_lags AS
(
    SELECT
        *,
        LAG(month_start) OVER (ORDER BY month_start)
            AS prior_month_start,
        LAG(transaction_lines) OVER (ORDER BY month_start)
            AS prior_month_records
    FROM monthly_activity
),
monthly_changes AS
(
    SELECT
        *,
        CASE
            WHEN prior_month_start IS NULL
                THEN CAST(NULL AS BIGINT)
            WHEN prior_month_start = DATEADD(MONTH, -1, month_start)
                THEN prior_month_records
            ELSE CAST(0 AS BIGINT)
        END AS previous_month_records
    FROM monthly_lags
)
SELECT
    CONVERT(CHAR(7), month_start, 126) AS transaction_month,
    transaction_lines,
    distinct_invoices,
    distinct_known_customers,
    total_signed_quantity,
    signed_line_amount,
    previous_month_records,
    transaction_lines - previous_month_records AS record_count_change,
    CAST(
        100.0 * (transaction_lines - previous_month_records)
        / NULLIF(previous_month_records, 0)
        AS DECIMAL(10, 2)
    ) AS mom_change_pct
FROM monthly_changes
ORDER BY month_start;
GO


-- ============================================================================
-- 2. Day-of-Week Activity
-- Weekday calculation is independent of DATEFIRST session settings.
-- ============================================================================

;WITH weekday_totals AS
(
    SELECT
        weekday_calc.weekday_number,
        COUNT(DISTINCT CONVERT(DATE, transactions.invoice_date))
            AS active_dates,
        COUNT_BIG(*) AS transaction_lines,
        COUNT(DISTINCT CONVERT(VARBINARY(40), transactions.invoice))
            AS distinct_invoices
    FROM raw.retail_transactions AS transactions
    CROSS APPLY
    (
        VALUES
        (
            DATEDIFF(
                DAY,
                CONVERT(DATE, '19000101', 112),
                CONVERT(DATE, transactions.invoice_date)
            ) % 7 + 1
        )
    ) AS weekday_calc(weekday_number)
    GROUP BY weekday_calc.weekday_number
),
weekday_metrics AS
(
    SELECT
        weekday_number,
        CASE weekday_number
            WHEN 1 THEN 'Monday'
            WHEN 2 THEN 'Tuesday'
            WHEN 3 THEN 'Wednesday'
            WHEN 4 THEN 'Thursday'
            WHEN 5 THEN 'Friday'
            WHEN 6 THEN 'Saturday'
            WHEN 7 THEN 'Sunday'
        END AS day_of_week,
        active_dates,
        transaction_lines,
        distinct_invoices,
        CAST(
            CAST(transaction_lines AS DECIMAL(19, 4))
            / NULLIF(active_dates, 0)
            AS DECIMAL(12, 2)
        ) AS average_transaction_lines_per_active_day,
        CAST(
            100.0 * transaction_lines
            / NULLIF(SUM(transaction_lines) OVER (), 0)
            AS DECIMAL(10, 2)
        ) AS percentage_of_transaction_lines
    FROM weekday_totals
)
SELECT
    day_of_week,
    active_dates,
    transaction_lines,
    distinct_invoices,
    average_transaction_lines_per_active_day,
    percentage_of_transaction_lines
FROM weekday_metrics
ORDER BY
    average_transaction_lines_per_active_day DESC,
    weekday_number;
GO


-- ============================================================================
-- 3. Hourly Transaction Activity
-- Include all 24 hours, including hours with no transactions.
-- ============================================================================

;WITH hours_of_day AS
(
    SELECT hour_number
    FROM
    (
        VALUES
            (0), (1), (2), (3), (4), (5),
            (6), (7), (8), (9), (10), (11),
            (12), (13), (14), (15), (16), (17),
            (18), (19), (20), (21), (22), (23)
    ) AS hour_values(hour_number)
),
hourly_activity AS
(
    SELECT
        DATEPART(HOUR, invoice_date) AS transaction_hour,
        COUNT_BIG(*) AS transaction_lines,
        COUNT(DISTINCT CONVERT(VARBINARY(40), invoice))
            AS distinct_invoices
    FROM raw.retail_transactions
    GROUP BY DATEPART(HOUR, invoice_date)
),
hourly_distribution AS
(
    SELECT
        hours_of_day.hour_number AS transaction_hour,
        COALESCE(hourly_activity.transaction_lines, CAST(0 AS BIGINT))
            AS transaction_lines,
        COALESCE(hourly_activity.distinct_invoices, 0)
            AS distinct_invoices
    FROM hours_of_day
    LEFT JOIN hourly_activity
        ON hourly_activity.transaction_hour = hours_of_day.hour_number
),
hourly_metrics AS
(
    SELECT
        transaction_hour,
        transaction_lines,
        distinct_invoices,
        CAST(
            100.0 * transaction_lines
            / NULLIF(SUM(transaction_lines) OVER (), 0)
            AS DECIMAL(10, 2)
        ) AS percentage_of_transaction_lines,
        DENSE_RANK() OVER (ORDER BY transaction_lines DESC)
            AS activity_rank
    FROM hourly_distribution
)
SELECT
    transaction_hour,
    transaction_lines,
    distinct_invoices,
    percentage_of_transaction_lines,
    activity_rank
FROM hourly_metrics
ORDER BY activity_rank, transaction_hour;
GO


-- ============================================================================
-- 4. Reporting Period Completeness
--
-- Completeness is determined by the established source coverage period,
-- not by whether transactions occurred on the first and last days
-- of each calendar month.
-- ============================================================================

DECLARE @coverage_start DATE = '20091201';
DECLARE @coverage_end DATE = '20111209';

;WITH monthly_coverage AS
(
    SELECT
        DATEFROMPARTS(YEAR(invoice_date), MONTH(invoice_date), 1)
            AS reporting_month,
        MIN(CONVERT(DATE, invoice_date)) AS earliest_observed_date,
        MAX(CONVERT(DATE, invoice_date)) AS latest_observed_date,
        COUNT(DISTINCT CONVERT(DATE, invoice_date))
            AS distinct_active_dates
    FROM raw.retail_transactions
    GROUP BY DATEFROMPARTS(YEAR(invoice_date), MONTH(invoice_date), 1)
),
monthly_completeness AS
(
    SELECT
        reporting_month,
        earliest_observed_date,
        latest_observed_date,
        distinct_active_dates,
        DAY(EOMONTH(reporting_month)) AS calendar_days_in_month,
        CASE
            WHEN reporting_month >= @coverage_start
                AND EOMONTH(reporting_month) <= @coverage_end
            THEN 'Complete reporting month'
            ELSE 'Partial reporting month'
        END AS reporting_period_classification
    FROM monthly_coverage
)
SELECT
    CONVERT(CHAR(7), reporting_month, 126) AS reporting_month,
    earliest_observed_date,
    latest_observed_date,
    distinct_active_dates,
    calendar_days_in_month,
    reporting_period_classification
FROM monthly_completeness
ORDER BY reporting_month;
GO


-- ============================================================================
-- 5. Peak-Hour Transaction Concentration
-- Calculate transaction volumes and contributions for selected hour ranges.
-- The ranges overlap and should be interpreted independently.
-- ============================================================================

;WITH hourly_activity AS
(
    SELECT
        DATEPART(HOUR, invoice_date) AS transaction_hour,
        COUNT_BIG(*) AS transaction_lines
    FROM raw.retail_transactions
    GROUP BY DATEPART(HOUR, invoice_date)
),
activity_totals AS
(
    SELECT
        SUM(transaction_lines) AS total_transaction_lines,

        SUM(
            CASE
                WHEN transaction_hour BETWEEN 12 AND 15
                THEN transaction_lines
                ELSE 0
            END
        ) AS peak_four_hour_lines,

        SUM(
            CASE
                WHEN transaction_hour BETWEEN 11 AND 16
                THEN transaction_lines
                ELSE 0
            END
        ) AS peak_six_hour_lines

    FROM hourly_activity
)
SELECT
    '12:00-15:59' AS hour_range,
    peak_four_hour_lines AS transaction_lines,
    total_transaction_lines,
    CAST(
        100.0 * peak_four_hour_lines
        / NULLIF(total_transaction_lines, 0)
        AS DECIMAL(10, 2)
    ) AS percentage_of_transaction_lines
FROM activity_totals

UNION ALL

SELECT
    '11:00-16:59' AS hour_range,
    peak_six_hour_lines AS transaction_lines,
    total_transaction_lines,
    CAST(
        100.0 * peak_six_hour_lines
        / NULLIF(total_transaction_lines, 0)
        AS DECIMAL(10, 2)
    ) AS percentage_of_transaction_lines
FROM activity_totals

ORDER BY transaction_lines;
GO


-- ============================================================================
-- Task B: Transaction Profiling
-- Purpose: Investigate transaction composition, classification and invoice size.
-- ============================================================================


-- 1. Transaction Classification
-- Use Unicode value 67 to match uppercase C independently of collation.

;WITH classified_transactions AS
(
    SELECT
        CASE
            WHEN UNICODE(LEFT(invoice, 1)) = 67
                THEN N'Cancellation'
            ELSE N'Non-cancellation'
        END AS transaction_classification,
        invoice,
        customer_id,
        quantity,
        unit_price
    FROM raw.retail_transactions
),
classification_totals AS
(
    SELECT
        transaction_classification,
        COUNT_BIG(*) AS transaction_lines,
        COUNT(DISTINCT CONVERT(VARBINARY(40), invoice))
            AS distinct_invoices,
        COUNT(DISTINCT customer_id) AS distinct_known_customers,
        SUM(CAST(quantity AS BIGINT)) AS total_signed_quantity,
        SUM(
            CAST(quantity AS DECIMAL(19, 0))
            * CAST(unit_price AS DECIMAL(12, 4))
        ) AS signed_line_amount
    FROM classified_transactions
    GROUP BY transaction_classification
)
SELECT
    transaction_classification,
    transaction_lines,
    distinct_invoices,
    distinct_known_customers,
    total_signed_quantity,
    signed_line_amount,
    CAST(
        100.0 * transaction_lines
        / NULLIF(SUM(transaction_lines) OVER (), 0)
        AS DECIMAL(10, 2)
    ) AS percentage_of_transaction_lines
FROM classification_totals
ORDER BY
    CASE transaction_classification
        WHEN N'Cancellation' THEN 1
        ELSE 2
    END;
GO


-- 2. Quantity and Price Distribution
-- Classify quantity and unit price independently.

;WITH signed_distribution AS
(
    SELECT
        CASE
            WHEN quantity > 0 THEN N'Positive'
            WHEN quantity < 0 THEN N'Negative'
            ELSE N'Zero'
        END AS quantity_category,
        CASE
            WHEN unit_price > 0 THEN N'Positive'
            WHEN unit_price < 0 THEN N'Negative'
            ELSE N'Zero'
        END AS price_category,
        invoice,
        quantity,
        unit_price
    FROM raw.retail_transactions
),
distribution_totals AS
(
    SELECT
        quantity_category,
        price_category,
        COUNT_BIG(*) AS transaction_lines,
        COUNT(DISTINCT CONVERT(VARBINARY(40), invoice))
            AS distinct_invoices,
        SUM(
            CAST(quantity AS DECIMAL(19, 0))
            * CAST(unit_price AS DECIMAL(12, 4))
        ) AS signed_line_amount
    FROM signed_distribution
    GROUP BY quantity_category, price_category
)
SELECT
    quantity_category,
    price_category,
    transaction_lines,
    distinct_invoices,
    signed_line_amount,
    CAST(
        100.0 * transaction_lines
        / NULLIF(SUM(transaction_lines) OVER (), 0)
        AS DECIMAL(10, 2)
    ) AS percentage_of_transaction_lines
FROM distribution_totals
ORDER BY
    CASE quantity_category
        WHEN N'Positive' THEN 1
        WHEN N'Negative' THEN 2
        ELSE 3
    END,
    CASE price_category
        WHEN N'Positive' THEN 1
        WHEN N'Negative' THEN 2
        ELSE 3
    END;
GO


-- 3. Transaction Classification Consistency
-- Compare case-sensitive invoice prefixes with quantity signs.

;WITH consistency_distribution AS
(
    SELECT
        CASE
            WHEN UNICODE(LEFT(invoice, 1)) = 67
                THEN N'Cancellation'
            ELSE N'Non-cancellation'
        END AS invoice_classification,
        CASE
            WHEN quantity > 0 THEN N'Positive'
            WHEN quantity < 0 THEN N'Negative'
            ELSE N'Zero'
        END AS quantity_classification,
        invoice,
        quantity,
        unit_price
    FROM raw.retail_transactions
),
consistency_totals AS
(
    SELECT
        invoice_classification,
        quantity_classification,
        COUNT_BIG(*) AS transaction_lines,
        COUNT(DISTINCT CONVERT(VARBINARY(40), invoice))
            AS distinct_invoices,
        SUM(
            CAST(quantity AS DECIMAL(19, 0))
            * CAST(unit_price AS DECIMAL(12, 4))
        ) AS signed_line_amount
    FROM consistency_distribution
    GROUP BY invoice_classification, quantity_classification
)
SELECT
    invoice_classification,
    quantity_classification,
    transaction_lines,
    distinct_invoices,
    signed_line_amount
FROM consistency_totals
ORDER BY
    CASE invoice_classification
        WHEN N'Cancellation' THEN 1
        ELSE 2
    END,
    CASE quantity_classification
        WHEN N'Positive' THEN 1
        WHEN N'Negative' THEN 2
        ELSE 3
    END;
GO


-- 4. Invoice Size Distribution
-- Binary grouping preserves case and whitespace distinctions.
-- Invoice size bands are exploratory, not established business thresholds.

;WITH invoice_activity AS
(
    SELECT
        COUNT_BIG(*) AS transaction_lines,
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
        CASE
            WHEN transaction_lines = 1 THEN N'Single-line'
            WHEN transaction_lines BETWEEN 2 AND 5 THEN N'Small'
            WHEN transaction_lines BETWEEN 6 AND 20 THEN N'Medium'
            WHEN transaction_lines BETWEEN 21 AND 50 THEN N'Large'
            ELSE N'Very large'
        END AS invoice_size_category,
        transaction_lines,
        signed_line_amount
    FROM invoice_activity
),
invoice_size_totals AS
(
    SELECT
        invoice_size_category,
        COUNT_BIG(*) AS number_of_invoices,
        SUM(transaction_lines) AS total_transaction_lines,
        CAST(
            CAST(SUM(transaction_lines) AS DECIMAL(19, 4))
            / NULLIF(COUNT_BIG(*), 0)
            AS DECIMAL(12, 2)
        ) AS average_transaction_lines_per_invoice,
        SUM(signed_line_amount) AS signed_line_amount
    FROM classified_invoices
    GROUP BY invoice_size_category
)
SELECT
    invoice_size_category,
    number_of_invoices,
    total_transaction_lines,
    average_transaction_lines_per_invoice,
    signed_line_amount,
    CAST(
        100.0 * number_of_invoices
        / NULLIF(SUM(number_of_invoices) OVER (), 0)
        AS DECIMAL(10, 2)
    ) AS percentage_of_invoices
FROM invoice_size_totals
ORDER BY
    CASE invoice_size_category
        WHEN N'Single-line' THEN 1
        WHEN N'Small' THEN 2
        WHEN N'Medium' THEN 3
        WHEN N'Large' THEN 4
        ELSE 5
    END;
GO


-- 5. Largest Invoices by Transaction Volume
-- DENSE_RANK assigns equal ranks to equal transaction volumes.
-- TOP (10) returns exactly ten invoices when at least ten exist.
-- Ties at the cutoff are resolved by binary invoice identifier ordering.

;WITH invoice_activity AS
(
    SELECT
        MIN(invoice) AS invoice_number,
        COUNT_BIG(*) AS transaction_lines,
        COUNT(DISTINCT CONVERT(VARBINARY(40), stock_code))
            AS distinct_stock_codes,
        COUNT(DISTINCT customer_id) AS distinct_known_customers,
        COUNT(DISTINCT CONVERT(VARBINARY(100), country))
            AS distinct_countries,
        SUM(CAST(quantity AS BIGINT)) AS total_signed_quantity,
        SUM(
            CAST(quantity AS DECIMAL(19, 0))
            * CAST(unit_price AS DECIMAL(12, 4))
        ) AS signed_line_amount
    FROM raw.retail_transactions
    GROUP BY CONVERT(VARBINARY(40), invoice)
),
ranked_invoices AS
(
    SELECT
        *,
        DENSE_RANK() OVER (
            ORDER BY transaction_lines DESC
        ) AS activity_rank
    FROM invoice_activity
)
SELECT TOP (10)
    invoice_number,
    transaction_lines,
    distinct_stock_codes,
    distinct_known_customers,
    distinct_countries,
    total_signed_quantity,
    signed_line_amount,
    activity_rank
FROM ranked_invoices
ORDER BY
    activity_rank,
    CONVERT(VARBINARY(40), invoice_number);
GO


-- ============================================================================
-- Task 2.4C: Customer Profiling
-- Source: raw.retail_transactions
-- Purpose: Assess customer identification, activity, concentration and integrity.
-- ============================================================================


-- 1. Customer Identification Coverage

;WITH classified_transactions AS
(
    SELECT
        CASE
            WHEN customer_id IS NULL THEN N'Unknown'
            ELSE N'Known'
        END AS customer_identification_status,
        invoice,
        quantity,
        unit_price
    FROM raw.retail_transactions
),
coverage_totals AS
(
    SELECT
        customer_identification_status,
        COUNT_BIG(*) AS transaction_lines,
        COUNT(DISTINCT CONVERT(VARBINARY(40), invoice))
            AS distinct_invoices,
        SUM(CAST(quantity AS BIGINT)) AS total_signed_quantity,
        SUM(
            CAST(quantity AS DECIMAL(19, 0))
            * CAST(unit_price AS DECIMAL(12, 4))
        ) AS signed_line_amount
    FROM classified_transactions
    GROUP BY customer_identification_status
)
SELECT
    customer_identification_status,
    transaction_lines,
    distinct_invoices,
    total_signed_quantity,
    signed_line_amount,
    CAST(
        100.0 * transaction_lines
        / NULLIF(SUM(transaction_lines) OVER (), 0)
        AS DECIMAL(10, 2)
    ) AS percentage_of_transaction_lines,
    CAST(
        100.0 * signed_line_amount
        / NULLIF(SUM(signed_line_amount) OVER (), 0)
        AS DECIMAL(10, 2)
    ) AS percentage_of_signed_line_amount
FROM coverage_totals
ORDER BY
    CASE customer_identification_status
        WHEN N'Known' THEN 1
        ELSE 2
    END;
GO


-- 2. Monthly Customer Identification Coverage
-- Retain intermediate precision before calculating percentage-point changes.

;WITH monthly_coverage AS
(
    SELECT
        DATEFROMPARTS(YEAR(invoice_date), MONTH(invoice_date), 1)
            AS month_start,
        COUNT_BIG(*) AS total_transaction_lines,
        COUNT_BIG(customer_id) AS lines_with_known_customer_ids,
        COUNT_BIG(*) - COUNT_BIG(customer_id)
            AS lines_with_missing_customer_ids,
        COUNT(DISTINCT customer_id) AS distinct_known_customers,
        SUM(
            CASE
                WHEN customer_id IS NULL
                THEN CAST(quantity AS DECIMAL(19, 0))
                    * CAST(unit_price AS DECIMAL(12, 4))
                ELSE CAST(0 AS DECIMAL(19, 4))
            END
        ) AS signed_line_amount_missing_customer_ids
    FROM raw.retail_transactions
    GROUP BY DATEFROMPARTS(YEAR(invoice_date), MONTH(invoice_date), 1)
),
coverage_metrics AS
(
    SELECT
        *,
        CAST(
            100.0 * lines_with_known_customer_ids
            / NULLIF(total_transaction_lines, 0)
            AS DECIMAL(19, 8)
        ) AS customer_identification_coverage_pct
    FROM monthly_coverage
),
coverage_changes AS
(
    SELECT
        *,
        LAG(month_start) OVER (ORDER BY month_start)
            AS prior_month_start,
        LAG(customer_identification_coverage_pct)
            OVER (ORDER BY month_start)
            AS prior_month_coverage_pct
    FROM coverage_metrics
)
SELECT
    CONVERT(CHAR(7), month_start, 126) AS transaction_month,
    total_transaction_lines,
    lines_with_known_customer_ids,
    lines_with_missing_customer_ids,
    distinct_known_customers,
    CAST(
        customer_identification_coverage_pct
        AS DECIMAL(10, 2)
    ) AS customer_identification_coverage_pct,
    CASE
        WHEN prior_month_start = DATEADD(MONTH, -1, month_start)
        THEN CAST(
            customer_identification_coverage_pct
            - prior_month_coverage_pct
            AS DECIMAL(10, 2)
        )
        ELSE NULL
    END AS month_on_month_coverage_change_pp,
    signed_line_amount_missing_customer_ids
FROM coverage_changes
ORDER BY month_start;
GO


-- 3. Customer Activity Frequency
-- Count distinct non-cancellation invoice identifiers for known customers.
-- Frequency bands are exploratory, not validated retention segments.

;WITH customer_activity AS
(
    SELECT
        customer_id,
        COUNT(DISTINCT
            CASE
                WHEN UNICODE(LEFT(invoice, 1)) = 67 THEN NULL
                ELSE CONVERT(VARBINARY(40), invoice)
            END
        ) AS non_cancellation_invoice_count,
        SUM(
            CAST(quantity AS DECIMAL(19, 0))
            * CAST(unit_price AS DECIMAL(12, 4))
        ) AS signed_line_amount
    FROM raw.retail_transactions
    WHERE customer_id IS NOT NULL
    GROUP BY customer_id
),
classified_customers AS
(
    SELECT
        CASE
            WHEN non_cancellation_invoice_count = 0
                THEN N'Cancellation-only'
            WHEN non_cancellation_invoice_count = 1
                THEN N'Single-invoice'
            WHEN non_cancellation_invoice_count BETWEEN 2 AND 5
                THEN N'Low frequency'
            WHEN non_cancellation_invoice_count BETWEEN 6 AND 10
                THEN N'Medium frequency'
            WHEN non_cancellation_invoice_count BETWEEN 11 AND 20
                THEN N'High frequency'
            ELSE N'Very high frequency'
        END AS customer_frequency_category,
        non_cancellation_invoice_count,
        signed_line_amount
    FROM customer_activity
),
frequency_totals AS
(
    SELECT
        customer_frequency_category,
        COUNT_BIG(*) AS number_of_customers,
        SUM(CAST(non_cancellation_invoice_count AS BIGINT))
            AS total_non_cancellation_customer_invoice_associations,
        CAST(
            AVG(CAST(non_cancellation_invoice_count AS DECIMAL(19, 4)))
            AS DECIMAL(12, 2)
        ) AS average_invoice_count_per_customer,
        SUM(signed_line_amount) AS signed_line_amount
    FROM classified_customers
    GROUP BY customer_frequency_category
)
SELECT
    customer_frequency_category,
    number_of_customers,
    CAST(
        100.0 * number_of_customers
        / NULLIF(SUM(number_of_customers) OVER (), 0)
        AS DECIMAL(10, 2)
    ) AS percentage_of_known_customers,
    total_non_cancellation_customer_invoice_associations,
    average_invoice_count_per_customer,
    signed_line_amount
FROM frequency_totals
ORDER BY
    CASE customer_frequency_category
        WHEN N'Cancellation-only' THEN 1
        WHEN N'Single-invoice' THEN 2
        WHEN N'Low frequency' THEN 3
        WHEN N'Medium frequency' THEN 4
        WHEN N'High frequency' THEN 5
        ELSE 6
    END;
GO


-- 4. Customer Financial Concentration
-- Calculate contribution denominators across all known customers
-- before selecting the ten highest-ranked customers.

;WITH customer_financials AS
(
    SELECT
        customer_id,
        COUNT(DISTINCT
            CASE
                WHEN UNICODE(LEFT(invoice, 1)) = 67 THEN NULL
                ELSE CONVERT(VARBINARY(40), invoice)
            END
        ) AS distinct_non_cancellation_invoices,
        COUNT(DISTINCT
            CASE
                WHEN UNICODE(LEFT(invoice, 1)) = 67
                THEN CONVERT(VARBINARY(40), invoice)
            END
        ) AS distinct_cancellation_invoices,
        COUNT_BIG(*) AS transaction_lines,
        COUNT(DISTINCT CONVERT(VARBINARY(40), stock_code))
            AS distinct_stock_codes,
        SUM(CAST(quantity AS BIGINT)) AS total_signed_quantity,
        SUM(
            CAST(quantity AS DECIMAL(19, 0))
            * CAST(unit_price AS DECIMAL(12, 4))
        ) AS signed_line_amount
    FROM raw.retail_transactions
    WHERE customer_id IS NOT NULL
    GROUP BY customer_id
),
contribution_metrics AS
(
    SELECT
        *,
        SUM(signed_line_amount) OVER ()
            AS total_known_customer_signed_amount,
        SUM(signed_line_amount) OVER (
            ORDER BY signed_line_amount DESC, customer_id
            ROWS BETWEEN UNBOUNDED PRECEDING AND CURRENT ROW
        ) AS cumulative_signed_line_amount,
        ROW_NUMBER() OVER (
            ORDER BY signed_line_amount DESC, customer_id
        ) AS customer_rank
    FROM customer_financials
)
SELECT
    customer_id,
    distinct_non_cancellation_invoices,
    distinct_cancellation_invoices,
    transaction_lines,
    distinct_stock_codes,
    total_signed_quantity,
    signed_line_amount,
    CAST(
        100.0 * signed_line_amount
        / NULLIF(total_known_customer_signed_amount, 0)
        AS DECIMAL(10, 4)
    ) AS percentage_contribution,
    CAST(
        100.0 * cumulative_signed_line_amount
        / NULLIF(total_known_customer_signed_amount, 0)
        AS DECIMAL(10, 4)
    ) AS cumulative_percentage_contribution,
    customer_rank
FROM contribution_metrics
WHERE customer_rank <= 10
ORDER BY customer_rank;
GO


-- 5. Customer and Invoice Integrity
-- Binary invoice grouping preserves exact identifier distinctions.
-- Multiple-customer classification takes precedence.

;WITH invoice_customer_profile AS
(
    SELECT
        COUNT_BIG(*) AS transaction_lines,
        COUNT_BIG(*) - COUNT_BIG(customer_id)
            AS missing_customer_id_lines,
        COUNT(DISTINCT customer_id)
            AS distinct_known_customer_ids,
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
        CASE
            WHEN distinct_known_customer_ids > 1
                THEN N'Multiple customers'
            WHEN missing_customer_id_lines = transaction_lines
                THEN N'Fully unidentified'
            WHEN missing_customer_id_lines = 0
                AND distinct_known_customer_ids = 1
                THEN N'Fully identified'
            WHEN missing_customer_id_lines > 0
                AND missing_customer_id_lines < transaction_lines
                AND distinct_known_customer_ids = 1
                THEN N'Partially identified'
            ELSE N'Unclassified'
        END AS integrity_condition,
        transaction_lines,
        missing_customer_id_lines,
        signed_line_amount
    FROM invoice_customer_profile
),
integrity_totals AS
(
    SELECT
        integrity_condition,
        COUNT_BIG(*) AS number_of_distinct_invoices,
        SUM(transaction_lines) AS total_transaction_lines,
        SUM(missing_customer_id_lines) AS missing_customer_id_lines,
        SUM(signed_line_amount) AS signed_line_amount
    FROM classified_invoices
    GROUP BY integrity_condition
)
SELECT
    integrity_condition,
    number_of_distinct_invoices,
    total_transaction_lines,
    missing_customer_id_lines,
    signed_line_amount,
    CAST(
        100.0 * number_of_distinct_invoices
        / NULLIF(SUM(number_of_distinct_invoices) OVER (), 0)
        AS DECIMAL(10, 2)
    ) AS percentage_of_invoice_identifiers
FROM integrity_totals
ORDER BY
    CASE integrity_condition
        WHEN N'Multiple customers' THEN 1
        WHEN N'Fully identified' THEN 2
        WHEN N'Partially identified' THEN 3
        WHEN N'Fully unidentified' THEN 4
        ELSE 5
    END;
GO

-- ============================================================================
-- Task 2.4D: Product Profiling
-- Source: raw.retail_transactions
-- Purpose: Assess product activity, financial concentration, description
-- integrity, pricing variability, stock code formats and cancellations.
-- ============================================================================


-- ============================================================================
-- Question 1: Top 20 Stock Codes by Raw Signed Line Amount
-- Binary grouping preserves exact stock code identifiers.
-- Contribution denominators include all stock codes before filtering.
-- ============================================================================

;WITH stock_code_financials AS
(
    SELECT
        CONVERT(VARBINARY(40), stock_code) AS stock_code_key,
        COUNT_BIG(*) AS transaction_lines,
        COUNT(DISTINCT CONVERT(VARBINARY(200), description))
            AS distinct_descriptions,
        COUNT(DISTINCT CONVERT(VARBINARY(40), invoice))
            AS distinct_invoices,
        COUNT(DISTINCT customer_id) AS distinct_known_customers,
        SUM(CAST(quantity AS BIGINT)) AS total_signed_quantity,
        SUM(
            CAST(quantity AS DECIMAL(19, 0))
            * CAST(unit_price AS DECIMAL(12, 4))
        ) AS signed_line_amount
    FROM raw.retail_transactions
    GROUP BY CONVERT(VARBINARY(40), stock_code)
),
financial_totals AS
(
    SELECT
        *,
        SUM(signed_line_amount) OVER ()
            AS total_signed_line_amount,
        SUM(signed_line_amount) OVER (
            ORDER BY signed_line_amount DESC, stock_code_key
            ROWS BETWEEN UNBOUNDED PRECEDING AND CURRENT ROW
        ) AS cumulative_signed_line_amount,
        ROW_NUMBER() OVER (
            ORDER BY signed_line_amount DESC, stock_code_key
        ) AS product_rank
    FROM stock_code_financials
)
SELECT
    CONVERT(NVARCHAR(20), stock_code_key) AS stock_code,
    transaction_lines,
    distinct_descriptions,
    distinct_invoices,
    distinct_known_customers,
    total_signed_quantity,
    signed_line_amount,
    CAST(
        100.0 * signed_line_amount
        / NULLIF(total_signed_line_amount, 0)
        AS DECIMAL(19, 4)
    ) AS percentage_contribution,
    CAST(
        100.0 * cumulative_signed_line_amount
        / NULLIF(total_signed_line_amount, 0)
        AS DECIMAL(19, 4)
    ) AS cumulative_percentage_contribution,
    product_rank
FROM financial_totals
WHERE product_rank <= 20
ORDER BY product_rank;
GO


-- ============================================================================
-- Question 2: Product Description Integrity
-- Binary grouping and description comparison preserve case and whitespace.
-- Multiple-description classification takes precedence.
-- ============================================================================

;WITH stock_code_description_profile AS
(
    SELECT
        COUNT(DISTINCT CONVERT(VARBINARY(200), description))
            AS distinct_non_null_descriptions,
        COUNT_BIG(*) AS transaction_lines,
        COUNT_BIG(*) - COUNT_BIG(description)
            AS missing_description_lines,
        SUM(
            CAST(quantity AS DECIMAL(19, 0))
            * CAST(unit_price AS DECIMAL(12, 4))
        ) AS signed_line_amount
    FROM raw.retail_transactions
    GROUP BY CONVERT(VARBINARY(40), stock_code)
),
classified_stock_codes AS
(
    SELECT
        CASE
            WHEN distinct_non_null_descriptions > 1
                THEN N'Multiple descriptions'
            WHEN distinct_non_null_descriptions = 0
                THEN N'Undescribed'
            WHEN distinct_non_null_descriptions = 1
                AND missing_description_lines = 0
                THEN N'Consistent description'
            WHEN distinct_non_null_descriptions = 1
                AND missing_description_lines > 0
                THEN N'Partially described'
            ELSE N'Unclassified'
        END AS description_integrity_category,
        transaction_lines,
        missing_description_lines,
        signed_line_amount
    FROM stock_code_description_profile
),
integrity_totals AS
(
    SELECT
        description_integrity_category,
        COUNT_BIG(*) AS number_of_stock_codes,
        SUM(transaction_lines) AS transaction_lines,
        SUM(missing_description_lines) AS missing_description_lines,
        SUM(signed_line_amount) AS signed_line_amount
    FROM classified_stock_codes
    GROUP BY description_integrity_category
)
SELECT
    description_integrity_category,
    number_of_stock_codes,
    transaction_lines,
    missing_description_lines,
    signed_line_amount,
    CAST(
        100.0 * number_of_stock_codes
        / NULLIF(SUM(number_of_stock_codes) OVER (), 0)
        AS DECIMAL(10, 2)
    ) AS percentage_of_stock_codes
FROM integrity_totals
ORDER BY
    CASE description_integrity_category
        WHEN N'Consistent description' THEN 1
        WHEN N'Multiple descriptions' THEN 2
        WHEN N'Partially described' THEN 3
        WHEN N'Undescribed' THEN 4
        ELSE 5
    END;
GO


-- ============================================================================
-- Question 3: Product Pricing Variability
-- Only positive unit prices are included.
-- Median calculated using ranked observations and exact decimal arithmetic.
-- Minimum activity threshold: 20 positive-price transaction lines.
-- ============================================================================

;WITH positive_price_activity AS
(
    SELECT
        CONVERT(VARBINARY(40), stock_code) AS stock_code_key,
        unit_price
    FROM raw.retail_transactions
    WHERE unit_price > 0
),
ranked_positive_prices AS
(
    SELECT
        stock_code_key,
        unit_price,
        ROW_NUMBER() OVER (
            PARTITION BY stock_code_key
            ORDER BY unit_price
        ) AS price_rank,
        COUNT_BIG(*) OVER (
            PARTITION BY stock_code_key
        ) AS transaction_lines
    FROM positive_price_activity
),
price_profile AS
(
    SELECT
        stock_code_key,
        COUNT_BIG(*) AS transaction_lines,
        COUNT(DISTINCT unit_price) AS distinct_positive_prices,
        MIN(unit_price) AS minimum_price,
        MAX(unit_price) AS maximum_price,
        CAST(
            AVG(unit_price)
            AS DECIMAL(18, 4)
        ) AS average_price
    FROM ranked_positive_prices
    GROUP BY stock_code_key
    HAVING COUNT_BIG(*) >= 20
),
median_prices AS
(
    SELECT
        stock_code_key,
        CAST(
            AVG(CAST(unit_price AS DECIMAL(18, 4)))
            AS DECIMAL(18, 5)
        ) AS median_price
    FROM ranked_positive_prices
    WHERE price_rank IN (
        (transaction_lines + 1) / 2,
        (transaction_lines + 2) / 2
    )
    GROUP BY stock_code_key
),
price_variation AS
(
    SELECT
        price_profile.*,
        median_prices.median_price,
        maximum_price - minimum_price AS price_range,
        CAST(
            100.0
            * CAST(maximum_price - minimum_price AS DECIMAL(18, 4))
            / NULLIF(minimum_price, 0)
            AS DECIMAL(24, 8)
        ) AS price_variation_pct
    FROM price_profile
    INNER JOIN median_prices
        ON median_prices.stock_code_key =
           price_profile.stock_code_key
)
SELECT TOP (20)
    CONVERT(NVARCHAR(20), stock_code_key) AS stock_code,
    transaction_lines,
    distinct_positive_prices,
    minimum_price,
    maximum_price,
    average_price,
    median_price,
    price_range,
    CAST(price_variation_pct AS DECIMAL(19, 2))
        AS price_variation_pct
FROM price_variation
ORDER BY
    price_variation.price_variation_pct DESC,
    stock_code_key;
GO


-- ============================================================================
-- Question 4: Stock Code Format Classification
-- Binary collation ensures exact character-range comparisons.
-- DATALENGTH preserves awareness of trailing spaces.
-- An allowed sentinel character exposes trailing spaces during PATINDEX checks.
-- ============================================================================

;WITH stock_code_source AS
(
    SELECT
        CONVERT(VARBINARY(40), stock_code) AS stock_code_key,
        stock_code COLLATE Latin1_General_100_BIN2 AS stock_code_text,
        invoice,
        quantity,
        unit_price
    FROM raw.retail_transactions
),
stock_format AS
(
    SELECT
        stock_code_key,
        CASE
            -- Empty strings or characters other than ASCII letters and digits
            WHEN DATALENGTH(stock_code_text) = 0
                OR PATINDEX(
                    N'%[^0-9A-Za-z]%',
                    stock_code_text + N'0'
                ) > 0
                THEN N'Other format'

            -- Digits only
            WHEN PATINDEX(
                N'%[^0-9]%',
                stock_code_text + N'0'
            ) = 0
                THEN N'Numeric only'

            -- Contains both letters and digits
            WHEN PATINDEX(
                N'%[0-9]%',
                stock_code_text
            ) > 0
                AND PATINDEX(
                    N'%[A-Za-z]%',
                    stock_code_text
                ) > 0
                THEN N'Alphanumeric'

            -- Letters only
            WHEN PATINDEX(
                N'%[^A-Za-z]%',
                stock_code_text + N'A'
            ) = 0
                THEN N'Alphabetic only'

            ELSE N'Other format'
        END AS stock_code_format_category,
        invoice,
        quantity,
        unit_price
    FROM stock_code_source
),
format_totals AS
(
    SELECT
        stock_code_format_category,
        COUNT(DISTINCT stock_code_key)
            AS distinct_stock_codes,
        COUNT_BIG(*) AS transaction_lines,
        COUNT(DISTINCT CONVERT(VARBINARY(40), invoice))
            AS distinct_invoices,
        SUM(CAST(quantity AS BIGINT)) AS total_signed_quantity,
        SUM(
            CAST(quantity AS DECIMAL(19, 0))
            * CAST(unit_price AS DECIMAL(12, 4))
        ) AS signed_line_amount
    FROM stock_format
    GROUP BY stock_code_format_category
)
SELECT
    stock_code_format_category,
    distinct_stock_codes,
    transaction_lines,
    distinct_invoices,
    total_signed_quantity,
    signed_line_amount,
    CAST(
        100.0 * distinct_stock_codes
        / NULLIF(SUM(distinct_stock_codes) OVER (), 0)
        AS DECIMAL(10, 2)
    ) AS percentage_of_stock_codes,
    CAST(
        100.0 * transaction_lines
        / NULLIF(SUM(transaction_lines) OVER (), 0)
        AS DECIMAL(10, 2)
    ) AS percentage_of_transaction_lines
FROM format_totals
ORDER BY
    CASE stock_code_format_category
        WHEN N'Numeric only' THEN 1
        WHEN N'Alphanumeric' THEN 2
        WHEN N'Alphabetic only' THEN 3
        ELSE 4
    END;
GO


-- ============================================================================
-- Question 5: Product Cancellation Activity
-- Case-sensitive cancellation classification.
-- Minimum activity threshold: 100 transaction lines.
-- Cancellation-line rate is not a validated product return rate.
-- ============================================================================

;WITH classified_transactions AS
(
    SELECT
        CONVERT(VARBINARY(40), stock_code) AS stock_code_key,
        CASE
            WHEN UNICODE(LEFT(invoice, 1)) = 67 THEN 1
            ELSE 0
        END AS is_cancellation,
        CAST(quantity AS DECIMAL(19, 0))
            * CAST(unit_price AS DECIMAL(12, 4))
            AS line_amount
    FROM raw.retail_transactions
),
stock_code_cancellation_profile AS
(
    SELECT
        stock_code_key,
        COUNT_BIG(
            CASE
                WHEN is_cancellation = 0 THEN 1
            END
        ) AS non_cancellation_transaction_lines,
        COUNT_BIG(
            CASE
                WHEN is_cancellation = 1 THEN 1
            END
        ) AS cancellation_transaction_lines,
        COUNT_BIG(*) AS total_transaction_lines,
        SUM(
            CASE
                WHEN is_cancellation = 0 THEN line_amount
                ELSE CAST(0 AS DECIMAL(32, 4))
            END
        ) AS non_cancellation_signed_line_amount,
        SUM(
            CASE
                WHEN is_cancellation = 1 THEN line_amount
                ELSE CAST(0 AS DECIMAL(32, 4))
            END
        ) AS cancellation_signed_line_amount,
        SUM(line_amount) AS combined_signed_line_amount
    FROM classified_transactions
    GROUP BY stock_code_key
    HAVING COUNT_BIG(*) >= 100
),
cancellation_metrics AS
(
    SELECT
        *,
        CAST(
            100.0 * cancellation_transaction_lines
            / NULLIF(total_transaction_lines, 0)
            AS DECIMAL(19, 10)
        ) AS cancellation_line_rate_pct
    FROM stock_code_cancellation_profile
)
SELECT TOP (20)
    CONVERT(NVARCHAR(20), stock_code_key) AS stock_code,
    non_cancellation_transaction_lines,
    cancellation_transaction_lines,
    total_transaction_lines,
    CAST(
        cancellation_line_rate_pct AS DECIMAL(10, 2)
    ) AS cancellation_line_rate_pct,
    non_cancellation_signed_line_amount,
    cancellation_signed_line_amount,
    combined_signed_line_amount
FROM cancellation_metrics
ORDER BY
    cancellation_metrics.cancellation_line_rate_pct DESC,
    stock_code_key;
GO

-- ============================================================================
-- Task 2.4E: Geographical Profiling
-- Source: raw.retail_transactions
-- Purpose: Assess geographical performance, market concentration,
-- customer identification, cancellation activity and geographical integrity.
-- ============================================================================


-- ============================================================================
-- Question 1: Country-Level Performance
-- Binary grouping preserves exact country values.
-- Contribution denominators include all country values.
-- ============================================================================

;WITH country_financials AS
(
    SELECT
        CONVERT(VARBINARY(100), country) AS country_key,
        COUNT_BIG(*) AS transaction_lines,
        COUNT(DISTINCT CONVERT(VARBINARY(40), invoice))
            AS distinct_invoices,
        COUNT(DISTINCT customer_id) AS distinct_known_customers,
        COUNT(DISTINCT CONVERT(VARBINARY(40), stock_code))
            AS distinct_stock_codes,
        SUM(CAST(quantity AS BIGINT)) AS total_signed_quantity,
        SUM(
            CAST(quantity AS DECIMAL(19, 0))
            * CAST(unit_price AS DECIMAL(12, 4))
        ) AS signed_line_amount
    FROM raw.retail_transactions
    GROUP BY CONVERT(VARBINARY(100), country)
),
country_metrics AS
(
    SELECT
        *,
        SUM(signed_line_amount) OVER ()
            AS total_signed_line_amount,
        SUM(signed_line_amount) OVER (
            ORDER BY signed_line_amount DESC, country_key
            ROWS BETWEEN UNBOUNDED PRECEDING AND CURRENT ROW
        ) AS cumulative_signed_line_amount,
        ROW_NUMBER() OVER (
            ORDER BY signed_line_amount DESC, country_key
        ) AS country_rank
    FROM country_financials
)
SELECT
    CONVERT(NVARCHAR(50), country_key) AS country,
    transaction_lines,
    distinct_invoices,
    distinct_known_customers,
    distinct_stock_codes,
    total_signed_quantity,
    signed_line_amount,
    CAST(
        100.0 * signed_line_amount
        / NULLIF(total_signed_line_amount, 0)
        AS DECIMAL(19, 4)
    ) AS percentage_contribution,
    CAST(
        100.0 * cumulative_signed_line_amount
        / NULLIF(total_signed_line_amount, 0)
        AS DECIMAL(19, 4)
    ) AS cumulative_percentage_contribution,
    country_rank
FROM country_metrics
ORDER BY country_rank;
GO


-- ============================================================================
-- Question 2: Domestic Versus International Market
-- Binary comparisons preserve case and whitespace distinctions.
-- Unspecified country values are reported separately.
-- ============================================================================

;WITH classified_transactions AS
(
    SELECT
        CASE
            WHEN CONVERT(VARBINARY(100), country)
                = CONVERT(VARBINARY(100), N'United Kingdom')
                THEN N'Domestic'

            WHEN CONVERT(VARBINARY(100), country)
                = CONVERT(VARBINARY(100), N'Unspecified')
                THEN N'Unspecified'

            ELSE N'International'
        END AS market_category,
        CONVERT(VARBINARY(100), country) AS country_key,
        invoice,
        customer_id,
        quantity,
        unit_price
    FROM raw.retail_transactions
),
market_totals AS
(
    SELECT
        market_category,
        COUNT(DISTINCT country_key)
            AS distinct_country_values,
        COUNT_BIG(*) AS transaction_lines,
        COUNT(DISTINCT CONVERT(VARBINARY(40), invoice))
            AS distinct_invoices,
        COUNT(DISTINCT customer_id) AS distinct_known_customers,
        SUM(CAST(quantity AS BIGINT)) AS total_signed_quantity,
        SUM(
            CAST(quantity AS DECIMAL(19, 0))
            * CAST(unit_price AS DECIMAL(12, 4))
        ) AS signed_line_amount
    FROM classified_transactions
    GROUP BY market_category
)
SELECT
    market_category,
    distinct_country_values,
    transaction_lines,
    distinct_invoices,
    distinct_known_customers,
    total_signed_quantity,
    signed_line_amount,
    CAST(
        100.0 * transaction_lines
        / NULLIF(SUM(transaction_lines) OVER (), 0)
        AS DECIMAL(10, 2)
    ) AS percentage_of_transaction_lines,
    CAST(
        100.0 * signed_line_amount
        / NULLIF(SUM(signed_line_amount) OVER (), 0)
        AS DECIMAL(10, 2)
    ) AS percentage_of_signed_line_amount
FROM market_totals
ORDER BY
    CASE market_category
        WHEN N'Domestic' THEN 1
        WHEN N'International' THEN 2
        WHEN N'Unspecified' THEN 3
        ELSE 4
    END;
GO


-- ============================================================================
-- Question 3: Year-over-Year Geographical Performance
-- Period 1: 2009-12-01 to 2010-11-30
-- Period 2: 2010-12-01 to 2011-11-30
--
-- Half-open date ranges preserve index-friendly filtering.
-- December 2011 is excluded because it is a partial reporting month.
-- Percentage growth is calculated only for positive baselines.
-- Newly observed markets are not necessarily newly acquired markets.
-- December 2010 worksheet overlap may influence comparative results.
-- ============================================================================

DECLARE @period_1_start DATE = '20091201';
DECLARE @period_2_start DATE = '20101201';
DECLARE @period_2_end_exclusive DATE = '20111201';

;WITH classified_transactions AS
(
    SELECT
        CONVERT(VARBINARY(100), country) AS country_key,
        customer_id,
        CASE
            WHEN invoice_date < @period_2_start THEN 1
            ELSE 2
        END AS reporting_period,
        CAST(quantity AS DECIMAL(19, 0))
            * CAST(unit_price AS DECIMAL(12, 4))
            AS line_amount
    FROM raw.retail_transactions
    WHERE invoice_date >= @period_1_start
      AND invoice_date < @period_2_end_exclusive
),
country_period_activity AS
(
    SELECT
        country_key,
        COUNT_BIG(
            CASE
                WHEN reporting_period = 1 THEN 1
            END
        ) AS period_1_transaction_lines,
        COUNT_BIG(
            CASE
                WHEN reporting_period = 2 THEN 1
            END
        ) AS period_2_transaction_lines,
        COUNT(DISTINCT
            CASE
                WHEN reporting_period = 1 THEN customer_id
            END
        ) AS period_1_known_customers,
        COUNT(DISTINCT
            CASE
                WHEN reporting_period = 2 THEN customer_id
            END
        ) AS period_2_known_customers,
        SUM(
            CASE
                WHEN reporting_period = 1 THEN line_amount
                ELSE CAST(0 AS DECIMAL(32, 4))
            END
        ) AS period_1_signed_line_amount,
        SUM(
            CASE
                WHEN reporting_period = 2 THEN line_amount
                ELSE CAST(0 AS DECIMAL(32, 4))
            END
        ) AS period_2_signed_line_amount
    FROM classified_transactions
    GROUP BY country_key
),
period_comparison AS
(
    SELECT
        *,
        CAST(period_2_signed_line_amount AS DECIMAL(28, 4))
            - CAST(period_1_signed_line_amount AS DECIMAL(28, 4))
            AS absolute_signed_line_amount_change,
        CASE
            WHEN period_1_transaction_lines > 0
                AND period_2_transaction_lines > 0
                THEN N'Continuing'

            WHEN period_1_transaction_lines = 0
                AND period_2_transaction_lines > 0
                THEN N'Newly observed'

            WHEN period_1_transaction_lines > 0
                AND period_2_transaction_lines = 0
                THEN N'No subsequent activity'

            ELSE N'Unclassified'
        END AS market_activity_status
    FROM country_period_activity
),
growth_metrics AS
(
    SELECT
        *,
        CASE
            WHEN period_1_transaction_lines > 0
            THEN CAST(
                100.0
                * (period_2_transaction_lines
                   - period_1_transaction_lines)
                / NULLIF(period_1_transaction_lines, 0)
                AS DECIMAL(24, 8)
            )
            ELSE NULL
        END AS transaction_line_growth_pct,
        CASE
            WHEN period_1_signed_line_amount > 0
            THEN CAST(
                100.0 * absolute_signed_line_amount_change
                / NULLIF(
                    CAST(
                        period_1_signed_line_amount
                        AS DECIMAL(28, 4)
                    ),
                    0
                )
                AS DECIMAL(24, 8)
            )
            ELSE NULL
        END AS signed_line_amount_change_pct
    FROM period_comparison
)
SELECT
    CONVERT(NVARCHAR(50), country_key) AS country,
    period_1_transaction_lines,
    period_2_transaction_lines,
    CAST(
        transaction_line_growth_pct AS DECIMAL(19, 2)
    ) AS transaction_line_growth_pct,
    period_1_known_customers,
    period_2_known_customers,
    period_1_signed_line_amount,
    period_2_signed_line_amount,
    absolute_signed_line_amount_change,
    CAST(
        signed_line_amount_change_pct AS DECIMAL(19, 2)
    ) AS signed_line_amount_change_pct,
    market_activity_status
FROM growth_metrics
ORDER BY
    growth_metrics.signed_line_amount_change_pct DESC,
    country_key;
GO


-- ============================================================================
-- Question 4: Country-Level Customer Identification
--             and Cancellation Activity
-- Cancellation classification is case-sensitive.
-- Combined signed line amount is calculated directly.
-- Cancellation-line rate is not a validated product return rate.
-- ============================================================================

;WITH classified_transactions AS
(
    SELECT
        CONVERT(VARBINARY(100), country) AS country_key,
        customer_id,
        CASE
            WHEN UNICODE(LEFT(invoice, 1)) = 67 THEN 1
            ELSE 0
        END AS is_cancellation,
        CAST(quantity AS DECIMAL(19, 0))
            * CAST(unit_price AS DECIMAL(12, 4))
            AS line_amount
    FROM raw.retail_transactions
),
country_activity AS
(
    SELECT
        country_key,
        COUNT_BIG(*) AS total_transaction_lines,
        COUNT_BIG(customer_id)
            AS known_customer_transaction_lines,
        COUNT_BIG(*) - COUNT_BIG(customer_id)
            AS unknown_customer_transaction_lines,
        COUNT_BIG(
            CASE
                WHEN is_cancellation = 1 THEN 1
            END
        ) AS cancellation_transaction_lines,
        SUM(
            CASE
                WHEN is_cancellation = 0 THEN line_amount
                ELSE CAST(0 AS DECIMAL(32, 4))
            END
        ) AS non_cancellation_signed_line_amount,
        SUM(
            CASE
                WHEN is_cancellation = 1 THEN line_amount
                ELSE CAST(0 AS DECIMAL(32, 4))
            END
        ) AS cancellation_signed_line_amount,
        SUM(line_amount) AS combined_signed_line_amount
    FROM classified_transactions
    GROUP BY country_key
),
country_metrics AS
(
    SELECT
        *,
        CAST(
            100.0 * known_customer_transaction_lines
            / NULLIF(total_transaction_lines, 0)
            AS DECIMAL(19, 10)
        ) AS customer_identification_coverage_pct,
        CAST(
            100.0 * cancellation_transaction_lines
            / NULLIF(total_transaction_lines, 0)
            AS DECIMAL(19, 10)
        ) AS cancellation_line_rate_pct
    FROM country_activity
)
SELECT
    CONVERT(NVARCHAR(50), country_key) AS country,
    total_transaction_lines,
    known_customer_transaction_lines,
    unknown_customer_transaction_lines,
    CAST(
        customer_identification_coverage_pct AS DECIMAL(10, 2)
    ) AS customer_identification_coverage_pct,
    cancellation_transaction_lines,
    CAST(
        cancellation_line_rate_pct AS DECIMAL(10, 2)
    ) AS cancellation_line_rate_pct,
    non_cancellation_signed_line_amount,
    cancellation_signed_line_amount,
    combined_signed_line_amount
FROM country_metrics
ORDER BY
    country_metrics.customer_identification_coverage_pct ASC,
    country_key;
GO


-- ============================================================================
-- Question 5A: Invoice-Country Consistency
-- Binary grouping preserves exact invoice identifiers.
-- ============================================================================

;WITH invoice_country_profile AS
(
    SELECT
        COUNT(DISTINCT CONVERT(VARBINARY(100), country))
            AS distinct_country_values,
        COUNT_BIG(*) AS transaction_lines,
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
        CASE
            WHEN distinct_country_values = 1
                THEN N'Single country'
            WHEN distinct_country_values > 1
                THEN N'Multiple countries'
            ELSE N'Unclassified'
        END AS integrity_category,
        transaction_lines,
        signed_line_amount
    FROM invoice_country_profile
),
integrity_totals AS
(
    SELECT
        integrity_category,
        COUNT_BIG(*) AS number_of_invoices,
        SUM(transaction_lines) AS total_transaction_lines,
        SUM(signed_line_amount) AS signed_line_amount
    FROM classified_invoices
    GROUP BY integrity_category
)
SELECT
    integrity_category,
    number_of_invoices,
    total_transaction_lines,
    signed_line_amount,
    CAST(
        100.0 * number_of_invoices
        / NULLIF(SUM(number_of_invoices) OVER (), 0)
        AS DECIMAL(10, 2)
    ) AS percentage_of_invoices
FROM integrity_totals
ORDER BY
    CASE integrity_category
        WHEN N'Single country' THEN 1
        WHEN N'Multiple countries' THEN 2
        ELSE 3
    END;
GO


-- ============================================================================
-- Question 5B: Customer-Country Consistency
-- Only identified customers are included.
-- Multiple-country associations do not automatically indicate errors.
-- ============================================================================

;WITH customer_country_profile AS
(
    SELECT
        customer_id,
        COUNT(DISTINCT CONVERT(VARBINARY(100), country))
            AS distinct_country_values,
        COUNT_BIG(*) AS transaction_lines,
        SUM(
            CAST(quantity AS DECIMAL(19, 0))
            * CAST(unit_price AS DECIMAL(12, 4))
        ) AS signed_line_amount
    FROM raw.retail_transactions
    WHERE customer_id IS NOT NULL
    GROUP BY customer_id
),
classified_customers AS
(
    SELECT
        CASE
            WHEN distinct_country_values = 1
                THEN N'Single country'
            WHEN distinct_country_values = 2
                THEN N'Two countries'
            WHEN distinct_country_values >= 3
                THEN N'Multiple countries'
            ELSE N'Unclassified'
        END AS integrity_category,
        transaction_lines,
        signed_line_amount
    FROM customer_country_profile
),
integrity_totals AS
(
    SELECT
        integrity_category,
        COUNT_BIG(*) AS number_of_customers,
        SUM(transaction_lines) AS transaction_lines,
        SUM(signed_line_amount) AS signed_line_amount
    FROM classified_customers
    GROUP BY integrity_category
)
SELECT
    integrity_category,
    number_of_customers,
    transaction_lines,
    signed_line_amount,
    CAST(
        100.0 * number_of_customers
        / NULLIF(SUM(number_of_customers) OVER (), 0)
        AS DECIMAL(10, 2)
    ) AS percentage_of_known_customers
FROM integrity_totals
ORDER BY
    CASE integrity_category
        WHEN N'Single country' THEN 1
        WHEN N'Two countries' THEN 2
        WHEN N'Multiple countries' THEN 3
        ELSE 4
    END;
GO