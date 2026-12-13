-- =====================================================================
-- NOMI seed: reference data + 1,000,000 orders using generate_series()
-- Run AFTER nomi_v3.sql, as a superuser, BEFORE the presentation.
-- Takes about 1.5 to 3 minutes. Safe to re-run (it empties the tables first).
-- Demo logins (app level):  owner1 / Owner#1234   cashier1 / Cashier#1234
--                           cashier2 / Cashier#1234   kitchen1 / Kitchen#1234
-- =====================================================================
\set ON_ERROR_STOP on
\timing on

TRUNCATE audit_logs, inventory_logs, payments, order_item_addons, order_items, orders,
         expenses, recipes, addons, promotions, store_settings, ingredients,
         menu_items, categories, users RESTART IDENTITY CASCADE;

-- Bulk load: skip triggers (audit/totals/stock) for speed. Totals are computed
-- below with set-based SQL, so the data stays consistent.
SET session_replication_role = replica;

-- ---------- reference data ------------------------------------------------
INSERT INTO users (full_name, username, password_hash, role) VALUES
 ('Maria Santos',  'owner1',   crypt('Owner#1234',   gen_salt('bf')), 'owner'),     -- id 1
 ('Carla Reyes',   'cashier1', crypt('Cashier#1234', gen_salt('bf')), 'cashier'),   -- id 2
 ('Dan Cruz',      'cashier2', crypt('Cashier#1234', gen_salt('bf')), 'cashier'),   -- id 3
 ('Ken Dizon',     'kitchen1', crypt('Kitchen#1234', gen_salt('bf')), 'kitchen');   -- id 4

INSERT INTO categories (category_name) VALUES ('Coffee'), ('Non-Coffee'), ('Pastries'), ('Meals');

INSERT INTO menu_items (category_id, item_name, price) VALUES
 (1,'Espresso',90), (1,'Americano',110), (1,'Cafe Latte',130), (1,'Cappuccino',130),
 (1,'Spanish Latte',150), (1,'Caramel Macchiato',160),
 (2,'Matcha Latte',150), (2,'Hot Chocolate',130), (2,'Iced Tea',90),
 (3,'Croissant',95), (3,'Blueberry Muffin',85), (3,'Cheesecake Slice',140),
 (4,'Chicken Sandwich',180), (4,'Tuna Pasta',210), (4,'Beef Rice Bowl',230);

INSERT INTO ingredients (ingredient_name, unit, stock_qty, reorder_level, cost_per_unit) VALUES
 ('Espresso beans','g',8000,1000,0.8000), ('Fresh milk','ml',30000,4000,0.0800),
 ('Oat milk','ml',8000,1500,0.2000),      ('Sugar syrup','ml',6000,800,0.0600),
 ('Caramel sauce','ml',4000,500,0.1200),  ('Matcha powder','g',1500,200,2.5000),
 ('Chocolate powder','g',3000,400,0.4000),('Tea concentrate','ml',10000,1500,0.0400),
 ('Croissant (ready)','pcs',120,30,28.0000), ('Muffin (ready)','pcs',100,25,22.0000),
 ('Cheesecake slice (ready)','pcs',60,15,45.0000), ('Chicken fillet','g',9000,1500,0.3500),
 ('Bread','pcs',150,40,6.0000), ('Pasta','g',8000,1200,0.1000),
 ('Tuna','g',4000,600,0.3000), ('Beef strips','g',8000,1200,0.5000), ('Rice','g',25000,3000,0.0400);

INSERT INTO recipes (item_id, ingredient_id, qty_used)
SELECT m.item_id, i.ingredient_id, v.q
FROM (VALUES
 ('Espresso','Espresso beans',18), ('Americano','Espresso beans',18),
 ('Cafe Latte','Espresso beans',18), ('Cafe Latte','Fresh milk',200),
 ('Cappuccino','Espresso beans',18), ('Cappuccino','Fresh milk',150),
 ('Spanish Latte','Espresso beans',18), ('Spanish Latte','Fresh milk',180), ('Spanish Latte','Sugar syrup',20),
 ('Caramel Macchiato','Espresso beans',18), ('Caramel Macchiato','Fresh milk',180), ('Caramel Macchiato','Caramel sauce',20),
 ('Matcha Latte','Matcha powder',8), ('Matcha Latte','Fresh milk',200),
 ('Hot Chocolate','Chocolate powder',30), ('Hot Chocolate','Fresh milk',220),
 ('Iced Tea','Tea concentrate',120), ('Iced Tea','Sugar syrup',20),
 ('Croissant','Croissant (ready)',1), ('Blueberry Muffin','Muffin (ready)',1),
 ('Cheesecake Slice','Cheesecake slice (ready)',1),
 ('Chicken Sandwich','Chicken fillet',120), ('Chicken Sandwich','Bread',2),
 ('Tuna Pasta','Pasta',150), ('Tuna Pasta','Tuna',60),
 ('Beef Rice Bowl','Beef strips',120), ('Beef Rice Bowl','Rice',200)
) AS v(item, ing, q)
JOIN menu_items m ON m.item_name = v.item
JOIN ingredients i ON i.ingredient_name = v.ing;

INSERT INTO addons (category_id, addon_name, price, ingredient_id, qty_used) VALUES
 (1,'Extra shot',30,(SELECT ingredient_id FROM ingredients WHERE ingredient_name='Espresso beans'),18),
 (1,'Oat milk',40,(SELECT ingredient_id FROM ingredients WHERE ingredient_name='Oat milk'),150),
 (1,'Vanilla syrup',25,(SELECT ingredient_id FROM ingredients WHERE ingredient_name='Sugar syrup'),15),
 (1,'Whipped cream',25,NULL,0),
 (2,'Oat milk',40,(SELECT ingredient_id FROM ingredients WHERE ingredient_name='Oat milk'),150),
 (2,'Whipped cream',25,NULL,0),
 (3,'Warm up',0,NULL,0),
 (4,'Extra rice',30,(SELECT ingredient_id FROM ingredients WHERE ingredient_name='Rice'),100),
 (4,'Extra sauce',15,NULL,0);

INSERT INTO promotions (title, description, discount_type, discount_value, start_date, end_date, created_by) VALUES
 ('Merienda Combo','10% off pastry + drink after 2 PM','percent',10, current_date - 30, current_date + 60, 1),
 ('Rainy Day Special','P20 off any hot drink','fixed',20, current_date - 10, current_date + 20, 1);

INSERT INTO store_settings (store_id, hours, address, map_link, updated_by) VALUES
 (1,'Mon-Sun 7:00 AM - 9:00 PM','NOMIMONO Cafe, Batangas (sample address)','https://maps.example.com/nomimono',1);

-- add-on lookup used to generate consistent add-on lines (about 30% of lines get one)
CREATE TEMP TABLE tmp_addon_map AS
SELECT category_id, addon_id, price,
       (row_number() OVER (PARTITION BY category_id ORDER BY addon_id) - 1) AS idx,
       count(*) OVER (PARTITION BY category_id) AS cnt
FROM addons;

-- ---------- 1) 1,000,000 orders ----------------------------------------
-- ~1,370 orders/day over 730 days, 07:00-21:00, oldest first.
INSERT INTO orders (order_id, client_uuid, user_id, order_type, customer_name, customer_contact,
                    pickup_time, status, is_confirmed, confirmed_by_user_id, confirmed_at,
                    discount_amount, total_amount, created_at, synced_at)
SELECT g, gen_random_uuid(), cashier,
       otype,
       CASE WHEN otype = 'pickup' THEN 'Customer ' || g END,
       CASE WHEN otype = 'pickup' THEN '09' || lpad(((g::BIGINT * 7919) % 1000000000)::TEXT, 9, '0') END,
       CASE WHEN otype = 'pickup' THEN ts + interval '30 minutes' END,
       CASE WHEN r2 < 0.02 THEN 'cancelled' ELSE 'completed' END,
       TRUE, cashier, ts + interval '1 minute',
       CASE WHEN r3 < 0.05 THEN (ARRAY[20, 50, 100])[1 + floor(random() * 3)::INT] ELSE 0 END,
       0, ts, ts + interval '1 second'
FROM (
    SELECT g,
           CASE WHEN g % 2 = 0 THEN 2 ELSE 3 END                       AS cashier,
           CASE WHEN r1 < 0.50 THEN 'dine_in' WHEN r1 < 0.80 THEN 'takeout' ELSE 'pickup' END AS otype,
           r2, r3,
           (((current_date - 730 + ((g - 1) / 1370)) + time '07:00') + random() * interval '14 hours')::timestamptz AS ts
    FROM (SELECT g, random() AS r1, random() AS r2, random() AS r3 FROM generate_series(1, 1000000) g) x
) y;

-- ---------- 2) order lines: 1-3 per order (~2,000,000 rows) ---------------
INSERT INTO order_items (order_item_id, order_id, item_id, quantity, unit_price, notes, line_total)
SELECT (o.order_id - 1) * 3 + n, o.order_id, m.item_id,
       1 + ((o.order_id + n) % 3),
       m.price,
       CASE WHEN (o.order_id + n) % 17 = 0 THEN 'less sugar' WHEN (o.order_id + n) % 23 = 0 THEN 'no ice' END,
       (1 + ((o.order_id + n) % 3)) * (m.price + COALESCE(ad.price, 0))
FROM orders o
CROSS JOIN LATERAL generate_series(1, 1 + (o.order_id % 3)) AS n
JOIN menu_items m ON m.item_id = 1 + ((o.order_id * 7 + n * 13) % 15)
LEFT JOIN tmp_addon_map ad
       ON ad.category_id = m.category_id
      AND ad.idx = (o.order_id + n) % ad.cnt
      AND (o.order_id + n) % 10 < 3;

-- ---------- 3) add-ons (same rule as above, so line totals match) ---------
INSERT INTO order_item_addons (order_item_id, addon_id, quantity, unit_price)
SELECT oi.order_item_id, ad.addon_id, 1, ad.price
FROM order_items oi
JOIN menu_items m ON m.item_id = oi.item_id
JOIN tmp_addon_map ad
  ON ad.category_id = m.category_id
 AND ad.idx = (oi.order_id + (oi.order_item_id - (oi.order_id - 1) * 3)) % ad.cnt
WHERE (oi.order_id + (oi.order_item_id - (oi.order_id - 1) * 3)) % 10 < 3;

-- ---------- 4) order totals from the lines ---------------------------------
UPDATE orders o
   SET total_amount = GREATEST(s.total - o.discount_amount, 0)
  FROM (SELECT order_id, SUM(line_total) AS total FROM order_items GROUP BY order_id) s
 WHERE s.order_id = o.order_id;

-- ---------- 5) one payment per completed order (~980,000 rows) -------------
INSERT INTO payments (order_id, method, amount_paid, change_given, status, provider_ref, paid_at)
SELECT p.order_id, p.method,
       CASE WHEN p.method = 'cash' THEN ceil(p.total_amount / 50.0) * 50 ELSE p.total_amount END,
       CASE WHEN p.method = 'cash' THEN ceil(p.total_amount / 50.0) * 50 - p.total_amount ELSE 0 END,
       'paid',
       CASE WHEN p.method <> 'cash' THEN 'REF' || lpad(p.order_id::TEXT, 9, '0') END,
       p.created_at + interval '2 minutes'
FROM (
    SELECT o.order_id, o.total_amount, o.created_at,
           CASE WHEN o.order_type = 'pickup' THEN (ARRAY['gcash','maya','card'])[1 + o.order_id % 3]
                WHEN o.order_id % 20 < 12 THEN 'cash'
                WHEN o.order_id % 20 < 17 THEN 'gcash'
                WHEN o.order_id % 20 < 18 THEN 'maya' ELSE 'card' END AS method
    FROM orders o WHERE o.status = 'completed'
) p;

-- ---------- 6) restocks and expenses --------------------------------------
INSERT INTO inventory_logs (ingredient_id, user_id, log_type, quantity, created_at)
SELECT 1 + (g % 17), 1, 'restock', (50 + (g % 10) * 50),
       now() - (g % 730) * interval '1 day'
FROM generate_series(1, 3000) g;

INSERT INTO expenses (user_id, category, description, amount, expense_date)
SELECT 1, c.cat, c.cat || ' - ' || to_char(d, 'Mon YYYY'), c.amt, d::date
FROM generate_series(date_trunc('month', current_date) - interval '23 months',
                     date_trunc('month', current_date), interval '1 month') d
CROSS JOIN (VALUES ('Rent', 18000.00), ('Utilities', 6500.00), ('Wages', 42000.00),
                   ('Supplies', 5200.00), ('Marketing', 2500.00)) AS c(cat, amt)
WHERE d::date <= current_date;

-- make two ingredients low so the low-stock alert has something to show
UPDATE ingredients SET stock_qty = reorder_level - 100 WHERE ingredient_name = 'Oat milk';
UPDATE ingredients SET stock_qty = reorder_level - 2   WHERE ingredient_name = 'Croissant (ready)';

-- ---------- finish ----------------------------------------------------------
SELECT setval(pg_get_serial_sequence('orders','order_id'),               (SELECT max(order_id) FROM orders));
SELECT setval(pg_get_serial_sequence('order_items','order_item_id'),     (SELECT max(order_item_id) FROM order_items));
SELECT setval(pg_get_serial_sequence('order_item_addons','order_item_addon_id'), (SELECT max(order_item_addon_id) FROM order_item_addons));

RESET session_replication_role;
ANALYZE;

SELECT 'orders' AS table_name, count(*) AS rows FROM orders
UNION ALL SELECT 'order_items', count(*) FROM order_items
UNION ALL SELECT 'order_item_addons', count(*) FROM order_item_addons
UNION ALL SELECT 'payments', count(*) FROM payments
UNION ALL SELECT 'inventory_logs', count(*) FROM inventory_logs
UNION ALL SELECT 'expenses', count(*) FROM expenses;
