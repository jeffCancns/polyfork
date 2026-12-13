package web

import (
	"io/fs"
	"net/http"
	"net/http/httptest"
	"testing"
)

func TestCacheHeaders(t *testing.T) {
	if !Built() {
		t.Skip("no frontend build embedded")
	}
	h, err := Handler("boot")
	if err != nil {
		t.Fatal(err)
	}
	get := func(p string) *httptest.ResponseRecorder {
		rec := httptest.NewRecorder()
		h.ServeHTTP(rec, httptest.NewRequest(http.MethodGet, p, nil))
		return rec
	}

	for _, p := range []string{"/", "/editor/p_1", "/index.html"} {
		if got := get(p).Header().Get("Cache-Control"); got != "no-cache" {
			t.Errorf("%s: Cache-Control = %q, want no-cache", p, got)
		}
	}

	sub, err := FS()
	if err != nil {
		t.Fatal(err)
	}
	assets, _ := fs.ReadDir(sub, "app")
	if len(assets) == 0 {
		t.Skip("no hashed assets in this build")
	}
	rec := get("/app/" + assets[0].Name())
	if rec.Code != http.StatusOK {
		t.Fatalf("asset status = %d", rec.Code)
	}
	if got := rec.Header().Get("Cache-Control"); got != "public, max-age=31536000, immutable" {
		t.Errorf("asset Cache-Control = %q", got)
	}
}
