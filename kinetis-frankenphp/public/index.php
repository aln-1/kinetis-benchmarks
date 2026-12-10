<?php

declare(strict_types=1);

use Kinetis\Runtime\HttpStartup;

require dirname(__DIR__) . '/vendor/autoload.php';

// HttpStartup::assemble() is the framework's own entry-point assembly:
// .env, Config, the production AOT cache (.kinetis-cache/compiled.php,
// compiled once on the first request that finds none), the package +
// application bootstrap chain, FormLimits/TrustedProxies, and the
// detected runtime adapter. The benchmark measures exactly the path a
// real Kinetis deployment runs.
HttpStartup::run(__DIR__);
