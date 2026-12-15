package agent

import (
	"bufio"
	"context"
	"encoding/json"
	"fmt"
	"os"
	"os/exec"
	"path/filepath"
	"regexp"
	"runtime"
	"strings"
	"sync"
	"time"
)

// What each AI needs on the computer, in words someone who has never opened a
// terminal can follow. The phone and the editor show these when an AI is not
// ready or a request fails.
type setup struct {
	name, install, login, site string
}

var setups = map[string]setup{
	"codex":  {"Codex", "brew install --cask codex", "codex login", "https://github.com/openai/codex"},
	"claude": {"Claude Code", "curl -fsSL https://claude.ai/install.sh | bash", "claude auth login", "https://claude.com/product/claude-code"},
	"gemini": {"Gemini", "brew install --cask antigravity-cli", "agy login", "https://antigravity.google/product/antigravity-cli"},
}

func displayName(provider string) string {
	if s, ok := setups[provider]; ok {
		return s.name
	}
	return provider
}

// Provider states: ready, missing (not installed), signedOut, needsKey (its
// model service wants a key the app cannot see), unknown (the check timed out).
type Provider struct {
	ID        string `json:"id"`
	Name      string `json:"name"`
	Available bool   `json:"available"`
	Status    string `json:"status"`
	Detail    string `json:"detail,omitempty"`
	Install   string `json:"install"`
	Login     string `json:"login"`
	Site      string `json:"site"`
}

var providerCache struct {
	sync.Mutex
	at  time.Time
	out []Provider
}

// Providers checks each AI: installed, and signed in. The checks run the AIs'
// own status commands, so the answer is cached briefly.
func Providers() []Provider {
	providerCache.Lock()
	defer providerCache.Unlock()
	if providerCache.out != nil && time.Since(providerCache.at) < 20*time.Second {
		return append([]Provider(nil), providerCache.out...)
	}
	ids := []string{"codex", "claude", "gemini"}
	out := make([]Provider, len(ids))
	var wg sync.WaitGroup
	for i, id := range ids {
		s := setups[id]
		out[i] = Provider{ID: id, Name: s.name, Install: s.install, Login: s.login, Site: s.site}
		wg.Add(1)
		go func(p *Provider) { defer wg.Done(); p.Status, p.Detail = providerStatus(p.ID) }(&out[i])
	}
	wg.Wait()
	for i := range out {
		out[i].Available = out[i].Status != "missing"
	}
	providerCache.out, providerCache.at = out, time.Now()
	return append([]Provider(nil), out...)
}

// ForgetProviders drops the cached checks, after a request showed one is stale.
func ForgetProviders() {
	providerCache.Lock()
	providerCache.out = nil
	providerCache.Unlock()
}

func providerStatus(id string) (string, string) {
	bin, err := executable(id)
	if err != nil {
		return "missing", ""
	}
	ctx, cancel := context.WithTimeout(context.Background(), 8*time.Second)
	defer cancel()
	var args []string
	switch id {
	case "codex":
		args = []string{"login", "status"}
	case "claude":
		args = []string{"auth", "status"}
	case "gemini":
		args = []string{"login", "--status"}
	}
	cmd := exec.CommandContext(ctx, bin, args...)
	configureProcess(cmd)
	cmd.Env = aiEnv(bin)
	cmd.WaitDelay = time.Second
	stdout, err := cmd.Output()
	if ctx.Err() != nil {
		return "unknown", ""
	}
	signedIn := err == nil
	if id == "claude" {
		var st struct {
			LoggedIn bool `json:"loggedIn"`
		}
		signedIn = json.Unmarshal(stdout, &st) == nil && st.LoggedIn
	}
	if !signedIn {
		return "signedOut", ""
	}
	if id == "codex" {
		if key := codexMissingKey(); key != "" {
			return "needsKey", key
		}
	}
	return "ready", ""
}

// The environment the AIs run with: the app's own, plus the usual install
// places on PATH (an app opened from Finder does not get the terminal's PATH).
func aiEnv(bin string) []string {
	env := os.Environ()
	if runtime.GOOS != "windows" {
		env = append(env, "PATH="+filepath.Dir(bin)+string(os.PathListSeparator)+os.Getenv("PATH")+":/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin")
	}
	return env
}

// codexMissingKey names the environment variable Codex's chosen model service
// reads its key from, when this app cannot see it. Empty when Codex uses its
// own sign-in, or the key is there.
func codexMissingKey() string {
	home := os.Getenv("CODEX_HOME")
	if home == "" {
		h, _ := os.UserHomeDir()
		home = filepath.Join(h, ".codex")
	}
	f, err := os.Open(filepath.Join(home, "config.toml"))
	if err != nil {
		return ""
	}
	defer f.Close()
	value := func(line, key string) (string, bool) {
		k, v, ok := strings.Cut(line, "=")
		if !ok || strings.TrimSpace(k) != key {
			return "", false
		}
		v = strings.TrimSpace(v)
		if i := strings.Index(v, " #"); i >= 0 {
			v = strings.TrimSpace(v[:i])
		}
		return strings.Trim(v, `"'`), true
	}
	provider, section, key := "", "", ""
	scanner := bufio.NewScanner(f)
	for scanner.Scan() {
		line := strings.TrimSpace(scanner.Text())
		if strings.HasPrefix(line, "[") {
			section = strings.Trim(line, "[] ")
			continue
		}
		if section == "" {
			if v, ok := value(line, "model_provider"); ok {
				provider = v
			}
		} else if provider != "" && (section == "model_providers."+provider || section == `model_providers."`+provider+`"`) {
			if v, ok := value(line, "env_key"); ok {
				key = v
			}
		}
	}
	if key == "" || os.Getenv(key) != "" {
		return ""
	}
	return key
}

// Messages for a request that failed, in plain words, saying what to do on
// the computer.

func notInstalledError(provider string) error {
	s := setups[provider]
	return fmt.Errorf("电脑上还没有安装 %s。请在电脑的「终端」里运行 %s 安装，再运行 %s 登录，然后重试", s.name, s.install, s.login)
}

func signedOutError(provider string) error {
	ForgetProviders()
	s := setups[provider]
	return fmt.Errorf("电脑上的 %s 还没登录。请在电脑的「终端」里运行 %s，按提示登录账号后重试", s.name, s.login)
}

func missingKeyError(key string) error {
	ForgetProviders()
	return fmt.Errorf("电脑上的 Codex 设置成了第三方模型服务，需要密钥 %s，但 Polyfork 读取不到。请在电脑上配好这个密钥后重启 Polyfork，或把 Codex 改回用 ChatGPT 账号登录，也可以先换用 Claude Code 或 Gemini", key)
}

func failedError(provider string) error {
	ForgetProviders()
	s := setups[provider]
	return fmt.Errorf("%s 没能完成这次修改。请在电脑的「终端」里运行 %s 确认它能正常使用，或先换一个 AI", s.name, strings.Fields(s.login)[0])
}

type codexTurnError struct {
	Message string          `json:"message"`
	Info    json.RawMessage `json:"codexErrorInfo"`
}

var missingEnv = regexp.MustCompile("[Mm]issing environment variable:? `?([A-Za-z_][A-Za-z0-9_]*)")

// codexFailure turns the reason Codex gives for a failed turn into what to do.
func codexFailure(e *codexTurnError) error {
	if e == nil {
		return failedError("codex")
	}
	if m := missingEnv.FindStringSubmatch(e.Message); m != nil {
		return missingKeyError(m[1])
	}
	var kind string
	if json.Unmarshal(e.Info, &kind) != nil {
		var obj map[string]json.RawMessage
		if json.Unmarshal(e.Info, &obj) == nil {
			for k := range obj {
				kind = k
			}
		}
	}
	switch kind {
	case "unauthorized":
		return signedOutError("codex")
	case "usageLimitExceeded", "rateLimitExceeded", "sessionBudgetExceeded", "apiKeySpendLimitExceeded", "projectSpendLimitExceeded", "organizationSpendLimitExceeded":
		return fmt.Errorf("Codex 的用量额度暂时用完了。请稍后再试，或先换用 Claude Code 或 Gemini")
	case "serverOverloaded", "internalServerError", "httpConnectionFailed", "flexUnavailable", "policyCapacityUnavailable":
		return fmt.Errorf("Codex 的服务暂时连不上，请稍后再试，或先换一个 AI")
	case "modelNotFound":
		return fmt.Errorf("电脑上 Codex 设置的模型用不了。请检查电脑上的 Codex 设置，或先换一个 AI")
	case "contextWindowExceeded":
		return fmt.Errorf("这段对话太长了，请开始新对话后再试")
	}
	if loginRequired(strings.ToLower(e.Message)) {
		return signedOutError("codex")
	}
	msg, _, _ := strings.Cut(strings.TrimSpace(e.Message), "\n")
	if r := []rune(msg); len(r) > 120 {
		msg = string(r[:120]) + "…"
	}
	if msg == "" {
		return failedError("codex")
	}
	return fmt.Errorf("Codex 没能完成这次修改：%s", msg)
}
