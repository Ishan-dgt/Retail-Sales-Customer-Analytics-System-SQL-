-- =====================================================================
-- triggers/trigger_tests.sql
-- Self-checking test harness for the 6 triggers.
-- Everything runs inside a transaction that is ROLLED BACK at the end,
-- so your data stays untouched.  Output: one PASS/FAIL row per test.
-- Run AFTER create_triggers.sql.
-- =====================================================================
USE retail_bi;
DELIMITER $$
DROP PROCEDURE IF EXISTS sp_test_triggers$$
CREATE PROCEDURE sp_test_triggers()
BEGIN
    DECLARE v_store INT UNSIGNED; DECLARE v_prod INT UNSIGNED; DECLARE v_emp INT UNSIGNED;
    DECLARE v_qty_before INT; DECLARE v_qty_after INT; DECLARE v_order INT UNSIGNED;
    DECLARE v_detail INT UNSIGNED; DECLARE v_sold INT; DECLARE v_old_price DECIMAL(10,2);
    DECLARE v_cnt INT; DECLARE v_failed TINYINT DEFAULT 0;

    DROP TEMPORARY TABLE IF EXISTS test_results;
    -- ENGINE=MEMORY on purpose: InnoDB temp tables are transactional and would be
    -- emptied by our final ROLLBACK; MEMORY tables are not.
    CREATE TEMPORARY TABLE test_results (test_no INT, test_name VARCHAR(80), result VARCHAR(40)) ENGINE = MEMORY;

    START TRANSACTION;

    -- pick an active product with stock, plus an employee of that store
    SELECT i.store_id, i.product_id, i.quantity_on_hand INTO v_store, v_prod, v_qty_before
      FROM Inventory i JOIN Products p ON p.product_id = i.product_id
     WHERE i.quantity_on_hand >= 3 AND p.is_active = 1 ORDER BY i.inventory_id LIMIT 1;
    SELECT employee_id INTO v_emp FROM Employees WHERE store_id = v_store LIMIT 1;

    -- T1: a sale reduces stock -----------------------------------------
    INSERT INTO Orders (customer_id, store_id, employee_id, order_date, order_status, sales_channel)
    VALUES (1, v_store, v_emp, NOW(), 'Completed', 'In-Store');
    SET v_order = LAST_INSERT_ID();
    INSERT INTO Order_Details (order_id, product_id, quantity, unit_price, discount_pct)
    SELECT v_order, v_prod, 2, unit_price, 0 FROM Products WHERE product_id = v_prod;
    SELECT quantity_on_hand INTO v_qty_after FROM Inventory WHERE store_id = v_store AND product_id = v_prod;
    INSERT INTO test_results VALUES (1, 'Sale reduces stock by the sold quantity',
            IF(v_qty_after = v_qty_before - 2, 'PASS', 'FAIL'));

    -- T2: overselling is blocked ---------------------------------------
    BEGIN
        DECLARE CONTINUE HANDLER FOR SQLEXCEPTION SET v_failed = 1;
        SET v_failed = 0;
        INSERT INTO Orders (customer_id, store_id, employee_id, order_date, order_status, sales_channel)
        VALUES (1, v_store, v_emp, NOW(), 'Completed', 'In-Store');
        INSERT INTO Order_Details (order_id, product_id, quantity, unit_price, discount_pct)
        SELECT LAST_INSERT_ID(), v_prod, 100000, unit_price, 0 FROM Products WHERE product_id = v_prod;
    END;
    INSERT INTO test_results VALUES (2, 'Selling more than stock is rejected', IF(v_failed = 1, 'PASS', 'FAIL'));

    -- T3: discontinued product cannot be sold ----------------------------
    BEGIN
        DECLARE CONTINUE HANDLER FOR SQLEXCEPTION SET v_failed = 1;
        SET v_failed = 0;
        INSERT INTO Order_Details (order_id, product_id, quantity, unit_price, discount_pct)
        SELECT v_order, product_id, 1, unit_price, 0 FROM Products WHERE is_active = 0 LIMIT 1;
    END;
    INSERT INTO test_results VALUES (3, 'Discontinued product sale is rejected', IF(v_failed = 1, 'PASS', 'FAIL'));

    -- T4: cancelling restores stock ---------------------------------------
    UPDATE Orders SET order_status = 'Cancelled' WHERE order_id = v_order;
    SELECT quantity_on_hand INTO v_qty_after FROM Inventory WHERE store_id = v_store AND product_id = v_prod;
    INSERT INTO test_results VALUES (4, 'Cancelling an order restores stock', IF(v_qty_after = v_qty_before, 'PASS', 'FAIL'));

    -- T5: return of more than sold is blocked -----------------------------
    SELECT d.order_detail_id, d.quantity INTO v_detail, v_sold
      FROM Order_Details d JOIN Orders o ON o.order_id = d.order_id
     WHERE o.order_status = 'Completed'
       AND NOT EXISTS (SELECT 1 FROM Returns r WHERE r.order_detail_id = d.order_detail_id)
     ORDER BY d.order_detail_id LIMIT 1;
    BEGIN
        DECLARE CONTINUE HANDLER FOR SQLEXCEPTION SET v_failed = 1;
        SET v_failed = 0;
        INSERT INTO Returns (order_detail_id, return_date, quantity_returned, return_reason, refund_amount, return_status)
        VALUES (v_detail, CURDATE(), v_sold + 1, 'Changed Mind', 1, 'Pending');
    END;
    INSERT INTO test_results VALUES (5, 'Return quantity above sold quantity is rejected', IF(v_failed = 1, 'PASS', 'FAIL'));

    -- T6: a valid return is accepted ---------------------------------------
    SET v_failed = 0;
    BEGIN
        DECLARE CONTINUE HANDLER FOR SQLEXCEPTION SET v_failed = 1;
        INSERT INTO Returns (order_detail_id, return_date, quantity_returned, return_reason, refund_amount, return_status)
        VALUES (v_detail, CURDATE(), 1, 'Changed Mind', 1, 'Pending');
    END;
    INSERT INTO test_results VALUES (6, 'Valid return is accepted', IF(v_failed = 0, 'PASS', 'FAIL'));

    -- T7: price change is audited -------------------------------------------
    SELECT unit_price INTO v_old_price FROM Products WHERE product_id = 1;
    UPDATE Products SET unit_price = unit_price + 1 WHERE product_id = 1;
    SELECT COUNT(*) INTO v_cnt FROM Product_Price_Audit WHERE product_id = 1 AND old_price = v_old_price;
    INSERT INTO test_results VALUES (7, 'Price change writes an audit row', IF(v_cnt = 1, 'PASS', 'FAIL'));

    -- T8: completed orders cannot be deleted ---------------------------------
    BEGIN
        DECLARE CONTINUE HANDLER FOR SQLEXCEPTION SET v_failed = 1;
        SET v_failed = 0;
        DELETE FROM Orders WHERE order_status = 'Completed' LIMIT 1;
    END;
    INSERT INTO test_results VALUES (8, 'Deleting a completed order is rejected', IF(v_failed = 1, 'PASS', 'FAIL'));

    ROLLBACK;                       -- leave the database exactly as we found it
    SELECT * FROM test_results ORDER BY test_no;
END$$
DELIMITER ;

CALL sp_test_triggers();
