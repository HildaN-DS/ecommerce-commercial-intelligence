USE EcommerceAnalytics;
GO

WITH typed_source AS
(
    SELECT
        source_sheet,
        invoice,
        stock_code,
        description,
        quantity,
        invoice_date,
        unit_price,
        customer_id,
        country,
        CAST(quantity AS DECIMAL(19,0))
            * CAST(unit_price AS DECIMAL(12,4)) AS line_amount
    FROM raw.retail_transactions        
),
control_totals AS
(
    SELECT
        CASE
            WHEN GROUPING(source_sheet) = 1 THEN N'Combined'
            ELSE source_sheet
        END AS dataset,
        GROUPING(source_sheet) AS grouping_order,

        COUNT_BIG(*) AS total_records,
        COUNT_BIG(*) - COUNT_BIG(description) AS missing_descriptions,
        COUNT_BIG(*) - COUNT_BIG(customer_id) AS missing_customer_ids,

        SUM(CAST(quantity AS BIGINT)) AS total_signed_quantity,
        SUM(CASE WHEN quantity >0
            THEN CAST(quantity AS BIGINT) ELSE 0 END) AS total_positive_quantity,
        SUM(CASE WHEN quantity <0
            THEN CAST(quantity AS BIGINT) ELSE 0 END) AS total_negative_quantity,
        MIN(quantity) AS minimum_quantity,
        MAX(quantity) AS maximum_quantity,

        MIN(unit_price) AS minimum_unit_price,
        MAX(unit_price) AS maximum_unit_price,
        SUM(CAST(unit_price AS DECIMAL(12,4))) AS sum_of_unit_prices,

        SUM(CASE WHEN line_amount >0
            THEN line_amount ELSE CAST(0 AS DECIMAL(19,4)) END)
            AS positive_line_amount_total,
        SUM(CASE WHEN line_amount <0
            THEN line_amount ELSE CAST(0 AS DECIMAL(19,4)) END)
            AS negative_line_amount_total,
        SUM(line_amount) AS signed_line_amount_total,

        MIN(invoice_date) AS earliest_invoice_date,
        MAX(invoice_date) AS latest_invoice_date,

        --Binary conversion avoids collation-based case-insensitive matching
        COUNT(DISTINCT CONVERT(VARBINARY(40), invoice)) AS [distinct_invoices],
        COUNT(DISTINCT CONVERT(VARBINARY(40), stock_code)) AS [distinct_stock_codes],
        COUNT(DISTINCT customer_id) AS [distinct_known_customers],
        COUNT(DISTINCT CONVERT(VARBINARY(100), country)) AS [distinct_countries]
    
    FROM typed_source 
    GROUP BY GROUPING SETS ( (source_sheet), ()
    )   
)
SELECT
    dataset,
    total_records,
    missing_descriptions,
    missing_customer_ids,
    total_signed_quantity,
    total_positive_quantity,
    total_negative_quantity,
    minimum_quantity,
    maximum_quantity,
    minimum_unit_price,
    maximum_unit_price,
    sum_of_unit_prices,
    positive_line_amount_total,
    negative_line_amount_total,
    signed_line_amount_total,
    earliest_invoice_date,
    latest_invoice_date,
    distinct_invoices,
    distinct_stock_codes,
    distinct_known_customers,
    distinct_countries  
FROM control_totals
ORDER BY grouping_order, dataset;
GO    