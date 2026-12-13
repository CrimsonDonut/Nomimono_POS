<?php
// Staff login and logout. GET returns the current user and CSRF token.
require __DIR__ . '/../../config/auth.php';

try {
    $in = input();
    $post = $_SERVER['REQUEST_METHOD'] === 'POST';
    if ($post && ($in['action'] ?? '') === 'login') {
        $user = run(db('auth'), 'SELECT * FROM fn_login(?, ?)',
            [trim((string) ($in['username'] ?? '')), (string) ($in['password'] ?? '')])[0] ?? null;
        if (!$user) respond('Wrong username or password', 401);
        session_regenerate_id(true);
        $_SESSION['user'] = $user;
    } elseif ($post && ($in['action'] ?? '') === 'logout') {
        unset($_SESSION['user']);
        session_regenerate_id(true);
        $_SESSION['csrf'] = bin2hex(random_bytes(32));
    }
    respond(['user' => $_SESSION['user'] ?? null, 'csrf' => $_SESSION['csrf']]);
} catch (Throwable $e) {
    fail($e);
}
