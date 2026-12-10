-- ============================================================================
-- Project: E-commerce Commercial Intelligence
-- Purpose: Create the clean layer and its controlled mapping tables
-- Database: EcommerceAnalytics (SQL Server 2019+)
--
-- Design:
--   * One clean row per retained raw_transaction_id. Scenario B exclusions
--     remain in transaction_audit; the raw layer is never modified.
--   * Source invoice, stock code, country, quantity, unit price, and line
--     timestamp are retained here. signed_line_amount is calculated.
--   * Canonical descriptions, product classifications, standardised country,
--     unknown-customer/missing-description flags, and invoice-earliest
--     timestamp are exposed by vw_retail_transactions to avoid duplication.
--   * Eligibility is supplied explicitly by the cleaning process. This
--     schema does not assume that ordinary invoices must be numeric-only.
--
-- Load order: mapping rows (unreviewed placeholders permitted), retained
-- transactions, then audit rows. Supply all required classification/version
-- fields when inserting; set eligibility flags to 0 until evaluated.
-- Increment mapping_version for every semantic mapping change. Update maps,
-- affected eligibility flags and applied versions in one transaction.
-- The analytical view exposes version drift; reconciliation must reject it.
-- The create-if-absent pattern is for initial deployment and unchanged reruns,
-- not migration of an older schema. Raw records are never modified.
-- ============================================================================

USE [EcommerceAnalytics];
GO

-- Required session settings for filtered indexes and indexed computed columns.
-- Use these settings in later clean-layer DML sessions as well.
SET ANSI_NULLS ON;
SET ANSI_PADDING ON;
SET ANSI_WARNINGS ON;
SET ARITHABORT ON;
SET CONCAT_NULL_YIELDS_NULL ON;
SET QUOTED_IDENTIFIER ON;
SET NUMERIC_ROUNDABORT OFF;
GO

IF SCHEMA_ID(N'clean') IS NULL
BEGIN
    EXEC(N'CREATE SCHEMA [clean] AUTHORIZATION [dbo];');
END;
GO

-- Exact source stock-code key and reviewed classification.
IF OBJECT_ID(N'clean.product_mapping', N'U') IS NULL
BEGIN
    CREATE TABLE [clean].[product_mapping]
    (
        [stock_code_key] VARBINARY(40) NOT NULL,
        [stock_code] NVARCHAR(20) COLLATE Latin1_General_100_BIN2 NOT NULL,
        [canonical_description] NVARCHAR(100) NULL,
        -- NULL = not yet assessed; 1 = multiple exact non-null descriptions.
        [has_description_conflict] BIT NULL,
        [product_category] NVARCHAR(40) NULL,
        [is_merchandise] BIT NULL,
        [mapping_status] NVARCHAR(12) NOT NULL
            CONSTRAINT [DF_clean_product_mapping_status]
            DEFAULT (N'unreviewed'),
        [mapping_version] VARCHAR(20) NOT NULL,
        [reviewed_at] DATETIME2(3) NULL,
        [mapping_notes] NVARCHAR(500) NULL,

        CONSTRAINT [PK_clean_product_mapping]
            PRIMARY KEY CLUSTERED ([stock_code_key]),
        CONSTRAINT [CK_clean_product_mapping_exact_key]
            CHECK ([stock_code_key] = CONVERT(VARBINARY(40), [stock_code])),
        CONSTRAINT [CK_clean_product_mapping_status]
            CHECK ([mapping_status] IN (N'unreviewed', N'reviewed', N'unresolved')),
        CONSTRAINT [CK_clean_product_mapping_category]
            CHECK
            (
                [product_category] IS NULL
                OR [product_category] IN
                (
                    N'merchandise', N'postage', N'fee', N'discount',
                    N'bad_debt', N'sample', N'voucher', N'adjustment'
                )
            ),
        CONSTRAINT [CK_clean_product_mapping_merchandise]
            CHECK
            (
                [product_category] IS NULL
                OR [is_merchandise] IS NULL
                OR ([product_category] = N'merchandise' AND [is_merchandise] = 1)
                OR ([product_category] <> N'merchandise' AND [is_merchandise] = 0)
            ),
        CONSTRAINT [CK_clean_product_mapping_reviewed]
            CHECK
            (
                [mapping_status] <> N'reviewed'
                OR
                (
                    [product_category] IS NOT NULL
                    AND [is_merchandise] IS NOT NULL
                    AND [reviewed_at] IS NOT NULL
                )
            )
    );
END;
GO

-- Exact source country key and controlled geographical classification.
IF OBJECT_ID(N'clean.country_mapping', N'U') IS NULL
BEGIN
    CREATE TABLE [clean].[country_mapping]
    (
        [source_country_key] VARBINARY(100) NOT NULL,
        [source_country] NVARCHAR(50) COLLATE Latin1_General_100_BIN2 NOT NULL,
        [standard_country] NVARCHAR(100) NULL,
        [standard_region] NVARCHAR(50) NULL,
        [mapping_status] NVARCHAR(12) NOT NULL
            CONSTRAINT [DF_clean_country_mapping_status]
            DEFAULT (N'unreviewed'),
        [mapping_version] VARCHAR(20) NOT NULL,
        [reviewed_at] DATETIME2(3) NULL,
        [mapping_notes] NVARCHAR(500) NULL,

        CONSTRAINT [PK_clean_country_mapping]
            PRIMARY KEY CLUSTERED ([source_country_key]),
        CONSTRAINT [CK_clean_country_mapping_exact_key]
            CHECK
            (
                [source_country_key]
                    = CONVERT(VARBINARY(100), [source_country])
            ),
        CONSTRAINT [CK_clean_country_mapping_status]
            CHECK ([mapping_status] IN (N'unreviewed', N'reviewed', N'unresolved')),
        CONSTRAINT [CK_clean_country_mapping_reviewed]
            CHECK
            (
                [mapping_status] <> N'reviewed'
                OR
                (
                    [standard_country] IS NOT NULL
                    AND [reviewed_at] IS NOT NULL
                )
            )
    );
END;
GO

-- One retained transaction per raw record; source fields stay traceable.
IF OBJECT_ID(N'clean.retail_transactions', N'U') IS NULL
BEGIN
    CREATE TABLE [clean].[retail_transactions]
    (
        [raw_transaction_id] BIGINT NOT NULL,
        [invoice] NVARCHAR(20) COLLATE Latin1_General_100_BIN2 NOT NULL,
        [invoice_key] VARBINARY(40) NOT NULL,
        [stock_code] NVARCHAR(20) COLLATE Latin1_General_100_BIN2 NOT NULL,
        [stock_code_key] VARBINARY(40) NOT NULL,
        [quantity] INT NOT NULL,
        [unit_price] DECIMAL(12,4) NOT NULL,
        [signed_line_amount] AS
            (CONVERT(DECIMAL(19,0), [quantity]) * [unit_price]) PERSISTED,
        [invoice_date] DATETIME2(0) NOT NULL,
        [customer_id] INT NULL,
        [source_country] NVARCHAR(50) COLLATE Latin1_General_100_BIN2 NOT NULL,
        [source_country_key] VARBINARY(100) NOT NULL,
        [transaction_category] VARCHAR(40) NOT NULL,
        -- NULL = not yet assessed or outside the IQR assessment population.
        [quantity_outlier_flag] BIT NULL,
        [price_outlier_flag] BIT NULL,
        [is_sales_eligible] BIT NOT NULL,
        [is_cancellation_eligible] BIT NOT NULL,
        -- Purchase eligibility; identified cancellations are handled separately.
        [is_customer_kpi_eligible] BIT NOT NULL,
        -- Versions actually used by the cleaning process, not live lookups.
        [product_mapping_version] VARCHAR(20) NOT NULL,
        [country_mapping_version] VARCHAR(20) NOT NULL,
        [cleaning_rule_version] VARCHAR(20) NOT NULL,
        [processed_at] DATETIME2(3) NOT NULL
            CONSTRAINT [DF_clean_retail_transactions_processed_at]
            DEFAULT (SYSUTCDATETIME()),

        CONSTRAINT [PK_clean_retail_transactions]
            PRIMARY KEY CLUSTERED ([raw_transaction_id]),
        CONSTRAINT [FK_clean_retail_transactions_raw]
            FOREIGN KEY ([raw_transaction_id])
            REFERENCES [raw].[retail_transactions] ([raw_transaction_id]),
        CONSTRAINT [FK_clean_retail_transactions_product_mapping]
            FOREIGN KEY ([stock_code_key])
            REFERENCES [clean].[product_mapping] ([stock_code_key]),
        CONSTRAINT [FK_clean_retail_transactions_country_mapping]
            FOREIGN KEY ([source_country_key])
            REFERENCES [clean].[country_mapping] ([source_country_key]),
        CONSTRAINT [CK_clean_retail_transactions_exact_invoice]
            CHECK ([invoice_key] = CONVERT(VARBINARY(40), [invoice])),
        CONSTRAINT [CK_clean_retail_transactions_exact_stock_code]
            CHECK
            (
                [stock_code_key] = CONVERT(VARBINARY(40), [stock_code])
            ),
        CONSTRAINT [CK_clean_retail_transactions_exact_country]
            CHECK
            (
                [source_country_key]
                    = CONVERT(VARBINARY(100), [source_country])
            ),
        CONSTRAINT [CK_clean_retail_transactions_category]
            CHECK
            (
                [transaction_category] =
                    CASE
                        WHEN [unit_price] < 0 THEN 'negative_price'
                        WHEN [quantity] > 0 AND [unit_price] = 0
                            THEN 'zero_price_positive_quantity'
                        WHEN [quantity] < 0 AND [unit_price] = 0
                            THEN 'zero_price_negative_quantity'
                        WHEN UNICODE(LEFT([invoice], 1)) = 67
                             AND [quantity] > 0 AND [unit_price] > 0
                            THEN 'positive_quantity_cancellation'
                        WHEN COALESCE(UNICODE(LEFT([invoice], 1)), -1) <> 67
                             AND [quantity] < 0 AND [unit_price] > 0
                            THEN 'negative_quantity_non_cancellation'
                        WHEN COALESCE(UNICODE(LEFT([invoice], 1)), -1) <> 67
                             AND [quantity] > 0 AND [unit_price] > 0
                            THEN 'potential_sale'
                        WHEN UNICODE(LEFT([invoice], 1)) = 67
                             AND [quantity] < 0 AND [unit_price] > 0
                            THEN 'potential_cancellation'
                        ELSE 'other'
                    END
            ),
        CONSTRAINT [CK_clean_retail_transactions_eligibility]
            CHECK
            (
                NOT ([is_sales_eligible] = 1 AND [is_cancellation_eligible] = 1)
                AND ([is_sales_eligible] = 0 OR [transaction_category] = 'potential_sale')
                AND
                (
                    [is_cancellation_eligible] = 0
                    OR [transaction_category] = 'potential_cancellation'
                )
                AND
                (
                    [is_customer_kpi_eligible] = 0
                    OR ([customer_id] IS NOT NULL AND [is_sales_eligible] = 1)
                )
            )
    );
END;
GO

-- At most one audit row per raw ID is enforced by the primary key.
-- Full coverage, retained/excluded consistency and exact cross-sheet links
-- must be validated by the cleaning/reconciliation job. Insert clean rows first.
IF OBJECT_ID(N'clean.transaction_audit', N'U') IS NULL
BEGIN
    CREATE TABLE [clean].[transaction_audit]
    (
        [raw_transaction_id] BIGINT NOT NULL,
        [disposition] VARCHAR(8) NOT NULL,
        [reason_code] VARCHAR(40) NOT NULL,
        [deduplicated_to_raw_transaction_id] BIGINT NULL,
        [cleaning_rule_version] VARCHAR(20) NOT NULL,
        [processed_at] DATETIME2(3) NOT NULL
            CONSTRAINT [DF_clean_transaction_audit_processed_at]
            DEFAULT (SYSUTCDATETIME()),

        CONSTRAINT [PK_clean_transaction_audit]
            PRIMARY KEY CLUSTERED ([raw_transaction_id]),
        CONSTRAINT [FK_clean_transaction_audit_raw]
            FOREIGN KEY ([raw_transaction_id])
            REFERENCES [raw].[retail_transactions] ([raw_transaction_id]),
        CONSTRAINT [FK_clean_transaction_audit_deduplicated_to]
            FOREIGN KEY ([deduplicated_to_raw_transaction_id])
            REFERENCES [clean].[retail_transactions] ([raw_transaction_id]),
        CONSTRAINT [CK_clean_transaction_audit_disposition]
            CHECK ([disposition] IN ('retained', 'excluded')),
        CONSTRAINT [CK_clean_transaction_audit_reason]
            CHECK
            (
                (
                    [disposition] = 'retained'
                    AND [reason_code] IN
                    (
                        'retained_unique',
                        'retained_within_sheet_multiplicity',
                        'retained_cross_sheet_preferred'
                    )
                )
                OR
                (
                    [disposition] = 'excluded'
                    AND [reason_code] IN
                    (
                        'excluded_cross_sheet_duplicate',
                        'excluded_other'
                    )
                )
            ),
        CONSTRAINT [CK_clean_transaction_audit_duplicate_link]
            CHECK
            (
                (
                    [reason_code] = 'excluded_cross_sheet_duplicate'
                    AND [deduplicated_to_raw_transaction_id] IS NOT NULL
                    AND [deduplicated_to_raw_transaction_id] <> [raw_transaction_id]
                )
                OR
                (
                    [reason_code] <> 'excluded_cross_sheet_duplicate'
                    AND [deduplicated_to_raw_transaction_id] IS NULL
                )
            )
    );
END;
GO

-- Mapping review and classification lookups.
IF NOT EXISTS
(
    SELECT 1
    FROM sys.indexes
    WHERE [object_id] = OBJECT_ID(N'clean.product_mapping')
      AND [name] = N'IX_clean_product_mapping_category_status'
)
BEGIN
    CREATE NONCLUSTERED INDEX [IX_clean_product_mapping_category_status]
        ON [clean].[product_mapping] ([product_category], [mapping_status])
        INCLUDE ([is_merchandise], [mapping_version]);
END;
GO

IF NOT EXISTS
(
    SELECT 1
    FROM sys.indexes
    WHERE [object_id] = OBJECT_ID(N'clean.country_mapping')
      AND [name] = N'IX_clean_country_mapping_standard_country'
)
BEGIN
    CREATE NONCLUSTERED INDEX [IX_clean_country_mapping_standard_country]
        ON [clean].[country_mapping] ([standard_country])
        INCLUDE ([standard_region], [mapping_status]);
END;
GO

-- Common invoice, date, product, customer and eligibility access paths.
IF NOT EXISTS
(
    SELECT 1
    FROM sys.indexes
    WHERE [object_id] = OBJECT_ID(N'clean.retail_transactions')
      AND [name] = N'IX_clean_retail_transactions_invoice'
)
BEGIN
    CREATE NONCLUSTERED INDEX [IX_clean_retail_transactions_invoice]
        ON [clean].[retail_transactions] ([invoice_key], [invoice_date])
        INCLUDE
        (
            [customer_id], [stock_code], [signed_line_amount],
            [is_sales_eligible], [is_cancellation_eligible]
        );
END;
GO

IF NOT EXISTS
(
    SELECT 1
    FROM sys.indexes
    WHERE [object_id] = OBJECT_ID(N'clean.retail_transactions')
      AND [name] = N'IX_clean_retail_transactions_customer_date'
)
BEGIN
    CREATE NONCLUSTERED INDEX [IX_clean_retail_transactions_customer_date]
        ON [clean].[retail_transactions] ([customer_id], [invoice_date])
        INCLUDE ([invoice], [signed_line_amount], [is_sales_eligible])
        WHERE [customer_id] IS NOT NULL;
END;
GO

IF NOT EXISTS
(
    SELECT 1
    FROM sys.indexes
    WHERE [object_id] = OBJECT_ID(N'clean.retail_transactions')
      AND [name] = N'IX_clean_retail_transactions_stock_date'
)
BEGIN
    CREATE NONCLUSTERED INDEX [IX_clean_retail_transactions_stock_date]
        ON [clean].[retail_transactions] ([stock_code_key], [invoice_date])
        INCLUDE
        (
            [signed_line_amount], [is_sales_eligible],
            [is_cancellation_eligible], [transaction_category]
        );
END;
GO

IF NOT EXISTS
(
    SELECT 1
    FROM sys.indexes
    WHERE [object_id] = OBJECT_ID(N'clean.retail_transactions')
      AND [name] = N'IX_clean_retail_transactions_sales_date'
)
BEGIN
    CREATE NONCLUSTERED INDEX [IX_clean_retail_transactions_sales_date]
        ON [clean].[retail_transactions] ([invoice_date], [invoice_key])
        INCLUDE ([customer_id], [stock_code], [signed_line_amount])
        WHERE [is_sales_eligible] = 1;
END;
GO

IF NOT EXISTS
(
    SELECT 1
    FROM sys.indexes
    WHERE [object_id] = OBJECT_ID(N'clean.retail_transactions')
      AND [name] = N'IX_clean_retail_transactions_cancellations_date'
)
BEGIN
    CREATE NONCLUSTERED INDEX [IX_clean_retail_transactions_cancellations_date]
        ON [clean].[retail_transactions] ([invoice_date], [invoice_key])
        INCLUDE ([customer_id], [stock_code], [signed_line_amount])
        WHERE [is_cancellation_eligible] = 1;
END;
GO

-- Disposition and deduplication lineage support reconciliation and review.
IF NOT EXISTS
(
    SELECT 1
    FROM sys.indexes
    WHERE [object_id] = OBJECT_ID(N'clean.transaction_audit')
      AND [name] = N'IX_clean_transaction_audit_disposition_reason'
)
BEGIN
    CREATE NONCLUSTERED INDEX [IX_clean_transaction_audit_disposition_reason]
        ON [clean].[transaction_audit] ([disposition], [reason_code])
        INCLUDE ([raw_transaction_id], [deduplicated_to_raw_transaction_id]);
END;
GO

IF NOT EXISTS
(
    SELECT 1
    FROM sys.indexes
    WHERE [object_id] = OBJECT_ID(N'clean.transaction_audit')
      AND [name] = N'IX_clean_transaction_audit_deduplicated_to'
)
BEGIN
    CREATE NONCLUSTERED INDEX [IX_clean_transaction_audit_deduplicated_to]
        ON [clean].[transaction_audit] ([deduplicated_to_raw_transaction_id])
        WHERE [deduplicated_to_raw_transaction_id] IS NOT NULL;
END;
GO

-- Denormalised analytical surface; source values remain accessible alongside
-- their standardised counterparts. Invoice equality uses the same binary key
-- convention as the Phase 2 duplicate investigation.
CREATE OR ALTER VIEW [clean].[vw_retail_transactions]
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
    -- stale product mappings from exposing a positive eligibility flag.
    t.[is_sales_eligible] AS [stored_is_sales_eligible],
    t.[is_cancellation_eligible] AS [stored_is_cancellation_eligible],
    t.[is_customer_kpi_eligible] AS [stored_is_customer_kpi_eligible],
    CONVERT(BIT, CASE WHEN eligibility.[product_mapping_valid] = 1
        THEN t.[is_sales_eligible] ELSE 0 END) AS [is_sales_eligible],
    CONVERT(BIT, CASE WHEN eligibility.[product_mapping_valid] = 1
        THEN t.[is_cancellation_eligible] ELSE 0 END) AS [is_cancellation_eligible],
    CONVERT(BIT, CASE WHEN eligibility.[product_mapping_valid] = 1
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
            WHEN p.[mapping_status] = N'reviewed'
             AND p.[is_merchandise] = 1
             AND CONVERT(VARBINARY(20), t.[product_mapping_version])
               = CONVERT(VARBINARY(20), p.[mapping_version])
            THEN 1 ELSE 0
        END
    )
) AS eligibility([product_mapping_valid]);
GO
