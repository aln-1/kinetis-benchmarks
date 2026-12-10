// Package bench holds the benchmark endpoints' handlers.
package bench

import (
	"context"
	"math/rand/v2"
	"slices"
	"strings"

	"go.laravel.com/db"
	"go.laravel.com/model"
	"go.laravel.com/web"

	"app/models"
)

// Store is the data the endpoints read and write.
type Store interface {
	World(ctx context.Context, id int) (models.World, error)
	UpdateWorld(ctx context.Context, w *models.World) error
	Fortunes(ctx context.Context) ([]models.Fortune, error)
}

// Data is the store the handlers use. Tests replace it.
var Data Store = Models{}

// Models reads and writes through Laravel's ORM.
type Models struct{}

func (Models) World(ctx context.Context, id int) (models.World, error) {
	return model.Find[models.World](ctx, id)
}

// UpdateWorld issues one UPDATE through a model query. model.Update would
// also read the row back on MySQL, which has no UPDATE ... RETURNING.
func (Models) UpdateWorld(ctx context.Context, w *models.World) error {
	_, err := model.Query[models.World]().
		WhereEq("id", w.ID).
		Update(ctx, db.Values{"randomNumber": w.RandomNumber})

	return err
}

func (Models) Fortunes(ctx context.Context) ([]models.Fortune, error) {
	return model.Query[models.Fortune]().Get(ctx)
}

type message struct {
	Message string `json:"message"`
}

func Plaintext(*web.Request) *web.Response {
	return web.Text("Hello, World!")
}

func JSON(*web.Request) *web.Response {
	return web.JSON(message{Message: "Hello, World!"})
}

func DB(r *web.Request) *web.Response {
	w, err := Data.World(r, randomID())
	if err != nil {
		return web.Fail(err)
	}

	return web.JSON(w)
}

func Queries(r *web.Request) *web.Response {
	worlds := make([]models.World, queryCount(r))
	for i := range worlds {
		w, err := Data.World(r, randomID())
		if err != nil {
			return web.Fail(err)
		}
		worlds[i] = w
	}

	return web.JSON(worlds)
}

func Updates(r *web.Request) *web.Response {
	worlds := make([]models.World, queryCount(r))
	for i := range worlds {
		w, err := Data.World(r, randomID())
		if err != nil {
			return web.Fail(err)
		}
		w.RandomNumber = int64(randomID())
		if err := Data.UpdateWorld(r, &w); err != nil {
			return web.Fail(err)
		}
		worlds[i] = w
	}

	return web.JSON(worlds)
}

func Fortunes(r *web.Request) *web.Response {
	fortunes, err := Data.Fortunes(r)
	if err != nil {
		return web.Fail(err)
	}
	fortunes = append(fortunes, models.Fortune{ID: 0, Message: "Additional fortune added at request time."})
	slices.SortFunc(fortunes, func(a, b models.Fortune) int {
		return strings.Compare(a.Message, b.Message)
	})

	return web.View("fortunes", fortunes)
}

type countQuery struct {
	Queries int `json:"queries"`
}

// queryCount reads the queries parameter: a number clamped to 1..500, and 1
// when it is missing or not a number, which QueryInto leaves at its
// starting value.
func queryCount(r *web.Request) int {
	query := countQuery{Queries: 1}
	if err := r.QueryInto(&query); err != nil {
		return 1
	}

	return min(max(query.Queries, 1), 500)
}

func randomID() int {
	return rand.IntN(10000) + 1
}
