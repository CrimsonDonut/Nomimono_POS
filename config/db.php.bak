<?php

function env(string $key, string $default = ''): string {
    static $env = null;
    if ($env === null) {
        $f = __DIR__ . '/../.env';
        $env = is_file($f) ? parse_ini_file($f, false, INI_SCANNER_RAW) : [];
    }
    if (array_key_exists($key, $env) && $env[$key] !== '') {
        return (string) $env[$key];
    }
    $val = getenv($key);
    return ($val !== false && $val !== '') ? (string) $val : $default;
}

function db(string $role = 'cashier'): PDO {
    static $pool = [];
    static $activeHostByRole = [];

    $allowed = ['auth', 'cashier', 'kitchen', 'owner'];
    if (!in_array($role, $allowed, true)) {
        throw new InvalidArgumentException('Unknown role');
    }

    if (!isset($pool[$role])) {
        $r = strtoupper($role);
        $rawHosts = env('DB_HOSTS', env('DB_HOST', '127.0.0.1'));
        $rawHosts = str_ireplace('localhost', '127.0.0.1', $rawHosts);
        $hosts = array_values(array_filter(array_map('trim', explode(',', $rawHosts))));
        $port = env('DB_PORT', '5432');
        $dbname = env('DB_NAME', 'nomi');
        $user = env("DB_{$r}_USER", env('DB_USER', 'nomi_app'));
        $password = env("DB_{$r}_PASS", env('DB_PASS', '122005'));

        $pdo = null;
        $lastError = null;

        foreach ($hosts as $host) {
            try {
                $dsn = sprintf(
                    'pgsql:host=%s;port=%s;dbname=%s;connect_timeout=1',
                    $host,
                    $port,
                    $dbname
                );
                $pdo = new PDO($dsn, $user, $password, [
                    PDO::ATTR_ERRMODE => PDO::ERRMODE_EXCEPTION,
                    PDO::ATTR_DEFAULT_FETCH_MODE => PDO::FETCH_ASSOC,
                ]);
                $pdo->prepare("SELECT set_config('TimeZone', ?, false)")->execute([
                    env('APP_TIMEZONE', 'Asia/Manila'),
                ]);
                $activeHostByRole[$role] = $host;
                break;
            } catch (PDOException $e) {
                $lastError = $e;
                $pdo = null;
            }
        }

        if (!$pdo) {
            http_response_code(503);
            throw new RuntimeException(
                'Database unavailable on primary and standby nodes.',
                0,
                $lastError
            );
        }

        $pool[$role] = $pdo;
    }

    return $pool[$role];
}

function active_db_host(string $role = 'cashier'): ?string {
    static $hosts = [];
    if ($hosts === []) {
        $rawHosts = env('DB_HOSTS', env('DB_HOST', '127.0.0.1'));
        $rawHosts = str_ireplace('localhost', '127.0.0.1', $rawHosts);
        $list = array_values(array_filter(array_map('trim', explode(',', $rawHosts))));
        foreach (['auth', 'cashier', 'kitchen', 'owner'] as $r) {
            $hosts[$r] = $list[0] ?? null;
        }
    }
    try {
        db($role);
    } catch (Throwable $e) {
        return null;
    }
    return $hosts[$role] ?? null;
}
