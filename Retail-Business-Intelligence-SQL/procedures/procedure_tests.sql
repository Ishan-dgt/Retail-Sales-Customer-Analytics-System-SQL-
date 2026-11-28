-- =====================================================================
-- procedures/procedure_tests.sql
-- Demonstrates every stored procedure, including FAILURE cases that prove
-- the rollback works.  Requires: views, triggers and procedures created.
-- NOTE: these calls COMMIT real rows (a test order, a test return).
--       To reset the database, re-run create_tables.sql + insert_data.sql.
-- =====================================================================
USE retail_bi;

-- pick a store with two in-stock products and an employee of that store
SELECT i1.store_id, i1.product_id, i2.product_id
  INTO @store, @p1, @p2
  FROM Inventory i1 JOIN Inventory i2 ON i2.store_id = i1.store_id AND i2.product_id > i1.product_id
  JOIN Products pr1 ON pr1.product_id = i1.product_id AND pr1.is_active = 1
  JOIN Products pr2 ON pr2.product_id = i2.product_id AND pr2.is_active = 1
 WHERE i1.quantity_on_hand >= 5 AND i2.quantity_on_hand >= 5
 ORDER BY i1.inventory_id LIMIT 1;
SELECT employee_id INTO @emp FROM Employees WHERE store_id = @store LIMIT 1;
SELECT quantity_on_hand AS stock_before FROM Inventory WHERE store_id = @store AND product_id = @p1;

-- TEST 1: successful order (2 items) ------------------------------------
SET @items = JSON_ARRAY(JSON_OBJECT('product_id', @p1, 'qty', 2, 'discount', 10),
                        JSON_OBJECT('product_id', @p2, 'qty', 1));
CALL sp_place_order(1, @store, @emp, 'In-Store', 'UPI', @items, @order_id, @msg);
SELECT @order_id AS order_id, @msg AS message;
SELECT quantity_on_hand AS stock_after_sale FROM Inventory WHERE store_id = @store AND product_id = @p1;
SELECT * FROM vw_order_totals WHERE order_id = @order_id;

-- TEST 2: order that must FAIL and roll back (impossible quantity) ------
SET @bad_items = JSON_ARRAY(JSON_OBJECT('product_id', @p1, 'qty', 99999));
CALL sp_place_order(1, @store, @emp, 'In-Store', 'UPI', @bad_items, @bad_id, @bad_msg);
SELECT @bad_id AS order_id_should_be_null, @bad_msg AS message;
SELECT COUNT(*) AS orders_after_failed_attempt FROM Orders;      -- unchanged: no half-created order

-- TEST 3: return handling ----------------------------------------------
SELECT MIN(order_detail_id) INTO @detail FROM Order_Details WHERE order_id = @order_id;
CALL sp_process_return(@detail, 1, 'Changed Mind', @rid, @rmsg);
SELECT @rid AS return_id, @rmsg AS message;
CALL sp_process_return(@detail, 50, 'Changed Mind', @rid2, @rmsg2);   -- more than sold -> trigger rejects
SELECT @rid2 AS return_id_should_be_null, @rmsg2 AS message;

-- TEST 4: reporting procedures ------------------------------------------
CALL sp_customer_summary(1082);
CALL sp_monthly_sales_report(2025, NULL);
CALL sp_monthly_sales_report(2025, 2);

-- TEST 5: materialise RFM segments ---------------------------------------
CALL sp_refresh_rfm_segments();
SELECT * FROM Customer_Segments ORDER BY monetary DESC LIMIT 5;
