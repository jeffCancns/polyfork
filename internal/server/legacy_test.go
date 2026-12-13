package server

import (
	"fmt"
	"os"
	"path/filepath"
	"testing"
)

func TestAdoptLegacyDirMovesOldFolderOnce(t *testing.T) {
	base := t.TempDir()
	legacy, dir := filepath.Join(base, "davinci"), filepath.Join(base, "polyfork")
	if err := os.MkdirAll(filepath.Join(legacy, "assets"), 0o755); err != nil {
		t.Fatal(err)
	}
	if got := adoptLegacyDir(dir, legacy); got != dir {
		t.Fatalf("got %q, want %q", got, dir)
	}
	if _, err := os.Stat(filepath.Join(dir, "assets")); err != nil {
		t.Fatalf("old folder was not moved: %v", err)
	}
	// A new davinci folder appearing later is left alone.
	if err := os.MkdirAll(legacy, 0o755); err != nil {
		t.Fatal(err)
	}
	adoptLegacyDir(dir, legacy)
	if _, err := os.Stat(legacy); err != nil {
		t.Fatalf("existing data folder should block a second move: %v", err)
	}
}

func TestAdoptLegacyDBRenamesWithWAL(t *testing.T) {
	dir := t.TempDir()
	for _, suffix := range []string{"", "-wal"} {
		if err := os.WriteFile(filepath.Join(dir, "davinci.db"+suffix), []byte("x"), 0o644); err != nil {
			t.Fatal(err)
		}
	}
	path := filepath.Join(dir, "polyfork.db")
	adoptLegacyDB(dir, path)
	for _, suffix := range []string{"", "-wal"} {
		if _, err := os.Stat(path + suffix); err != nil {
			t.Fatalf("polyfork.db%s missing: %v", suffix, err)
		}
	}
	if _, err := os.Stat(filepath.Join(dir, "davinci.db")); !os.IsNotExist(err) {
		t.Fatalf("davinci.db should be gone, got %v", err)
	}
}

func TestOpenStoreKeepsLegacyProjects(t *testing.T) {
	dir := t.TempDir()
	old, err := OpenStore(dir)
	if err != nil {
		t.Fatal(err)
	}
	p, err := old.NewProject("旧作品", 100, 100, nil)
	if err != nil {
		t.Fatal(err)
	}
	old.Close()
	if err := os.Rename(filepath.Join(dir, "polyfork.db"), filepath.Join(dir, "davinci.db")); err != nil {
		t.Fatal(err)
	}
	for _, s := range []string{"-wal", "-shm"} {
		os.Rename(filepath.Join(dir, "polyfork.db"+s), filepath.Join(dir, "davinci.db"+s))
	}
	s, err := OpenStore(dir)
	if err != nil {
		t.Fatal(err)
	}
	defer s.Close()
	if _, err := s.GetProject(p.ID); err != nil {
		t.Fatalf("project from davinci.db is gone: %v", err)
	}
}

func TestAdoptLegacyDirLeavesFolderOfRunningServer(t *testing.T) {
	base := t.TempDir()
	legacy, dir := filepath.Join(base, "davinci"), filepath.Join(base, "polyfork")
	if err := os.MkdirAll(legacy, 0o755); err != nil {
		t.Fatal(err)
	}
	// This test process stands in for a davinci server that is still running.
	server := fmt.Sprintf(`{"url":"http://127.0.0.1:7789","pid":%d}`, os.Getpid())
	if err := os.WriteFile(filepath.Join(legacy, "server.json"), []byte(server), 0o644); err != nil {
		t.Fatal(err)
	}
	adoptLegacyDir(dir, legacy)
	if _, err := os.Stat(legacy); err != nil {
		t.Fatalf("folder of a running server was moved: %v", err)
	}
	if _, err := os.Stat(dir); !os.IsNotExist(err) {
		t.Fatalf("polyfork folder should not exist yet, got %v", err)
	}
}
