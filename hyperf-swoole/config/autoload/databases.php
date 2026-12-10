<?php

declare(strict_types=1);

use function Hyperf\Support\env;

// hyperf/db-connection's coroutine connection pool. Each Swoole worker
// process holds its own pool; start.sh sets DB_MAX_CONNECTIONS =
// floor(DB_POOL_SIZE / workers), so all workers together stay within the
// harness's DB_POOL_SIZE.
return [
    'default' => [
        'driver' => 'mysql',
        'host' => env('DB_HOST', 'mysql'),
        'port' => (int) env('DB_PORT', 3306),
        'database' => env('DB_NAME', 'tfbench'),
        'username' => env('DB_USER', 'tfbench'),
        'password' => env('DB_PASSWORD', 'tfbench'),
        'charset' => 'utf8mb4',
        'collation' => 'utf8mb4_unicode_ci',
        'prefix' => '',
        'pool' => [
            'min_connections' => 1,
            'max_connections' => (int) env('DB_MAX_CONNECTIONS', 16),
            'connect_timeout' => 10.0,
            // Longer than the harness client's 8s timeout, so a saturated
            // pool shows up as latency rather than as 500 responses.
            'wait_timeout' => 10.0,
            'heartbeat' => -1,
            'max_idle_time' => 60.0,
        ],
    ],
];
