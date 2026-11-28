-- =====================================================================
-- optimization/benchmark_scale_up.sql
-- On 15k rows every query is "fast", so index benefits are hard to feel.
-- This script builds a 1-million-row copy of the sales lines (Bench_Sales)
-- and measures a date-range report WITHOUT and WITH an index.
-- Drop the table at the end - it is only for benchmarking.
-- Expect 20-60 seconds for the data build on a laptop.
-- =====================================================================
USE retail_bi;
DROP TABLE IF EXISTS Bench_Sales;
CREATE TABLE Bench_Sales (
    id         INT UNSIGNED NOT NULL AUTO_INCREMENT PRIMARY KEY,
    sale_date  DATE         NOT NULL,
    store_id   INT UNSIGNED NOT NULL,
    product_id INT UNSIGNED NOT NULL,
    quantity   SMALLINT     NOT NULL,
    amount     DECIMAL(12,2) NOT NULL
) ENGINE = InnoDB;

-- 64 copies of every order line, each shifted by a different number of days
INSERT INTO Bench_Sales (sale_date, store_id, product_id, quantity, amount)
SELECT DATE_ADD(DATE(o.order_date), INTERVAL (n.n * 7) MOD 600 DAY),
       o.store_id, d.product_id, d.quantity, d.line_total
FROM   Order_Details d
JOIN   Orders o ON o.order_id = d.order_id
CROSS JOIN (SELECT a.i + 4 * b.i + 16 * c.i AS n
            FROM (SELECT 0 i UNION SELECT 1 UNION SELECT 2 UNION SELECT 3) a,
                 (SELECT 0 i UNION SELECT 1 UNION SELECT 2 UNION SELECT 3) b,
                 (SELECT 0 i UNION SELECT 1 UNION SELECT 2 UNION SELECT 3) c) n;
ANALYZE TABLE Bench_Sales;
SELECT COUNT(*) AS bench_rows FROM Bench_Sales;

-- BEFORE: no index on sale_date -> full scan of ~1 million rows
EXPLAIN ANALYZE
SELECT store_id, SUM(amount) AS revenue
FROM   Bench_Sales
WHERE  sale_date BETWEEN '2025-12-01' AND '2025-12-31'
GROUP BY store_id;

CREATE INDEX idx_bench_date_store_amount ON Bench_Sales (sale_date, store_id, amount);   -- covering index

-- AFTER: range scan on the index, table never touched
EXPLAIN ANALYZE
SELECT store_id, SUM(amount) AS revenue
FROM   Bench_Sales
WHERE  sale_date BETWEEN '2025-12-01' AND '2025-12-31'
GROUP BY store_id;

DROP TABLE Bench_Sales;       -- clean up
