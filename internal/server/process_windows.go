//go:build windows

package server

// processAlive is only needed for the macOS app's data-folder move; Windows
// never has a legacy folder to adopt, so it reports false.
func processAlive(pid int) bool { return false }
