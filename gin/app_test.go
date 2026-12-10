package main

import (
	"context"
	"encoding/json"
	"html/template"
	"net/http"
	"net/http/httptest"
	"regexp"
	"slices"
	"strings"
	"testing"

	"github.com/gin-gonic/gin"
)

// fakeStore stands in for MySQL. Its fortunes are schema/seed.sql's.
type fakeStore struct {
	reads, updates int
}

func (s *fakeStore) World(_ context.Context, id int) (World, error) {
	s.reads++

	return World{ID: int64(id), RandomNumber: 42}, nil
}

func (s *fakeStore) UpdateWorld(context.Context, *World) error {
	s.updates++

	return nil
}

func (s *fakeStore) Fortunes(context.Context) ([]Fortune, error) {
	return []Fortune{
		{1, "fortune: No such file or directory"},
		{2, "A computer scientist is someone who fixes things that aren't broken."},
		{3, "After enough decimal places, nobody gives a damn."},
		{4, "A bad random number generator: 1, 1, 1, 1, 1, 4.33e+67, 1, 1, 1"},
		{5, "A computer program does what you tell it to do, not what you want it to do."},
		{6, "Emacs is a nice operating system, but I prefer UNIX."},
		{7, "Any program that runs right is obsolete."},
		{8, "A list is only as strong as its weakest link. — Donald Knuth"},
		{9, "Feature: A bug with seniority."},
		{10, "Computers make very fast, very accurate mistakes."},
		{11, `<script>alert("This should not be displayed in a browser alert box.");</script>`},
		{12, "Q: What is the equivalent of Viagra for programmers? A: A can of Jolt and a pizza & a deadline."},
	}, nil
}

func serve(t *testing.T, store Store, path string) *httptest.ResponseRecorder {
	t.Helper()
	gin.SetMode(gin.ReleaseMode)
	tmpl := template.Must(template.ParseFS(templates, "templates/*.html"))
	rec := httptest.NewRecorder()
	newRouter(store, tmpl).ServeHTTP(rec, httptest.NewRequest(http.MethodGet, path, nil))
	if rec.Code != http.StatusOK {
		t.Fatalf("GET %s: status %d, body %q", path, rec.Code, rec.Body.String())
	}

	return rec
}

func TestPlaintext(t *testing.T) {
	rec := serve(t, &fakeStore{}, "/plaintext")
	if got := rec.Body.String(); got != "Hello, World!" {
		t.Errorf("body = %q", got)
	}
	if got := rec.Header().Get("Content-Type"); !strings.HasPrefix(got, "text/plain") {
		t.Errorf("Content-Type = %q", got)
	}
}

func TestJSON(t *testing.T) {
	rec := serve(t, &fakeStore{}, "/json")
	if got := rec.Body.String(); got != `{"message":"Hello, World!"}` {
		t.Errorf("body = %q", got)
	}
	if got := rec.Header().Get("Content-Type"); !strings.HasPrefix(got, "application/json") {
		t.Errorf("Content-Type = %q", got)
	}
}

func TestQueryCount(t *testing.T) {
	for raw, want := range map[string]int{"": 1, "0": 1, "foo": 1, "-3": 1, "1": 1, "20": 20, "500": 500, "501": 500} {
		if got := queryCount(raw); got != want {
			t.Errorf("queryCount(%q) = %d, want %d", raw, got, want)
		}
	}
}

func TestQueriesAndUpdatesClamp(t *testing.T) {
	for _, tc := range []struct {
		query string
		want  int
	}{{"", 1}, {"?queries=0", 1}, {"?queries=foo", 1}, {"?queries=20", 20}, {"?queries=501", 500}} {
		for _, endpoint := range []string{"/queries", "/updates"} {
			store := &fakeStore{}
			rec := serve(t, store, endpoint+tc.query)
			var worlds []World
			if err := json.Unmarshal(rec.Body.Bytes(), &worlds); err != nil {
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
	rec := serve(t, &fakeStore{}, "/db")
	var w map[string]int
	if err := json.Unmarshal(rec.Body.Bytes(), &w); err != nil {
		t.Fatal(err)
	}
	if id := w["id"]; id < 1 || id > 10000 || w["randomNumber"] != 42 || len(w) != 2 {
		t.Errorf("body = %s", rec.Body.String())
	}
}

func TestFortunes(t *testing.T) {
	rec := serve(t, &fakeStore{}, "/fortunes")
	body := rec.Body.String()
	if got := rec.Header().Get("Content-Type"); got != "text/html; charset=utf-8" {
		t.Errorf("Content-Type = %q", got)
	}

	var ids []string
	for _, m := range regexp.MustCompile(`<tr><td>(\d+)</td>`).FindAllStringSubmatch(body, -1) {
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
		if !strings.Contains(body, fragment) {
			t.Errorf("body lacks %q:\n%s", fragment, body)
		}
	}
	if strings.Contains(body, "<script>") {
		t.Error("body contains an unescaped <script>")
	}
}
