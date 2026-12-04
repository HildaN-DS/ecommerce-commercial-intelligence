-- ============================================================================
-- Project: E-commerce Commercial Intelligence
-- Purpose: Create the raw transaction staging table
-- Database: EcommerceAnalytics
-- ============================================================================

USE [EcommerceAnalytics];
GO

-- 1. Ensure the raw schema exists
IF SCHEMA_ID(N'raw') IS NULL
BEGIN
    EXEC(N'CREATE SCHEMA [raw] AUTHORIZATION [dbo];');
END;
GO

-- 2. Create the raw staging table if it does not exist
IF OBJECT_ID(N'raw.retail_transactions', N'U') IS NULL
BEGIN
    CREATE TABLE [raw].[retail_transactions]
    (
        -- Surrogate primary key
        [raw_transaction_id] BIGINT IDENTITY(1,1) NOT NULL,

        -- Original source fields
        [invoice]      NVARCHAR(20)  NOT NULL,
        [stock_code]   NVARCHAR(20)  NOT NULL,
        [description]  NVARCHAR(100) NULL,
        [quantity]     INT           NOT NULL,
        [invoice_date] DATETIME2(0)  NOT NULL,
        [unit_price]   DECIMAL(12,4) NOT NULL,
        [customer_id]  INT           NULL,
        [country]      NVARCHAR(50)  NOT NULL,

        -- Source lineage and ingestion metadata
        [source_file]    NVARCHAR(255) NOT NULL,
        [source_sheet]   NVARCHAR(128) NOT NULL,
        [source_row_num] INT           NOT NULL,
        [ingested_at]    DATETIME2(3)  NOT NULL
            CONSTRAINT [DF_raw_retail_transactions_ingested_at]
            DEFAULT (SYSUTCDATETIME()),

        -- Primary key constraint
        CONSTRAINT [PK_raw_retail_transactions]
            PRIMARY KEY ([raw_transaction_id]),

        -- Prevent repeated ingestion of the same source row
        CONSTRAINT [UQ_raw_retail_transactions_source_location]
            UNIQUE ([source_file], [source_sheet], [source_row_num])
    );

    PRINT 'Raw staging table created successfully.';
END;
ELSE
BEGIN
    PRINT 'Raw staging table already exists. Creation skipped.';
END;
GO

-- 3. Verify table structure, data types and constraints
EXEC sp_help N'raw.retail_transactions';
GO

-- 4. Verify column count (expected: 13)
SELECT COUNT(*) AS total_columns
FROM sys.columns
WHERE object_id = OBJECT_ID(N'raw.retail_transactions');
GO

-- 5. Verify initial record count (expected: 0 before ingestion)
SELECT COUNT_BIG(*) AS total_records
FROM [raw].[retail_transactions];
GO