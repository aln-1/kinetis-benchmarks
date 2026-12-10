package tests_test

import (
	"context"
	"encoding/json"
	"regexp"
	"slices"
	"strings"
	"testing"

	"go.laravel.com/laraveltest"

	"app/bootstrap"
	"app/handlers/bench"
	"app/models"
)

// fakeStore stands in for MySQL. Its fortunes are schema/seed.sql's.
type fakeStore struct {
	reads, updates int
}

func (s *fakeStore) World(_ context.Context, id int) (models.World, error) {
	s.reads++

	return models.World{ID: int64(id), RandomNumber: 42}, nil
}

func (s *fakeStore) UpdateWorld(context.Context, *models.World) error {
	s.updates++

	return nil
}

func (s *fakeStore) Fortunes(context.Context) ([]models.Fortune, error) {
	return []models.Fortune{
		{ID: 1, Message: "fortune: No such file or directory"},
		{ID: 2, Message: "A computer scientist is someone who fixes things that aren't broken."},
		{ID: 3, Message: "After enough decimal places, nobody gives a damn."},
		{ID: 4, Message: "A bad random number generator: 1, 1, 1, 1, 1, 4.33e+67, 1, 1, 1"},
		{ID: 5, Message: "A computer program does what you tell it to do, not what you want it to do."},
		{ID: 6, Message: "Emacs is a nice operating system, but I prefer UNIX."},
		{ID: 7, Message: "Any program that runs right is obsolete."},
		{ID: 8, Message: "A list is only as strong as its weakest link. — Donald Knuth"},
		{ID: 9, Message: "Feature: A bug with seniority."},
		{ID: 10, Message: "Computers make very fast, very accurate mistakes."},
		{ID: 11, Message: `<script>alert("This should not be displayed in a browser alert box.");</script>`},
		{ID: 12, Message: "Q: What is the equivalent of Viagra for programmers? A: A can of Jolt and a pizza & a deadline."},
	}, nil
}

// newClient starts the application with views compiled in, as in
// production, and store in place of the database.
func newClient(t *testing.T, store *fakeStore, env map[string]string) *laraveltest.Client {
	t.Helper()
	previous := bench.Data
	bench.Data = store
	t.Cleanup(func() { bench.Data = previous })

	vars := map[string]string{"APP_DEBUG": "false", "DB_CONNECTION": "mysql"}
	for name, value := range env {
		vars[name] = value
	}

	return laraveltest.New(t, bootstrap.Options(), laraveltest.Env(vars))
}

func TestPlaintext(t *testing.T) {
	res := newClient(t, &fakeStore{}, nil).Get("/plaintext").AssertOK()
	if res.Body != "Hello, World!" {
		t.Errorf("body = %q", res.Body)
	}
	if got := res.Header.Get("Content-Type"); !strings.HasPrefix(got, "text/plain") {
		t.Errorf("Content-Type = %q", got)
	}
}

// TestProductionTrustsAnyHost checks the TrustHosts replacement: the test
// request's host is example.com, which production's default would reject
// because APP_URL is http://localhost.
func TestProductionTrustsAnyHost(t *testing.T) {
	newClient(t, &fakeStore{}, map[string]string{"APP_ENV": "production"}).
		Get("/plaintext").
		AssertOK().
		AssertHeader("X-Content-Type-Options", "nosniff")
}

func TestJSON(t *testing.T) {
	res := newClient(t, &fakeStore{}, nil).Get("/json").AssertOK()
	if res.Body != `{"message":"Hello, World!"}` {
		t.Errorf("body = %q", res.Body)
	}
	if got := res.Header.Get("Content-Type"); !strings.HasPrefix(got, "application/json") {
		t.Errorf("Content-Type = %q", got)
	}
}

func TestQueriesAndUpdatesClamp(t *testing.T) {
	for _, tc := range []struct {
		query string
		want  int
	}{{"", 1}, {"?queries=", 1}, {"?queries=0", 1}, {"?queries=foo", 1}, {"?queries=-3", 1}, {"?queries=20", 20}, {"?queries=501", 500}} {
		for _, endpoint := range []string{"/queries", "/updates"} {
			store := &fakeStore{}
			res := newClient(t, store, nil).Get(endpoint + tc.query).AssertOK()
			var worlds []models.World
			if err := json.Unmarshal([]byte(res.Body), &worlds); err != nil {
				t.Fatalf("%s%s: %v", endpoint, tc.query, err)
			}
			if len(worlds) != tc.want || store.reads != tc.want {
				t.Errorf("%s%s: %d rows, %d reads, want %d", endpoint, tc.query, len(worlds), store.reads, tc.want)
			}
			wantUpdates := 0
			if endpoint == "/updates" {
				wantUpdates = tc.want
			}
			if store.updates != wantUpdates {
				t.Errorf("%s%s: %d updates, want %d", endpoint, tc.query, store.updates, wantUpdates)
			}
		}
	}
}

func TestDB(t *testing.T) {
	res := newClient(t, &fakeStore{}, nil).Get("/db").AssertOK()
	var w map[string]int
	if err := json.Unmarshal([]byte(res.Body), &w); err != nil {
		t.Fatal(err)
	}
	if id := w["id"]; id < 1 || id > 10000 || w["randomNumber"] != 42 || len(w) != 2 {
		t.Errorf("body = %s", res.Body)
	}
}

func TestFortunes(t *testing.T) {
	res := newClient(t, &fakeStore{}, nil).Get("/fortunes").AssertOK()
	if got := res.Header.Get("Content-Type"); got != "text/html; charset=utf-8" {
		t.Errorf("Content-Type = %q", got)
	}

	var ids []string
	for _, m := range regexp.MustCompile(`<tr><td>(\d+)</td>`).FindAllStringSubmatch(res.Body, -1) {
		ids = append(ids, m[1])
	}
	want := []string{"11", "4", "5", "2", "8", "0", "3", "7", "10", "6", "9", "12", "1"}
	if !slices.Equal(ids, want) {
		t.Errorf("fortune order = %v, want %v", ids, want)
	}

	for _, fragment := range []string{
		"<!DOCTYPE html>\n<html>\n<head><title>Fortunes</title></head>\n<body>\n<table>\n<tr><th>id</th><th>message</th></tr>\n<tr><td>11</td>",
		"<tr><td>11</td><td>&lt;script&gt;alert(&#34;This should not be displayed in a browser alert box.&#34;);&lt;/script&gt;</td></tr>\n",
		"<tr><td>0</td><td>Additional fortune added at request time.</td></tr>\n",
		"A can of Jolt and a pizza &amp; a deadline.</td></tr>\n",
		"<tr><td>1</td><td>fortune: No such file or directory</td></tr>\n</table>\n</body>\n</html>\n",
	} {
		if !strings.Contains(res.Body, fragment) {
			t.Errorf("body lacks %q:\n%s", fragment, res.Body)
		}
	}
	if strings.Contains(res.Body, "<script>") {
		t.Error("body contains an unescaped <script>")
	}
}
