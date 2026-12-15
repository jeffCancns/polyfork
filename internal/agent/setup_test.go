package agent

import (
	"os"
	"path/filepath"
	"strings"
	"testing"
)

func TestCodexFailureMessages(t *testing.T) {
	for _, c := range []struct {
		err  *codexTurnError
		want string
	}{
		{nil, "没能完成"},
		{&codexTurnError{Message: "Missing environment variable: `SOME_KEY`."}, "SOME_KEY"},
		{&codexTurnError{Message: "x", Info: []byte(`"unauthorized"`)}, "codex login"},
		{&codexTurnError{Message: "x", Info: []byte(`"usageLimitExceeded"`)}, "额度"},
		{&codexTurnError{Message: "x", Info: []byte(`{"httpConnectionFailed":{"httpStatusCode":502}}`)}, "连不上"},
		{&codexTurnError{Message: "stream disconnected\nsecret detail"}, "stream disconnected"},
	} {
		got := codexFailure(c.err).Error()
		if !strings.Contains(got, c.want) || strings.Contains(got, "secret") {
			t.Errorf("%+v: %q, want it to contain %q", c.err, got, c.want)
		}
	}
}

func TestCodexMissingKey(t *testing.T) {
	dir := t.TempDir()
	t.Setenv("CODEX_HOME", dir)
	write := func(s string) { _ = os.WriteFile(filepath.Join(dir, "config.toml"), []byte(s), 0600) }
	config := "model = \"m\"\nmodel_provider = \"acme\" # third party\n\n[model_providers.acme]\nbase_url = \"https://example.invalid\"\nenv_key = \"ACME_TEST_KEY\"\n"
	write(config)
	t.Setenv("ACME_TEST_KEY", "")
	if got := codexMissingKey(); got != "ACME_TEST_KEY" {
		t.Fatalf("missing key: %q", got)
	}
	t.Setenv("ACME_TEST_KEY", "x")
	if got := codexMissingKey(); got != "" {
		t.Fatalf("key present: %q", got)
	}
	write("model = \"m\"\n[model_providers.acme]\nenv_key = \"ACME_TEST_KEY\"\n")
	t.Setenv("ACME_TEST_KEY", "")
	if got := codexMissingKey(); got != "" {
		t.Fatalf("own sign-in: %q", got)
	}
}
