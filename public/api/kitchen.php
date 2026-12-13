<?php
// Order queue and status updates. Cashiers use 'status' to release orders.
require __DIR__ . '/../../config/auth.php';

serve(['kitchen', 'cashier', 'owner'], [
    'queue'  => ['SELECT * FROM fn_kitchen_queue()'],
    'order'  => ['SELECT * FROM fn_order_details(?)', ['order_id']],
    'status' => ['CALL sp_update_order_status(?,?,?)', ['order_id', 'status', '@uid']],
]);
