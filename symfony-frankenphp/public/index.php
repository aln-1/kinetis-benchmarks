<?php

use App\Kernel;

// symfony/runtime picks its native FrankenPhpWorkerRunner when FrankenPHP
// sets FRANKENPHP_WORKER (worker mode), and the classic one-shot runner
// otherwise (bin/console, php -S). composer.json's extra.runtime sets
// worker_loop_max to 0, so a worker never restarts after N requests.
require_once dirname(__DIR__).'/vendor/autoload_runtime.php';

return static function (array $context) {
    return new Kernel($context['APP_ENV'], (bool) $context['APP_DEBUG']);
};
