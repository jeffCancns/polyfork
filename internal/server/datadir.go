package server

import (
	"encoding/json"
	"os"
	"path/filepath"

	"polyfork/internal/bundle"
)

// DefaultDataDir is where polyfork keeps its database, assets and fonts when
// nothing says otherwise:
//
//  1. POLYFORK_DATA, if set;
//  2. for the polyfork app (and the polyfork command linked out of it),
//     ~/Library/Application Support/polyfork;
//  3. the `data` directory of the polyfork checkout the running binary belongs
//     to — <repo>/bin/polyfork keeps its data in <repo>/data. Symlinks are
//     followed, so a `polyfork` linked onto PATH still finds its checkout. This
//     is what makes every agent, run from whatever directory, reach the same
//     data;
//  4. `data` under the current directory.
//
// Nothing is ever written into the home folder by default. The CLI and the
// server both call this, so they always agree.
func DefaultDataDir() string {
	if v := os.Getenv("POLYFORK_DATA"); v != "" {
		return v
	}
	if bundle.Contents() != "" {
		if dir, err := os.UserConfigDir(); err == nil {
			return adoptLegacyDir(filepath.Join(dir, "polyfork"), filepath.Join(dir, "davinci"))
		}
	}
	if root := checkoutRoot(); root != "" {
		return filepath.Join(root, "data")
	}
	if wd, err := os.Getwd(); err == nil {
		return filepath.Join(wd, "data")
	}
	return "data"
}

// checkoutRoot returns the polyfork source checkout the running binary was
// built into (the binary sits in <root>/bin and <root>/go.mod names module
// polyfork), or "" when it runs from anywhere else.
func checkoutRoot() string {
	exe, err := os.Executable()
	if err != nil {
		return ""
	}
	if real, err := filepath.EvalSymlinks(exe); err == nil {
		exe = real
	}
	bin := filepath.Dir(exe)
	if filepath.Base(bin) != "bin" {
		return ""
	}
	root := filepath.Dir(bin)
	mod, err := os.ReadFile(filepath.Join(root, "go.mod"))
	if err != nil || !isPolyforkModule(mod) {
		return ""
	}
	return root
}

func isPolyforkModule(gomod []byte) bool {
	for _, line := range splitLines(string(gomod)) {
		if line == "module polyfork" {
			return true
		}
	}
	return false
}

func splitLines(s string) []string {
	var out []string
	start := 0
	for i := 0; i < len(s); i++ {
		if s[i] == '\n' {
			out = append(out, trimCR(s[start:i]))
			start = i + 1
		}
	}
	return append(out, trimCR(s[start:]))
}

func trimCR(s string) string {
	if len(s) > 0 && s[len(s)-1] == '\r' {
		return s[:len(s)-1]
	}
	return s
}

// adoptLegacyDir moves the data folder of Polyfork's earlier name, davinci,
// to dir the first time, so works made before the rename are still there.
// It does nothing once dir exists, when there is nothing to move, or while a
// davinci server still runs on the old folder (moving it would pull the data
// out from under that app); on failure it leaves both alone and uses dir.
func adoptLegacyDir(dir, legacy string) string {
	if _, err := os.Stat(dir); err == nil {
		return dir
	}
	info, err := os.Stat(legacy)
	if err != nil || !info.IsDir() || legacyServerRunning(legacy) {
		return dir
	}
	_ = os.Rename(legacy, dir)
	return dir
}

// legacyServerRunning reports whether the server.json in dir names a process
// that is still alive.
func legacyServerRunning(dir string) bool {
	b, err := os.ReadFile(filepath.Join(dir, "server.json"))
	if err != nil {
		return false
	}
	var info struct {
		PID int `json:"pid"`
	}
	if json.Unmarshal(b, &info) != nil || info.PID <= 0 {
		return false
	}
	return processAlive(info.PID)
}
