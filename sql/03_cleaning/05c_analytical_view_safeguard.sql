-- ============================================================================
-- Project: E-commerce Commercial Intelligence
-- Task 3.5: Analytical view eligibility safeguard
-- Apply after 05b_analytical_eligibility.sql and before 06_clean_layer_validation.sql.
-- Alters the existing view only; no transaction or mapping data are modified.
-- Run in a dedicated session during a maintenance window.
-- ============================================================================
USE [EcommerceAnalytics];
GO
SET ANSI_NULLS ON;
SET QUOTED_IDENTIFIER ON;
GO

-- Denormalised analytical surface; source values remain accessible alongside
-- their standardised counterparts. Invoice equality uses the same binary key
-- convention as the Phase 2 duplicate investigation.
ALTER VIEW [clean].[vw_retail_transactions]
AS
SELECT
    t.[raw_transaction_id],
    t.[invoice],
    t.[invoice_key],
    MIN(t.[invoice_date]) OVER
    (
        PARTITION BY t.[invoice_key]
    ) AS [earliest_retained_invoice_timestamp],
    CONVERT(BIT, CASE
        WHEN MIN(t.[invoice_date]) OVER (PARTITION BY t.[invoice_key])
          <> MAX(t.[invoice_date]) OVER (PARTITION BY t.[invoice_key])
        THEN 1 ELSE 0 END) AS [has_multiple_invoice_timestamps],
    t.[stock_code],
    t.[stock_code_key],
    t.[quantity],
    t.[unit_price],
    t.[signed_line_amount],
    t.[invoice_date],
    t.[customer_id],
    CONVERT
    (
        BIT,
        CASE WHEN t.[customer_id] IS NULL THEN 1 ELSE 0 END
    ) AS [is_unknown_customer],
    r.[description] AS [original_description],
    p.[canonical_description],
    CONVERT
    (
        BIT,
        CASE WHEN r.[description] IS NULL THEN 1 ELSE 0 END
    ) AS [is_description_missing],
    p.[has_description_conflict],
    p.[product_category],
    p.[is_merchandise],
    p.[mapping_status] AS [product_mapping_status],
    p.[mapping_version] AS [product_mapping_version],
    t.[product_mapping_version] AS [applied_product_mapping_version],
    t.[source_country],
    t.[source_country_key],
    c.[standard_country],
    c.[standard_region],
    c.[mapping_status] AS [country_mapping_status],
    c.[mapping_version] AS [country_mapping_version],
    t.[country_mapping_version] AS [applied_country_mapping_version],
    CONVERT(BIT, CASE
        WHEN CONVERT(VARBINARY(20), t.[product_mapping_version])
           = CONVERT(VARBINARY(20), p.[mapping_version])
         AND CONVERT(VARBINARY(20), t.[country_mapping_version])
           = CONVERT(VARBINARY(20), c.[mapping_version])
        THEN 1 ELSE 0 END) AS [mapping_versions_match],
    t.[transaction_category],
    t.[quantity_outlier_flag],
    t.[price_outlier_flag],
    -- Stored flags are exposed for audit; the publication gate below prevents
    -- unreviewed or stale product/country mappings from exposing positive flags.
    t.[is_sales_eligible] AS [stored_is_sales_eligible],
    t.[is_cancellation_eligible] AS [stored_is_cancellation_eligible],
    t.[is_customer_kpi_eligible] AS [stored_is_customer_kpi_eligible],
    CONVERT(BIT, CASE WHEN eligibility.[mapping_gate_valid] = 1
        THEN t.[is_sales_eligible] ELSE 0 END) AS [is_sales_eligible],
    CONVERT(BIT, CASE WHEN eligibility.[mapping_gate_valid] = 1
        THEN t.[is_cancellation_eligible] ELSE 0 END) AS [is_cancellation_eligible],
    CONVERT(BIT, CASE WHEN eligibility.[mapping_gate_valid] = 1
        THEN t.[is_customer_kpi_eligible] ELSE 0 END) AS [is_customer_kpi_eligible],
    CONVERT
    (
        BIT,
        CASE
            WHEN t.[invoice_date] >= CONVERT(DATETIME2(0), '20111201', 112)
             AND t.[invoice_date] <  CONVERT(DATETIME2(0), '20111210', 112)
            THEN 1 ELSE 0
        END
    ) AS [is_partial_reporting_period],
    t.[cleaning_rule_version],
    t.[processed_at],
    r.[source_file],
    r.[source_sheet],
    r.[source_row_num]
FROM [clean].[retail_transactions] AS t
INNER JOIN [raw].[retail_transactions] AS r
    ON r.[raw_transaction_id] = t.[raw_transaction_id]
INNER JOIN [clean].[product_mapping] AS p
    ON p.[stock_code_key] = t.[stock_code_key]
INNER JOIN [clean].[country_mapping] AS c
    ON c.[source_country_key] = t.[source_country_key]
CROSS APPLY
(
    VALUES
    (
        CASE
            WHEN CONVERT(VARBINARY(24), p.[mapping_status])
                = CONVERT(VARBINARY(24), N'reviewed')
             AND p.[is_merchandise] = 1
             AND CONVERT(VARBINARY(24), c.[mapping_status])
                = CONVERT(VARBINARY(24), N'reviewed')
             AND CONVERT(VARBINARY(20), t.[product_mapping_version])
               = CONVERT(VARBINARY(20), p.[mapping_version])
             AND CONVERT(VARBINARY(20), t.[country_mapping_version])
                = CONVERT(VARBINARY(20), c.[mapping_version])
            THEN 1 ELSE 0
        END
    )
) AS eligibility([mapping_gate_valid]);
GO
