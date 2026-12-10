package routes

import (
	"go.laravel.com/config"
	"go.laravel.com/routing"

	"app/handlers/bench"
)

// Bench registers the benchmark endpoints as bare routes: no prefix, no
// session, no CSRF check.
func Bench(route *routing.Router, cfg *config.Config) {
	route.Get("/plaintext", bench.Plaintext)
	route.Get("/json", bench.JSON)
	route.Get("/db", bench.DB)
	route.Get("/queries", bench.Queries)
	route.Get("/updates", bench.Updates)
	route.Get("/fortunes", bench.Fortunes)
}
