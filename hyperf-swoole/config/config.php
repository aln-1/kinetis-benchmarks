<?php

declare(strict_types=1);

use Hyperf\Contract\StdoutLoggerInterface;
use Psr\Log\LogLevel;

use function Hyperf\Support\env;

return [
    'app_name' => 'hyperf',
    'app_env' => env('APP_ENV', 'prod'),
    // The Dockerfile sets SCAN_CACHEABLE=true and runs the scan at image
    // build, so the server starts from the cached scan and the generated
    // proxies instead of rescanning app/ on every start.
    'scan_cacheable' => env('SCAN_CACHEABLE', false),
    // Warnings and above only: no per-request or per-event debug/info
    // lines on stdout.
    StdoutLoggerInterface::class => [
        'log_level' => [
            LogLevel::EMERGENCY,
            LogLevel::ALERT,
            LogLevel::CRITICAL,
            LogLevel::ERROR,
            LogLevel::WARNING,
        ],
    ],
];
