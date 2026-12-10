package bootstrap

import (
	"net"
	"net/url"

	laravel "go.laravel.com"
	"go.laravel.com/config"
	"go.laravel.com/db"
	"go.laravel.com/db/mysql"
	"go.laravel.com/middleware"

	"app/resources"
	"app/routes"
)

func Options() laravel.Options {
	return laravel.Options{
		Configure: configure,
		Routes: laravel.Routes{
			// The benchmark endpoints answer at the root without a session,
			// cookies, or CSRF check, like the PHP Laravel target's routes.
			Bare:   routes.Bench,
			Health: "/up",
		},
		Middleware: func(m *laravel.Middleware, cfg *config.Config) {
			// Production only answers APP_URL's host. The harness reaches the
			// container by its service name and by localhost, so trust every
			// host; the middleware still runs on each request.
			m.Replace(middleware.TrustHosts{Hosts: []string{"*"}})
		},
		Views:   resources.Views,
		Drivers: []db.Driver{mysql.Driver},
	}
}

// configure builds the default connection from the harness's DB_* variables
// and sizes its pool. DB_CONNECTION, which the harness also sets for the PHP
// targets, would name a connection in cfg.Database.Connections, so it is
// cleared here.
func configure(cfg *config.Config, env *config.Env) {
	dsn := url.URL{
		Scheme: "mysql",
		User:   url.UserPassword(env.String("DB_USER", "tfbench"), env.String("DB_PASSWORD", "tfbench")),
		Host:   net.JoinHostPort(env.String("DB_HOST", "127.0.0.1"), env.String("DB_PORT", "3306")),
		Path:   "/" + env.String("DB_NAME", "tfbench"),
	}

	cfg.Database.Default = ""
	cfg.Database.URL = dsn.String()
	cfg.Database.MaxConnections = env.Value("DB_POOL_SIZE", defaultPoolSize(), parsePositive)
}
