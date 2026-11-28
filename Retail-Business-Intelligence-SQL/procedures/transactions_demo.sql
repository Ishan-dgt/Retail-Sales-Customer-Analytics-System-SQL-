-- =====================================================================
-- procedures/transactions_demo.sql
-- Manual transaction control: COMMIT, ROLLBACK, SAVEPOINT.
-- Safe to run: everything is rolled back at the end.
-- Interview: ACID = Atomicity, Consistency, Isolation, Durability.
-- =====================================================================
USE retail_bi;
SELECT @@transaction_isolation AS isolation_level;      -- InnoDB default: REPEATABLE-READ

START TRANSACTION;
    SELECT unit_price AS price_before FROM Products WHERE product_id = 1;
    UPDATE Products SET unit_price = unit_price * 1.10 WHERE category_id = 7;       -- +10% on Mobiles
    SAVEPOINT after_mobiles;                                                        -- bookmark
    UPDATE Products SET unit_price = unit_price * 1.10 WHERE category_id = 8;       -- +10% on Laptops
    SELECT category_id, ROUND(AVG(unit_price), 2) AS avg_price FROM Products WHERE category_id IN (7, 8) GROUP BY category_id;
    ROLLBACK TO SAVEPOINT after_mobiles;                                            -- undo ONLY the laptop change
    SELECT category_id, ROUND(AVG(unit_price), 2) AS avg_price FROM Products WHERE category_id IN (7, 8) GROUP BY category_id;
ROLLBACK;                                                                           -- undo everything
SELECT unit_price AS price_after_full_rollback FROM Products WHERE product_id = 1;  -- same as before
