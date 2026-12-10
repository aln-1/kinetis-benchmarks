use laravel::Application;
use laravel::foundation::ApplicationBuilder;

use crate::routes;

pub fn configure() -> ApplicationBuilder {
    Application::configure()
        .with_routing(|routing, _| {
            // `routes` registers a file outside the `web` and `api` groups: no session, cookie
            // encryption, or CSRF middleware, and no `/api` prefix. The PHP `laravel/` target drops
            // the same middleware from its benchmark routes. Laravel's global middleware still run.
            routing.routes(routes::bench::routes);
        })
        .with_middleware(|middleware, _| {
            // In production, `TrustHosts` answers only `APP_URL`'s host and rejects the rest with a
            // `400`. The load generator reaches the container under whatever name the harness
            // gives it, so trust every host. The middleware still runs on every request.
            middleware.trust_hosts(["*"]);
        })
}

pub fn create() -> Application {
    configure().create()
}
