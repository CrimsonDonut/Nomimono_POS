<?php
require __DIR__ . '/../../config/auth.php';

$actions = [
    'menu'        => ['SELECT * FROM fn_list_menu()'],
    'ingredients' => ['SELECT * FROM fn_list_ingredients()'],
    'recipe'      => ['SELECT * FROM fn_list_recipe(?)', ['item_id']],
    'addons'      => ['SELECT * FROM fn_list_addons()'],
    'discounts'   => ['SELECT * FROM fn_list_discounts()'],
    'users'       => ['SELECT * FROM fn_list_users()'],
    'expenses'    => ['SELECT * FROM fn_list_expenses(?,?)', ['from', 'to']],
    'item_cost'   => ['SELECT * FROM fn_item_cost()'],
    'best_sellers' => ['SELECT * FROM fn_best_sellers(?,?,COALESCE(?::int,10))', ['from', 'to', 'limit?']],
    'orders_page'  => ['SELECT * FROM fn_orders_page(?,?)', ['limit', 'offset']],
    'orders_count' => ['SELECT fn_orders_count() AS total'],
    'audit'       => ['SELECT * FROM fn_audit_report(?,?,?)', ['from', 'to', 'table?']],

    'menu_create'  => ['CALL sp_create_menu_item(?,?,?,?,NULL)', ['category_id', 'item_name', 'price', '@uid']],
    'menu_update'  => ['CALL sp_update_menu_item(?,?,?,?,?,?)', ['item_id', 'category_id', 'item_name', 'price', 'is_available', '@uid']],
    'menu_delete'  => ['CALL sp_delete_menu_item(?,?)', ['item_id', '@uid']],
    'addon_create' => ['CALL sp_create_addon(?,?,?,?,?,?,NULL)', ['category_id', 'addon_name', 'price', 'ingredient_id?', 'qty_used?', '@uid']],
    'addon_update' => ['CALL sp_update_addon(?,?,?,?)', ['addon_id', 'price', 'is_available', '@uid']],
    'recipe_set'    => ['CALL sp_set_recipe(?,?,?,?)', ['item_id', 'ingredient_id', 'qty_used', '@uid']],
    'recipe_remove' => ['CALL sp_remove_recipe_line(?,?,?)', ['item_id', 'ingredient_id', '@uid']],
    'discount_create' => ['CALL sp_create_discount(?,?,?,?,NULL)', ['@uid', 'name', 'type', 'value']],
    'discount_update' => ['CALL sp_update_discount(?,?,?,?,?)', ['discount_id', '@uid', 'name', 'value', 'is_active']],
    'discount_delete' => ['CALL sp_delete_discount(?,?)', ['discount_id', '@uid']],
    'ingredient_create' => ['CALL sp_create_ingredient(?,?,?,?,?,?,NULL)', ['name', 'unit', 'stock_qty?', 'reorder_level?', 'cost_per_unit?', '@uid']],
    'ingredient_update' => ['CALL sp_update_ingredient(?,?,?,?)', ['ingredient_id', 'reorder_level', 'cost_per_unit', '@uid']],
    'stock_in' => ['CALL sp_stock_in(?,?,?,?,?)', ['ingredient_id', 'quantity', 'unit_cost', 'supplier?', '@uid']],
    'waste'    => ['CALL sp_record_waste(?,?,?,?)', ['ingredient_id', 'quantity', 'cause', '@uid']],
    'count'    => ['CALL sp_count_stock(?,?,?)', ['ingredient_id', 'actual_qty', '@uid']],
    'expense_create' => ['CALL sp_create_expense(?,?,?,?,?,NULL)', ['@uid', 'category', 'description?', 'amount', 'expense_date?']],
    'expense_delete' => ['CALL sp_delete_expense(?,?)', ['expense_id', '@uid']],
    'user_create'     => ['CALL sp_create_user(?,?,?,?,?,NULL)', ['@uid', 'full_name', 'username', 'password', 'role']],
    'user_deactivate' => ['CALL sp_deactivate_user(?,?)', ['user_id', '@uid']],
];

foreach (['profit' => 'fn_profit_report', 'sales' => 'fn_sales_report', 'by_category' => 'fn_sales_by_category',
          'by_type' => 'fn_sales_by_order_type', 'by_payment' => 'fn_sales_by_payment', 'by_hour' => 'fn_sales_by_hour',
          'addon_sales' => 'fn_addon_sales', 'voided' => 'fn_voided_orders',
          'variance' => 'fn_stock_count_variance', 'cash_reports' => 'fn_cash_reports'] as $name => $fn) {
    $actions[$name] = ["SELECT * FROM $fn(?,?)", ['from', 'to']];
}

serve(['owner'], $actions);