-- =====================================================================
-- triggers/create_triggers.sql
-- Business rules enforced INSIDE the database, whichever application
-- writes the data.  Run AFTER insert_data.sql (otherwise the bulk load
-- would fire them).
--
--  1. trg_block_discontinued_sale   BEFORE INSERT Order_Details
--  2. trg_reduce_stock_after_sale   AFTER  INSERT Order_Details
--  3. trg_restore_stock_on_cancel   AFTER  UPDATE Orders
--  4. trg_validate_return           BEFORE INSERT Returns
--  5. trg_product_price_audit       AFTER  UPDATE Products
--  6. trg_protect_completed_orders  BEFORE DELETE Orders
--
-- Concepts: BEFORE vs AFTER triggers, NEW / OLD row values, SIGNAL for
-- custom errors (SQLSTATE '45000'), audit tables.
-- Interview tip: triggers are powerful but "invisible" - keep them few,
-- simple and documented; heavy logic belongs in stored procedures.
-- =====================================================================
USE retail_bi;

-- Audit table written by trigger 5
DROP TABLE IF EXISTS Product_Price_Audit;
CREATE TABLE Product_Price_Audit (
    audit_id   INT UNSIGNED  NOT NULL AUTO_INCREMENT,
    product_id INT UNSIGNED  NOT NULL,
    old_price  DECIMAL(10,2) NOT NULL,
    new_price  DECIMAL(10,2) NOT NULL,
    changed_at DATETIME      NOT NULL DEFAULT CURRENT_TIMESTAMP,
    changed_by VARCHAR(100)  NOT NULL,
    PRIMARY KEY (audit_id),
    CONSTRAINT fk_audit_product FOREIGN KEY (product_id) REFERENCES Products (product_id)
) ENGINE = InnoDB;

DELIMITER $$

-- 1) Discontinued products cannot be sold ------------------------------
DROP TRIGGER IF EXISTS trg_block_discontinued_sale$$
CREATE TRIGGER trg_block_discontinued_sale
BEFORE INSERT ON Order_Details
FOR EACH ROW
BEGIN
    DECLARE v_active TINYINT(1);
    SELECT is_active INTO v_active FROM Products WHERE product_id = NEW.product_id;
    IF v_active = 0 THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Product is discontinued and cannot be sold';
    END IF;
END$$

-- 2) Every sold line reduces stock in the selling store -------------------
--    If stock would go below zero the CHECK constraint chk_inventory_qty
--    fails and the whole INSERT is rolled back (no overselling).
DROP TRIGGER IF EXISTS trg_reduce_stock_after_sale$$
CREATE TRIGGER trg_reduce_stock_after_sale
AFTER INSERT ON Order_Details
FOR EACH ROW
BEGIN
    UPDATE Inventory i
    JOIN   Orders o ON o.store_id = i.store_id
    SET    i.quantity_on_hand = i.quantity_on_hand - NEW.quantity
    WHERE  o.order_id = NEW.order_id
      AND  i.product_id = NEW.product_id;
END$$

-- 3) Cancelling an order puts the goods back on the shelf ---------------
--    (applies to orders created AFTER the triggers were installed)
DROP TRIGGER IF EXISTS trg_restore_stock_on_cancel$$
CREATE TRIGGER trg_restore_stock_on_cancel
AFTER UPDATE ON Orders
FOR EACH ROW
BEGIN
    IF OLD.order_status <> 'Cancelled' AND NEW.order_status = 'Cancelled' THEN
        UPDATE Inventory i
        JOIN   Order_Details d ON d.product_id = i.product_id
        SET    i.quantity_on_hand = i.quantity_on_hand + d.quantity
        WHERE  d.order_id = NEW.order_id
          AND  i.store_id = NEW.store_id;
    END IF;
END$$

-- 4) Return validation --------------------------------------------------
DROP TRIGGER IF EXISTS trg_validate_return$$
CREATE TRIGGER trg_validate_return
BEFORE INSERT ON Returns
FOR EACH ROW
BEGIN
    DECLARE v_sold     INT;
    DECLARE v_returned INT;
    DECLARE v_status   VARCHAR(12);
    DECLARE v_odate    DATE;

    SELECT d.quantity, o.order_status, DATE(o.order_date)
      INTO v_sold, v_status, v_odate
      FROM Order_Details d
      JOIN Orders o ON o.order_id = d.order_id
     WHERE d.order_detail_id = NEW.order_detail_id;

    SELECT COALESCE(SUM(quantity_returned), 0) INTO v_returned
      FROM Returns
     WHERE order_detail_id = NEW.order_detail_id AND return_status <> 'Rejected';

    IF v_status <> 'Completed' THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Only completed orders can be returned';
    ELSEIF NEW.return_date < v_odate THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Return date cannot be before the order date';
    ELSEIF NEW.quantity_returned + v_returned > v_sold THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Returned quantity exceeds the quantity sold';
    END IF;
END$$

-- 5) Price-change audit trail --------------------------------------------
DROP TRIGGER IF EXISTS trg_product_price_audit$$
CREATE TRIGGER trg_product_price_audit
AFTER UPDATE ON Products
FOR EACH ROW
BEGIN
    IF OLD.unit_price <> NEW.unit_price THEN
        INSERT INTO Product_Price_Audit (product_id, old_price, new_price, changed_by)
        VALUES (OLD.product_id, OLD.unit_price, NEW.unit_price, CURRENT_USER());
    END IF;
END$$

-- 6) Completed orders are financial records - they cannot be deleted ------
DROP TRIGGER IF EXISTS trg_protect_completed_orders$$
CREATE TRIGGER trg_protect_completed_orders
BEFORE DELETE ON Orders
FOR EACH ROW
BEGIN
    IF OLD.order_status = 'Completed' THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Completed orders cannot be deleted - cancel them instead';
    END IF;
END$$

DELIMITER ;

SELECT TRIGGER_NAME, EVENT_MANIPULATION AS event, EVENT_OBJECT_TABLE AS on_table, ACTION_TIMING AS timing
FROM   information_schema.TRIGGERS
WHERE  TRIGGER_SCHEMA = 'retail_bi'
ORDER BY EVENT_OBJECT_TABLE, ACTION_TIMING;
