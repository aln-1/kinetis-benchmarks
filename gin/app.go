package main

import (
	"context"
	"html/template"
	"log"
	"math/rand/v2"
	"net/http"
	"slices"
	"strconv"
	"strings"

	"github.com/gin-gonic/gin"
	"gorm.io/gorm"
)

// World is a row of the world table.
type World struct {
	ID           int64 `json:"id" gorm:"column:id;primaryKey"`
	RandomNumber int64 `json:"randomNumber" gorm:"column:randomNumber"`
}

func (World) TableName() string { return "world" }

// Fortune is a row of the fortune table.
type Fortune struct {
	ID      int64  `gorm:"column:id;primaryKey"`
	Message string `gorm:"column:message"`
}

func (Fortune) TableName() string { return "fortune" }

type message struct {
	Message string `json:"message"`
}

// Store is the data the endpoints read and write.
type Store interface {
	World(ctx context.Context, id int) (World, error)
	UpdateWorld(ctx context.Context, w *World) error
	Fortunes(ctx context.Context) ([]Fortune, error)
}

type gormStore struct {
	db *gorm.DB
}

func (s gormStore) World(ctx context.Context, id int) (World, error) {
	var w World
	err := s.db.WithContext(ctx).Take(&w, id).Error

	return w, err
}

func (s gormStore) UpdateWorld(ctx context.Context, w *World) error {
	return s.db.WithContext(ctx).Model(w).Update("randomNumber", w.RandomNumber).Error
}

func (s gormStore) Fortunes(ctx context.Context) ([]Fortune, error) {
	var fortunes []Fortune
	err := s.db.WithContext(ctx).Find(&fortunes).Error

	return fortunes, err
}

func newRouter(store Store, tmpl *template.Template) *gin.Engine {
	router := gin.New()
	router.Use(gin.Recovery())
	router.SetHTMLTemplate(tmpl)

	router.GET("/plaintext", func(c *gin.Context) {
		c.String(http.StatusOK, "Hello, World!")
	})

	router.GET("/json", func(c *gin.Context) {
		c.JSON(http.StatusOK, message{Message: "Hello, World!"})
	})

	router.GET("/db", func(c *gin.Context) {
		w, err := store.World(c.Request.Context(), randomID())
		if err != nil {
			fail(c, err)
			return
		}
		c.JSON(http.StatusOK, w)
	})

	router.GET("/queries", func(c *gin.Context) {
		worlds := make([]World, queryCount(c.Query("queries")))
		for i := range worlds {
			w, err := store.World(c.Request.Context(), randomID())
			if err != nil {
				fail(c, err)
				return
			}
			worlds[i] = w
		}
		c.JSON(http.StatusOK, worlds)
	})

	router.GET("/updates", func(c *gin.Context) {
		worlds := make([]World, queryCount(c.Query("queries")))
		for i := range worlds {
			w, err := store.World(c.Request.Context(), randomID())
			if err != nil {
				fail(c, err)
				return
			}
			w.RandomNumber = int64(randomID())
			if err := store.UpdateWorld(c.Request.Context(), &w); err != nil {
				fail(c, err)
				return
			}
			worlds[i] = w
		}
		c.JSON(http.StatusOK, worlds)
	})

	router.GET("/fortunes", func(c *gin.Context) {
		fortunes, err := store.Fortunes(c.Request.Context())
		if err != nil {
			fail(c, err)
			return
		}
		fortunes = append(fortunes, Fortune{ID: 0, Message: "Additional fortune added at request time."})
		slices.SortFunc(fortunes, func(a, b Fortune) int {
			return strings.Compare(a.Message, b.Message)
		})
		c.HTML(http.StatusOK, "fortunes.html", fortunes)
	})

	return router
}

// queryCount reads the queries parameter: a number clamped to 1..500, and 1
// when it is missing or not a number.
func queryCount(raw string) int {
	n, err := strconv.Atoi(raw)
	if err != nil || n < 1 {
		return 1
	}

	return min(n, 500)
}

func randomID() int {
	return rand.IntN(10000) + 1
}

func fail(c *gin.Context, err error) {
	log.Printf("%s %s: %v", c.Request.Method, c.Request.URL.Path, err)
	c.AbortWithStatus(http.StatusInternalServerError)
}
