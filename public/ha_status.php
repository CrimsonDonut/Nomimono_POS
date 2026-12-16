<?php
// Shows which DB server the app is connected to. Use it to watch the failover.
require __DIR__ . '/../config/db.php';
header('Content-Type: application/json');
$host = active_db_host('auth');
if ($host === null) {
    http_response_code(503);
    echo json_encode(['status' => 'down', 'message' => 'No writable database server available.']);
} else {
    echo json_encode(['status' => 'up', 'writable_server' => $host]);
}
