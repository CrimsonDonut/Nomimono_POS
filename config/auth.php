<?php
// Session, role guards, CSRF and the shared JSON action runner.
require_once __DIR__ . '/db.php';

session_start(['cookie_httponly' => true, 'cookie_samesite' => 'Lax', 'use_strict_mode' => true,
    'cookie_secure' => !empty($_SERVER['HTTPS'])]);
$_SESSION['csrf'] ??= bin2hex(random_bytes(32));

function respond($data, int $code = 200): never {
    http_response_code($code);
    header('Content-Type: application/json');
    header('Cache-Control: no-store');
    echo json_encode($code < 400 ? ['ok' => true, 'data' => $data] : ['ok' => false, 'error' => $data]);
    exit;
}

// Use at the top of pages: require_page('cashier', 'owner');
function require_page(string ...$roles): void {
    if (!in_array($_SESSION['user']['role'] ?? null, $roles, true)) {
        header('Location: index.php');
        exit;
    }
}

// Message that is safe to show the user, or null
function db_message(Throwable $e): ?string {
    $safe = $e instanceof PDOException && preg_match('/^(P0001|22|23|42501|28000)/', (string) $e->getCode());
    return $safe && preg_match('/ERROR:\s*(.+)/', $e->getMessage(), $m) ? $m[1] : null;
}

function fail(Throwable $e): never {
    if ($msg = db_message($e)) {
        respond($msg, ['42501' => 403, '28000' => 401][$e->getCode()] ?? 422);
    }
    error_log((string) $e);
    respond('Server error', 500);
}

function input(): array {
    if ($_SERVER['REQUEST_METHOD'] !== 'POST') return $_GET;
    if (!hash_equals($_SESSION['csrf'], $_SERVER['HTTP_X_CSRF_TOKEN'] ?? '')) respond('Invalid CSRF token', 403);
    $raw = file_get_contents('php://input');
    $body = json_decode($raw, true);
    if (!is_array($body)) {
        $body = $_POST;
    }
    return (is_array($body) ? $body : []) + $_GET;
}

function run(PDO $pdo, string $sql, array $params = []): array {
    $st = $pdo->prepare($sql);
    $st->execute(array_map(fn($v) => is_bool($v) ? ($v ? 't' : 'f') : (is_array($v) ? json_encode($v) : $v), $params));
    return $st->columnCount() ? $st->fetchAll() : [];
}

// '@uid' = signed-in user; trailing '?' = optional field
function args(array $names, array $in): array {
    return array_map(function ($name) use ($in) {
        if ($name === '@uid') return $_SESSION['user']['user_id'];
        $key = rtrim($name, '?');
        $v = $in[$key] ?? null;
        if (($v === null || $v === '') && $key === $name) respond("Missing field: $key", 422);
        return $v === '' ? null : $v;
    }, $names);
}

function require_post(): void {
    if ($_SERVER['REQUEST_METHOD'] !== 'POST') respond('Use POST', 405);
}

// $actions: name => [sql, fields] or function (PDO $pdo, array $in)
function serve(array $roles, array $actions): never {
    try {
        $user = $_SESSION['user'] ?? null;
        if (!$user) respond('Please sign in', 401);
        if (!in_array($user['role'], $roles, true)) respond('Not allowed', 403);
        $in = input();
        $action = $actions[$in['action'] ?? ''] ?? null;
        if (!$action) respond('Unknown action', 404);
        $pdo = db($user['role']);
        if ($action instanceof Closure) respond($action($pdo, $in));
        [$sql, $fields] = $action + [1 => []];
        if (str_starts_with($sql, 'CALL')) require_post();
        respond(run($pdo, $sql, args($fields, $in)));
    } catch (Throwable $e) {
        fail($e);
    }
}
