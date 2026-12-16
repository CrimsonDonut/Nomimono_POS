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

    $allowed = ['auth', 'cashier', 'kitchen', 'owner'];
    if (!in_array($role, $allowed, true)) {
        throw new InvalidArgumentException('Unknown role');
    }

    if (!isset($pool[$role])) {
        $r = strtoupper($role);
        // HA: list both servers, e.g. DB_HOSTS=192.168.1.10,192.168.1.20
        // libpq tries each in order and only accepts a read-write server, so a
        // read-only standby is skipped until it has been promoted.
        $hosts = str_ireplace('localhost', '127.0.0.1', env('DB_HOSTS', env('DB_HOST', '127.0.0.1')));
        $hosts = implode(',', array_filter(array_map('trim', explode(',', $hosts))));

        $dsn = sprintf(
            'pgsql:host=%s;port=%s;dbname=%s;target_session_attrs=read-write;connect_timeout=3',
            $hosts,
            env('DB_PORT', '5432'),
            env('DB_NAME', 'nomi')
        );

        try {
            $pdo = new PDO(
                $dsn,
                env("DB_{$r}_USER", env('DB_USER', 'nomi_app')),
                env("DB_{$r}_PASS", env('DB_PASS', '122005')),
                [
                    PDO::ATTR_ERRMODE => PDO::ERRMODE_EXCEPTION,
                    PDO::ATTR_DEFAULT_FETCH_MODE => PDO::FETCH_ASSOC,
                    PDO::ATTR_PERSISTENT => false,
                ]
            );
        } catch (PDOException $e) {
            http_response_code(503);
            throw new RuntimeException('No writable database server available.', 0, $e);
        }

        $pdo->prepare("SELECT set_config('TimeZone', ?, false)")->execute([
            env('APP_TIMEZONE', 'Asia/Manila'),
        ]);
        $pool[$role] = $pdo;
    }

    return $pool[$role];
}

// Which server is the app talking to right now? (null = none writable)
function active_db_host(string $role = 'cashier'): ?string {
    try {
        return db($role)->query('SELECT inet_server_addr()::text')->fetchColumn() ?: null;
    } catch (Throwable $e) {
        return null;
    }
}
