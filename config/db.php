<?php
// One PDO connection per PostgreSQL role. Settings come from .env.
function env(string $key, string $default = ''): string {
    static $env = null;
    $env ??= is_file($f = __DIR__ . '/../.env') ? parse_ini_file($f, false, INI_SCANNER_RAW) : [];
    return $env[$key] ?? (getenv($key) ?: $default);
}

function db(string $role): PDO {
    static $pool = [];
    if (!in_array($role, ['auth', 'cashier', 'kitchen', 'owner'], true)) {
        throw new InvalidArgumentException('Unknown role');
    }
    if (!isset($pool[$role])) {
        $r = strtoupper($role);
        $dsn = sprintf('pgsql:host=%s;port=%s;dbname=%s',
            env('DB_HOST', 'localhost'), env('DB_PORT', '5432'), env('DB_NAME', 'nomi'));
        $pdo = new PDO($dsn, env("DB_{$r}_USER"), env("DB_{$r}_PASS"), [
            PDO::ATTR_ERRMODE => PDO::ERRMODE_EXCEPTION,
            PDO::ATTR_DEFAULT_FETCH_MODE => PDO::FETCH_ASSOC,
        ]);
        // daily reports depend on the session time zone
        $pdo->prepare("SELECT set_config('TimeZone', ?, false)")->execute([env('APP_TIMEZONE', 'Asia/Manila')]);
        $pool[$role] = $pdo;
    }
    return $pool[$role];
}
