-- =====================================================================
-- NOMI live demo: one section per rubric item.
-- Run in psql as a superuser:  psql -d nomi -f nomi_demo.sql
-- (Expected errors are part of the demo, so ON_ERROR_STOP is off.)
-- =====================================================================
\set ON_ERROR_STOP off
\pset pager off
\timing off

\echo
\echo '=== 1. generate_series(): row counts ==='
SELECT 'orders' AS table_name, count(*) FROM orders
UNION ALL SELECT 'order_items', count(*) FROM order_items
UNION ALL SELECT 'order_item_addons', count(*) FROM order_item_addons
UNION ALL SELECT 'payments', count(*) FROM payments;

-- ---------------------------------------------------------------------
\echo
\echo '=== 2. INDEXES: before / after (look at "Execution Time" and the scan type) ==='
\echo '--- 2a. all lines of one menu item (foreign key index)'
DROP INDEX idx_order_items_item;
EXPLAIN (ANALYZE, COSTS OFF, TIMING OFF, SUMMARY ON)
  SELECT count(*), sum(quantity) FROM order_items WHERE item_id = 7;
CREATE INDEX idx_order_items_item ON order_items (item_id);
ANALYZE order_items;
EXPLAIN (ANALYZE, COSTS OFF, TIMING OFF, SUMMARY ON)
  SELECT count(*), sum(quantity) FROM order_items WHERE item_id = 7;

\echo '--- 2b. search a customer name (trigram index)'
DROP INDEX idx_orders_customer_trgm;
EXPLAIN (ANALYZE, COSTS OFF, TIMING OFF, SUMMARY ON)
  SELECT order_id FROM orders WHERE customer_name ILIKE '%Customer 99999%';
CREATE INDEX idx_orders_customer_trgm ON orders USING gin (customer_name gin_trgm_ops);
EXPLAIN (ANALYZE, COSTS OFF, TIMING OFF, SUMMARY ON)
  SELECT order_id FROM orders WHERE customer_name ILIKE '%Customer 99999%';

\echo '--- 2c. daily sales for the last 30 days (partial covering index)'
EXPLAIN (ANALYZE, COSTS OFF, TIMING OFF, SUMMARY ON)
  SELECT * FROM fn_sales_report(current_date - 30, current_date);

-- ---------------------------------------------------------------------
\echo
\echo '=== 3. FUNCTIONS for data retrieval ==='
\timing on
SELECT * FROM fn_get_menu(1);                              -- menu by category
SELECT * FROM fn_search_menu('latte');                     -- search
SELECT * FROM fn_get_addons(3);                            -- add-ons for Cafe Latte
SELECT * FROM fn_sales_report(current_date - 6, current_date);   -- report
SELECT * FROM fn_best_sellers(current_date - 30, current_date, 5);
SELECT * FROM fn_addon_sales(current_date - 30, current_date);
SELECT * FROM fn_profit_report(current_date - 30, current_date); -- calculation
SELECT * FROM fn_search_orders('Customer 4242', NULL, NULL, NULL, 5);  -- filter on 1M rows
SELECT * FROM fn_low_stock();
\timing off

-- ---------------------------------------------------------------------
\echo
\echo '=== 4. STORED PROCEDURES (create / update / delete) ==='
\echo '--- 4a. cashier (user 2) creates a walk-in order: 2 lattes with an extra shot each + 1 warm croissant'
CALL sp_create_order(2, 'dine_in', NULL, NULL, 0,
  '[{"item_id":3,"quantity":2,"notes":"less sugar","addons":[{"addon_id":1,"quantity":1}]},
    {"item_id":10,"quantity":1,"addons":[{"addon_id":7}]}]'::jsonb,
  NULL, NULL, NULL) \gset
\echo 'new order id:' :p_order_id
SELECT * FROM fn_order_details(:p_order_id);
SELECT order_id, status, is_confirmed, total_amount FROM orders WHERE order_id = :p_order_id;

\echo '--- 4b. validation and exception handling'
CALL sp_create_order(2, 'dine_in', NULL, NULL, 0, '[{"item_id":3,"quantity":0}]'::jsonb, NULL, NULL, NULL);
CALL sp_create_order(2, 'dine_in', NULL, NULL, 0, '[{"item_id":3,"quantity":1,"addons":[{"addon_id":8}]}]'::jsonb, NULL, NULL, NULL);
CALL sp_create_order(4, 'dine_in', NULL, NULL, 0, '[{"item_id":3,"quantity":1}]'::jsonb, NULL, NULL, NULL);  -- kitchen user not allowed

\echo '--- 4c. payment: underpaid is rejected, then cash with change'
CALL sp_record_payment(:p_order_id, 2, 'cash', 100, NULL, NULL);
CALL sp_record_payment(:p_order_id, 2, 'cash', 1000, NULL, NULL);
SELECT order_id, method, amount_paid, change_given, status FROM payments WHERE order_id = :p_order_id;
CALL sp_record_payment(:p_order_id, 2, 'cash', 1000, NULL, NULL);     -- already paid

\echo '--- 4d. offline sync is safe to repeat (same client_uuid returns the same order)'
CALL sp_create_order(2, 'takeout', NULL, NULL, 0, '[{"item_id":2,"quantity":1}]'::jsonb,
     'aaaaaaaa-0000-4000-8000-000000000001', now() - interval '20 minutes', NULL) \gset
\echo 'first sync order id:' :p_order_id
CALL sp_create_order(2, 'takeout', NULL, NULL, 0, '[{"item_id":2,"quantity":1}]'::jsonb,
     'aaaaaaaa-0000-4000-8000-000000000001', now() - interval '20 minutes', NULL);

\echo '--- 4e. online pickup order: website > payment > cashier confirms'
CALL sp_create_pickup_order('Ana Lopez', '09171234567', now() + interval '1 hour',
  '[{"item_id":5,"quantity":1,"addons":[{"addon_id":2}]}]'::jsonb, NULL) \gset
\echo 'pickup order id:' :p_order_id
CALL sp_confirm_online_order(:p_order_id, 2);                              -- not paid yet -> rejected
CALL sp_record_online_payment(:p_order_id, 'gcash', 'GC-20261213-0001');
SELECT * FROM fn_pending_online_orders();
CALL sp_confirm_online_order(:p_order_id, 2);
SELECT * FROM fn_check_order_status(:p_order_id, '09171234567');

\echo '--- 4f. kitchen queue and status flow'
SELECT order_id, order_type, status, items FROM fn_kitchen_queue();
CALL sp_update_order_status(:p_order_id, 'preparing', 4);
CALL sp_update_order_status(:p_order_id, 'ready', 4);
CALL sp_update_order_status(:p_order_id, 'completed', 4);

\echo '--- 4g. owner (user 1): create, update, delete'
CALL sp_create_menu_item(3, 'Ensaymada', 75, 1, NULL) \gset
\echo 'new item id:' :p_item_id
CALL sp_update_menu_item(:p_item_id, 3, 'Ensaymada Special', 85, true, 1);
CALL sp_delete_menu_item(:p_item_id, 1);                 -- never sold: really deleted
CALL sp_delete_menu_item(3, 1);                          -- has sales: hidden instead
SELECT item_name, is_available FROM menu_items WHERE item_id = 3;
CALL sp_update_menu_item(3, 1, 'Cafe Latte', 130, true, 1);
CALL sp_create_expense(1, 'Supplies', 'Paper cups', 850.00, current_date, NULL);
CALL sp_create_expense(1, 'Supplies', 'Future expense', 100, current_date + 5, NULL);   -- rejected
CALL sp_restock_ingredient(1, 2000, 1);
CALL sp_record_waste(2, 99999999, 4);                    -- more than stock: rejected

-- ---------------------------------------------------------------------
\echo
\echo '=== 6. TRIGGERS ==='
\echo '--- 6a. automatic totals: 2 x (130 + 30 extra shot) + 95 = 415 (no discount)'
SELECT total_amount FROM orders WHERE order_id = (SELECT max(order_id) FROM orders WHERE order_type = 'dine_in' AND client_uuid IS NOT NULL AND created_at > now() - interval '5 minutes' AND status = 'pending');

\echo '--- 6b. stock deduction + inventory log for the first demo order (espresso beans: 2 lattes x 18g + 2 extra shots x 18g = 72g)'
SELECT i.ingredient_name, l.log_type, l.quantity, l.order_id
FROM inventory_logs l JOIN ingredients i USING (ingredient_id)
WHERE l.order_id = (SELECT min(order_id) FROM orders WHERE created_at > now() - interval '5 minutes')
ORDER BY i.ingredient_name;

\echo '--- 6c. low-stock alert fires when an ingredient crosses its reorder level'
UPDATE ingredients SET stock_qty = reorder_level + 20 WHERE ingredient_name = 'Espresso beans';
CALL sp_create_order(2, 'takeout', NULL, NULL, 0,
  '[{"item_id":3,"quantity":2,"addons":[{"addon_id":1}]}]'::jsonb, NULL, NULL, NULL) \gset
SELECT * FROM fn_low_stock();

\echo '--- 6d. status guard: skipping a step / changing a finished order is blocked'
CALL sp_update_order_status(:p_order_id, 'completed', 4);   -- pending -> completed not allowed
CALL sp_update_order_status(:p_order_id, 'preparing', 4);
CALL sp_update_order_status(:p_order_id, 'ready', 4);
CALL sp_update_order_status(:p_order_id, 'completed', 4);
CALL sp_cancel_order(:p_order_id, 2);                        -- already completed

\echo '--- 6e. cancelling a confirmed order puts the ingredients back'
CALL sp_create_order(2, 'takeout', NULL, NULL, 0,
  '[{"item_id":1,"quantity":3}]'::jsonb, NULL, NULL, NULL) \gset
SELECT stock_qty AS beans_after_sale FROM ingredients WHERE ingredient_name = 'Espresso beans';
CALL sp_cancel_order(:p_order_id, 2);
SELECT stock_qty AS beans_after_cancel FROM ingredients WHERE ingredient_name = 'Espresso beans';

\echo '--- 6f. audit log (who changed what)'
SELECT * FROM fn_audit_report(current_date, current_date, NULL, 12);

-- ---------------------------------------------------------------------
\echo
\echo '=== 5. ROLES: GRANT / REVOKE (least privilege) ==='
\echo '--- cashier_user: no direct table access'
SET ROLE cashier_user;
SELECT count(*) FROM orders;
INSERT INTO menu_items (category_id, item_name, price) VALUES (1, 'Hack', 1);
SELECT * FROM fn_search_menu('latte');                       -- allowed
SELECT * FROM fn_sales_report(current_date, current_date);   -- owner only
CALL sp_create_menu_item(1, 'Hack', 1, 2, NULL);             -- owner only
RESET ROLE;

\echo '--- kitchen_user: queue only'
SET ROLE kitchen_user;
SELECT count(*) FROM fn_kitchen_queue();
CALL sp_create_order(4, 'dine_in', NULL, NULL, 0, '[{"item_id":1,"quantity":1}]'::jsonb, NULL, NULL, NULL);
RESET ROLE;

\echo '--- web_app (customer website): menu + pickup ordering only'
SET ROLE web_app;
SELECT count(*) FROM fn_get_menu();
SELECT * FROM fn_get_store_info();
SELECT * FROM fn_kitchen_queue();
SELECT * FROM users;
RESET ROLE;

\echo '--- owner_user: reports allowed, still no raw table access'
SET ROLE owner_user;
SELECT * FROM fn_profit_report(current_date - 7, current_date);
SELECT count(*) FROM payments;
RESET ROLE;

\echo '--- login check (auth_app)'
SET ROLE auth_app;
SELECT * FROM fn_login('cashier1', 'Cashier#1234');
SELECT * FROM fn_login('cashier1', 'wrong-password');
RESET ROLE;
