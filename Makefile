# Fizzy project CLI: one entry point for setup, the CI gates, and running the app locally.
# Run `make` for the targets. Gates mirror config/ci.rb (OSS/SQLite mode), so local and CI agree.

# make 3.81 (macOS) ignores .SHELLFLAGS, so strict mode rides on SHELL.
SHELL := /bin/bash -eu -o pipefail
.DEFAULT_GOAL := help
MAKEFLAGS += -r --no-print-directory
.SUFFIXES:

JSON ?=
TIMEOUT ?= 120
TAIL ?= 100
FOLLOW ?=
Q ?=
WRITE ?=
BASE ?=
TEST ?=

# bin/* resolve `ruby` from PATH; without this they would run under the system Ruby instead of
# .ruby-version. mise also exports the project's [env] table.
TOOLCHAIN = eval "$$(mise env -s bash)";

DEV_DB ?= storage/development.sqlite3

#-- Where the CLI writes (runtime files under .local/, never tracked) --#

ITEM ?=
REPO_ROOT = $(eval REPO_ROOT := $(or $(shell git rev-parse --show-toplevel 2>/dev/null),$(CURDIR)))$(REPO_ROOT)
CLI_KEY = $(eval CLI_KEY := $(shell $(cli_key)))$(CLI_KEY)
WIKI_ROOT = $(eval WIKI_ROOT := $(shell $(find_wiki)))$(WIKI_ROOT)
WORK_ITEM = $(eval WORK_ITEM := $(shell $(find_item)))$(WORK_ITEM)
CLI_TMP_DIR = $(eval CLI_TMP_DIR := $(shell $(cli_tmp_dir)))$(CLI_TMP_DIR)
CLI_DIR ?= $(if $(WIKI_ROOT),$(REPO_ROOT)/.local/cli/$(CLI_KEY),$(CLI_TMP_DIR))
EVIDENCE_DIR ?= $(if $(WIKI_ROOT),$(REPO_ROOT)/.local/work/$(WORK_ITEM)/evidence)

# The nearest .wiki/ at or above REPO_ROOT, checking $HOME itself and nothing above it; empty when none.
define find_wiki
d='$(REPO_ROOT)'; h=$$(cd "$$HOME" 2>/dev/null && pwd -P || true); while :; do if [ -d "$$d/.wiki" ]; then printf '%s' "$$d/.wiki"; break; fi; if [ "$$d" = "$$h" ] || [ "$$d" = / ]; then break; fi; d=$$(dirname "$$d"); done
endef

# Reuse an exact item folder before a title-bearing ITEM-* folder, so CLI captures stay with the item.
define find_item
i='$(ITEM)'; if [ -n "$$i" ]; then r='$(REPO_ROOT)/.local/work'; if [ ! -d "$$r/$$i" ]; then for d in "$$r/$$i-"*; do [ -d "$$d" ] || continue; i=$${d##*/}; break; done; fi; else b=$$(git symbolic-ref -q --short HEAD 2>/dev/null || true); i=$${b##*/}; fi; printf '%s' "$${i:-adhoc}"
endef

# The checkout's folder name and a checksum of its full path.
define cli_key
r='$(REPO_ROOT)'; printf '%s-%s' "$${r##*/}" "$$(printf '%s' "$$r" | cksum | cut -d ' ' -f 1)"
endef

# Stable per checkout so up, status, and down in separate makes agree; said on stderr so a JSON=1
# report stays clean.
define cli_tmp_dir
t="$${TMPDIR:-/tmp}"; d="$${t%/}/cli-$(CLI_KEY)"; echo "make: no .wiki/ at or above $(REPO_ROOT); runtime files go to $$d. Run x-setup-wiki to keep them in the repo's .local/." >&2; printf '%s' "$$d"
endef

# The first recipe line of a capture target: exit 1 naming x-setup-wiki when the variable is empty.
need_wiki = [ -n "$($(1))" ] || { echo "$@: no .wiki/ at or above $(REPO_ROOT), and captures are kept only in a project with a wiki. Run x-setup-wiki to create it." >&2; exit 1; }

#-- Ports and instance state --#

PORT ?= 3006
UP_PORTS ?= PORT
UP_ENV = $(foreach v,$(UP_PORTS),$(v)=$($(v)))
STATUS_SERVICES ?= web:$(PORT)
# *.localhost resolves to loopback, and development's config.hosts allows it (a bare IP is blocked).
APP_URL ?= http://app.fizzy.localhost:$(PORT)
READY_URL ?= $(APP_URL)/up
STALE_FIX ?= make down && make up

# The first recipe line of up: $(call ports_free,<target>,<VARS>).
define ports_free
busy() { (exec 3<>"/dev/tcp/127.0.0.1/$$1") 2>/dev/null || { command -v lsof >/dev/null 2>&1 && [ -n "$$(lsof -nP -iTCP:"$$1" -sTCP:LISTEN -t 2>/dev/null || true)" ]; }; }; used=" $(foreach v,$(2),$($(v))) "; args=; bad=0; for kv in $(foreach v,$(2),$(v)=$($(v))); do v=$${kv%%=*}; p=$${kv#*=}; if busy "$$p"; then bad=1; who=$$(lsof -nP -iTCP:"$$p" -sTCP:LISTEN 2>/dev/null | awk 'NR == 2 {print " (" $$1 ", pid " $$2 ")"}' || true); c=$$((p + 1)); while [ "$$c" -lt $$((p + 200)) ] && { case "$$used" in *" $$c "*) true ;; *) busy "$$c" ;; esac; }; do c=$$((c + 1)); done; used="$$used$$c "; echo "$(1): port $$p ($$v) is in use by another process$$who." >&2; p=$$c; fi; args="$$args $$v=$$p"; done; if [ "$$bad" = 1 ]; then echo "Run: make $(1)$$args" >&2; exit 1; fi
endef

# Usable = the newest primary migration is applied and the seed created an account. A health check
# alone passes while the database is still empty.
define usable_probe
v=$$(ls db/migrate | tail -n 1 | cut -d _ -f 1); [ -n "$$(sqlite3 '$(DEV_DB)' "pragma query_only=1; select 1 from schema_migrations where version = '$$v'" 2>/dev/null || true)" ] && [ "$$(sqlite3 '$(DEV_DB)' 'pragma query_only=1; select count(*) from accounts' 2>/dev/null || echo 0)" -gt 0 ]
endef

# The working tree's revision: HEAD, or HEAD+<tree> when the checkout has uncommitted or untracked
# changes.
define worktree_rev
h=$$(git rev-parse --verify -q HEAD 2>/dev/null) || { echo unknown; exit 0; }; i=$$(mktemp "$${TMPDIR:-/tmp}/worktree-rev.XXXXXX"); cp "$$(git rev-parse --path-format=absolute --git-path index)" "$$i" 2>/dev/null || true; t=$$(GIT_INDEX_FILE="$$i" git add -A -- . >/dev/null 2>&1 && GIT_INDEX_FILE="$$i" git write-tree 2>/dev/null) || t=unhashed; rm -f "$$i"; if [ "$$t" = "$$(git rev-parse "$$h^{tree}" 2>/dev/null)" ]; then echo "$$h"; else echo "$$h+$$(printf %.12s "$$t")"; fi
endef

# status report. stdin: one service per line, `name|owner|pid|port|built_from|ready|usable`.
# Table, or the contract JSON when JSON=1. Always exits 0.
define status_report
awk -F'|' -v json="$(JSON)" -v head="$$($(worktree_rev))" ' \
function q(s) { gsub(/\\/, "\\\\", s); gsub(/"/, "\\\"", s); return "\"" s "\"" } \
function num(s) { return (s ~ /^[0-9]+$$/) ? s : "null" } \
function yes(s) { return (s == "1" || s == "true") } \
function short(s,  i) { i = index(s, "+"); return i ? substr(s, 1, 12) substr(s, i) : substr(s, 1, 12) } \
{ n++; nm[n] = $$1; own[n] = $$2; pid[n] = $$3; port[n] = $$4; built[n] = $$5; rd[n] = yes($$6); us[n] = yes($$7); \
  st[n] = (own[n] == "ours" && built[n] != head); \
  if (reason == "") { \
    if (own[n] == "foreign") reason = nm[n] (port[n] == "" ? ": a running instance" (pid[n] == "" ? "" : " (pid " pid[n] ")") " was not started by this checkout; stop it or use another instance" : ": port " port[n] " is held by an instance this checkout did not start; stop it or move this stack to a free port"); \
    else if (own[n] == "none") reason = nm[n] ": not running. Run: make up && make ready"; \
    else if (st[n]) reason = nm[n] ": built from " (built[n] == "" ? "an unrecorded revision" : short(built[n])) ", the working tree is " short(head) ". Run: $(STALE_FIX) && make ready"; \
    else if (!us[n]) reason = nm[n] ": " (rd[n] ? "answers but is not usable (migrations or seed missing)" : "not ready") ". Run: make ready" } } \
END { drivable = (n > 0 && reason == ""); if (n == 0) reason = "no service declared"; \
  if (json) { printf "{\"contract\": 1, \"services\": ["; \
    for (i = 1; i <= n; i++) printf "%s{\"name\": %s, \"owner\": %s, \"pid\": %s, \"port\": %s, \"built_from\": %s, \"head\": %s, \"stale\": %s, \"ready\": %s, \"usable\": %s}", \
      (i > 1 ? ", " : ""), q(nm[i]), q(own[i]), num(pid[i]), num(port[i]), (built[i] == "" ? "null" : q(built[i])), q(head), (st[i] ? "true" : "false"), (rd[i] ? "true" : "false"), (us[i] ? "true" : "false"); \
    printf "], \"drivable\": %s, \"reason\": %s}\n", (drivable ? "true" : "false"), q(reason) } \
  else { for (i = 1; i <= n; i++) printf "%-12s %-8s pid %-7s port %-6s built %-12s %s%s %s\n", nm[i], own[i], (pid[i] == "" ? "-" : pid[i]), (port[i] == "" ? "-" : port[i]), \
      (built[i] == "" ? "-" : short(built[i])), (st[i] ? "stale " : ""), (rd[i] ? "ready" : "not-ready"), (us[i] ? "usable" : "not-usable"); \
    printf "drivable: %s%s\n", (drivable ? "yes" : "no"), (reason != "" ? " (" reason ")" : "") } }'
endef

#-- Doctor helpers --#

# doctor report. stdin: one check per line, `group|component|check|status|reason|fix`
# (status: ok fail missing gated unavailable). Table, or the contract JSON when JSON=1.
# Exits 4 when a tool is missing, 1 when a check failed, else 0.
define doctor_report
awk -F'|' -v json="$(JSON)" ' \
function q(s) { gsub(/\\/, "\\\\", s); gsub(/"/, "\\\"", s); return "\"" s "\"" } \
BEGIN { n = split("run data quality observe debug invariants", G, " ") } \
{ c++; g[c] = $$1; comp[c] = $$2; chk[c] = $$3; st[c] = $$4; why[c] = $$5; fix[c] = $$6; \
  if ($$4 == "missing") code = 4; else if ($$4 == "fail" && code != 4) code = 1; \
  if ($$4 == "fail" || $$4 == "missing" || $$4 == "unavailable") { if (!($$1 in bad)) bad[$$1] = $$3 ": " $$5 } \
  else if ($$4 == "gated") { if (!($$1 in gate)) gate[$$1] = $$3 ": " $$5 } else if ($$4 == "ok") seen[$$1] = 1 } \
END { for (i = 1; i <= n; i++) { grp = G[i]; \
    if (grp in bad) { gs[grp] = "unavailable"; gr[grp] = bad[grp] } \
    else if (grp in gate) { gs[grp] = "gated"; gr[grp] = gate[grp] } \
    else if (grp in seen) { gs[grp] = "available"; gr[grp] = "" } \
    else { gs[grp] = "unavailable"; gr[grp] = "no check declared for this group" } } \
  if (json) { printf "{\"contract\": 1, \"ok\": %s, \"exit\": %d, \"groups\": {", (code ? "false" : "true"), code; \
    for (i = 1; i <= n; i++) printf "%s%s: {\"status\": %s, \"reason\": %s}", (i > 1 ? ", " : ""), q(G[i]), q(gs[G[i]]), q(gr[G[i]]); \
    printf "}, \"checks\": ["; \
    for (i = 1; i <= c; i++) printf "%s{\"group\": %s, \"component\": %s, \"check\": %s, \"status\": %s, \"reason\": %s, \"fix\": %s}", \
      (i > 1 ? ", " : ""), q(g[i]), q(comp[i]), q(chk[i]), q(st[i]), q(why[i]), q(fix[i]); \
    print "]}" } \
  else { for (i = 1; i <= c; i++) printf "%-11s %-10s %-12s %-16s %s%s\n", st[i], g[i], comp[i], chk[i], why[i], (fix[i] != "" ? "  -> " fix[i] : ""); \
    for (i = 1; i <= n; i++) printf "group %-10s %s%s\n", G[i], gs[G[i]], (gr[G[i]] != "" ? ": " gr[G[i]] : "") } \
  exit code }'
endef

# tool <group> <component> <tool> <fix>: ok with the tool's version line, else missing.
# bounded <seconds> <cmd...>: coreutils timeout when present, else perl's alarm (stock macOS has no timeout).
define doctor_tool
tool() { if command -v "$$3" >/dev/null 2>&1; then echo "$$1|$$2|$$3|ok|$$("$$3" --version 2>/dev/null | head -n 1 | tr -d '|')|"; else echo "$$1|$$2|$$3|missing|$$3 is not on PATH|$$4"; fi; }; \
bounded() { if command -v timeout >/dev/null 2>&1; then timeout "$$@"; else perl -e 'alarm shift; exec @ARGV' "$$@"; fi; }
endef

# The diff base for affected gates: BASE, else @{upstream} when it names another branch, else origin's default.
define base_ref
b='$(BASE)'; if [ -z "$$b" ]; then u=$$(git rev-parse --abbrev-ref --symbolic-full-name '@{upstream}' 2>/dev/null || true); cur=$$(git symbolic-ref -q --short HEAD 2>/dev/null || true); if [ -n "$$u" ] && [ "$${u#*/}" != "$$cur" ]; then b=$$u; else b=$$(git symbolic-ref -q --short refs/remotes/origin/HEAD 2>/dev/null || echo origin/main); fi; fi; printf '%s' "$$b"
endef

# Ruby files changed against the base, committed or not, plus untracked ones; deleted files left out.
# Exits non-zero when the base or either file list can't be read, so an empty list means nothing changed.
define changed_ruby
b=$$($(base_ref)); m=$$(git merge-base "$$b" HEAD) && d=$$(git diff --name-only --diff-filter=d "$$m" -- '*.rb' '*.rake' Gemfile Rakefile 'bin/*') && o=$$(git ls-files -o --exclude-standard -- '*.rb' '*.rake') || exit 2; printf '%s\n%s\n' "$$d" "$$o" | sort -u | while read -r f; do if [ -f "$$f" ]; then printf '%s\n' "$$f"; fi; done
endef

##@ Start here

.PHONY: help
help: ## Show targets and examples
	@awk 'BEGIN {FS = ":.*##"} /^##@/ {printf "\n%s\n", substr($$0, 5)} /^[a-zA-Z0-9_.-]+:.*##/ {printf "  %-20s %s\n", $$1, $$2}' $(MAKEFILE_LIST)
	@printf '\nConventions:\n'
	@printf '  Every Ruby command runs under the mise toolchain (.ruby-version). JSON=1 prints doctor and status as\n'
	@printf '  the contract report; PORT=3006 moves the dev server; TIMEOUT=120 bounds ready; BASE= sets the diff base.\n'
	@printf '\nExamples:\n  make lint-affected\n  make verify-affected\n  make test TEST=test/models/card_test.rb\n  make up && make ready && make logs TAIL=50\n  make db-q Q="select id, name from accounts"\n'

.PHONY: doctor
doctor: ## Check prerequisites per capability group, each with its fix; JSON=1 prints the contract report
	@{ $(doctor_tool); \
	  tool quality toolchain mise 'brew install mise'; \
	  want=$$(cat .ruby-version); have=$$($(TOOLCHAIN) ruby -e 'print RUBY_VERSION' 2>/dev/null || true); \
	  if [ "$$have" = "$$want" ]; then echo "quality|toolchain|ruby|ok|ruby $$have|"; else echo "quality|toolchain|ruby|gated|ruby $$want not active (found $${have:-none})|make bootstrap"; fi; \
	  if ($(TOOLCHAIN) bounded 8 bundle check) >/dev/null 2>&1; then echo "quality|app|gems|ok|bundle satisfied|"; else echo "quality|app|gems|gated|gems not installed|make restore"; fi; \
	  tool quality secrets gitleaks 'brew install gitleaks'; \
	  if [ "$$(git config core.hooksPath || true)" = .githooks ]; then echo "quality|git|hooks|ok|core.hooksPath=.githooks|"; else echo "quality|git|hooks|gated|pre-commit hook not wired|make hooks"; fi; \
	  if [ -d "/Applications/Google Chrome.app" ] || command -v google-chrome >/dev/null 2>&1 || command -v chromium >/dev/null 2>&1; then echo "quality|app|chrome|ok|system tests can drive a browser|"; else echo "quality|app|chrome|missing|system tests need Chrome|brew install --cask google-chrome"; fi; \
	  tool data sqlite sqlite3 'brew install sqlite'; \
	  if [ -f '$(DEV_DB)' ]; then echo "data|sqlite|dev-db|ok|$(DEV_DB)|"; else echo "data|sqlite|dev-db|gated|$(DEV_DB) not created|make bootstrap"; fi; \
	  tool run web curl 'brew install curl'; \
	  pid=$$(cat "$(CLI_DIR)/web.pid" 2>/dev/null || true); if [ -n "$$pid" ] && kill -0 "$$pid" 2>/dev/null; then echo "run|web|server|ok|running (pid $$pid) on $(APP_URL)|"; else echo "run|web|server|gated|not running|make up"; fi; \
	  if ls '$(WIKI_ROOT)'/tests/invariants/*.sql >/dev/null 2>&1; then echo "invariants|wiki|rules|unavailable|rule files exist but this CLI has no invariants target|x-setup-cli extend capabilities"; else echo "invariants|wiki|rules|unavailable|no invariant files under .wiki/tests/invariants|"; fi; \
	} | $(doctor_report)

##@ Daily loop

.PHONY: lint-affected
lint-affected: ## RuboCop over the Ruby files changed against BASE (seconds); run before each commit
	@files=$$($(changed_ruby)) || { echo "lint-affected: cannot list the Ruby files changed against $$($(base_ref))" >&2; exit 2; }; if [ -z "$$files" ]; then echo "lint-affected: no changed Ruby files"; exit 0; fi; \
	  $(TOOLCHAIN) printf '%s\n' "$$files" | xargs bin/rubocop -f simple --force-exclusion || exit 3

.PHONY: test
test: ## Unit and integration tests (bin/rails test); TEST=path[:line] narrows the run
	@$(TOOLCHAIN) SAAS=false BUNDLE_GEMFILE=Gemfile bin/rails test $(TEST) || exit 3

.PHONY: test-system
test-system: ## Browser system tests, one worker (needs Chrome)
	@$(TOOLCHAIN) SAAS=false BUNDLE_GEMFILE=Gemfile PARALLEL_WORKERS=1 bin/rails test:system || exit 3

##@ Before a PR

.PHONY: verify-affected
verify-affected: ## Pre-publish gate: changed-file lint, docs, drift, Brakeman, secrets, then unit tests against BASE
	@failed=; for t in lint-affected docs drift brakeman secrets test; do $(MAKE) $$t || failed="$$failed $$t"; done; \
	  [ -z "$$failed" ] || { echo "verify-affected: failed:$$failed" >&2; exit 1; }; echo "verify-affected: passed (base $$($(base_ref)))"

CHECK_GATES ?= docs lint drift audit secrets test-setup test test-system

.PHONY: check
check: ## CI gate (config/ci.rb, OSS mode): every gate in CHECK_GATES, reporting each failure
	@failed=; for t in $(CHECK_GATES); do $(MAKE) $$t || failed="$$failed $$t"; done; \
	  [ -z "$$failed" ] || { echo "check: failed:$$failed" >&2; exit 1; }; echo "check: passed: $(CHECK_GATES)"

.PHONY: lint
lint: ## RuboCop over the whole repo (CI's style gate)
	@$(TOOLCHAIN) bin/rubocop -f simple || exit 3

.PHONY: docs
docs: ## Agent-instruction docs check (script/check_agents_docs)
	@$(TOOLCHAIN) script/check_agents_docs || exit 3

.PHONY: drift
drift: ## Gemfile.lock and Gemfile.saas.lock agree (bin/bundle-drift check)
	@$(TOOLCHAIN) bin/bundle-drift check || exit 3

.PHONY: audit
audit: ## Security audits: gems and importmap (fetch advisories), then Brakeman
	@failed=; for t in audit-gems audit-importmap brakeman; do $(MAKE) $$t || failed="$$failed $$t"; done; \
	  [ -z "$$failed" ] || { echo "audit: failed:$$failed" >&2; exit 1; }

.PHONY: audit-gems
audit-gems: ## bundler-audit against freshly fetched advisories
	@$(TOOLCHAIN) bin/bundler-audit check --update || exit 3

.PHONY: audit-importmap
audit-importmap: ## Importmap package audit
	@$(TOOLCHAIN) bin/importmap audit || exit 3

.PHONY: brakeman
brakeman: ## Brakeman static security scan
	@$(TOOLCHAIN) bin/brakeman --quiet --no-pager --exit-on-warn --exit-on-error || exit 3

# Same scan as bin/gitleaks-audit (`gitleaks dir` with .gitleaks.toml), but extended to skip the
# untracked .wiki/, .local/ and .kamal/secrets: a real deploy secret there is not a repo leak.
# That skip is safe only while git holds no .kamal/secrets, so one that is committed or staged fails first.
.PHONY: secrets
secrets: ## Gitleaks over the working tree, skipping untracked wiki, run output and deploy secrets
	@command -v gitleaks >/dev/null 2>&1 || { echo "secrets: gitleaks is not on PATH. Run: brew install gitleaks" >&2; exit 4; }
	@staged=$$(git -C '$(REPO_ROOT)' ls-files) || { echo "secrets: cannot read git's index" >&2; exit 3; }; committed=; \
	  if git -C '$(REPO_ROOT)' rev-parse -q --verify HEAD >/dev/null; then committed=$$(git -C '$(REPO_ROOT)' ls-tree -r --name-only HEAD) || { echo "secrets: cannot list HEAD's files" >&2; exit 3; }; fi; \
	  found=$$(printf '%s\n%s\n' "$$staged" "$$committed" | grep -E '(^|/)\.kamal/secrets$$' | sort -u || true); \
	  if [ -n "$$found" ]; then echo "secrets: deploy secrets are committed or staged: $$(echo $$found). Take them out of git before publishing." >&2; exit 3; fi
	@mkdir -p "$(CLI_DIR)" && printf '[extend]\npath = "%s/.gitleaks.toml"\n\n[allowlist]\npaths = [\n  %s,\n  %s,\n  %s,\n]\n' "$(REPO_ROOT)" "'''(^|/)\.wiki/'''" "'''(^|/)\.local/'''" "'''(^|/)\.kamal/secrets$$'''" >"$(CLI_DIR)/gitleaks.toml"
	@gitleaks dir --no-banner --no-color --redact=50 --config "$(CLI_DIR)/gitleaks.toml" --report-path "$(CLI_DIR)/gitleaks-report.json" . || { echo "secrets: findings in $(CLI_DIR)/gitleaks-report.json" >&2; exit 3; }

.PHONY: test-setup
test-setup: ## bin/setup phase snapshot test (test/setup-phases-test)
	@$(TOOLCHAIN) test/setup-phases-test || exit 3

##@ Run the app

.PHONY: up
up: ## Start the Rails dev server in the background on PORT=3006; then make ready
	@$(call ports_free,up,$(UP_PORTS))
	@mkdir -p "$(CLI_DIR)" && ($(worktree_rev)) >"$(CLI_DIR)/up.rev"
	@$(TOOLCHAIN) $(UP_ENV) PIDFILE="$(CLI_DIR)/puma.pid" nohup bin/rails server -b 127.0.0.1 -p $(PORT) >"$(CLI_DIR)/web.log" 2>&1 & echo $$! >"$(CLI_DIR)/web.pid"
	@echo "up: $(APP_URL)/ (sign in as david@example.com; the code is in make logs). Next: make ready $(UP_ENV)"

.PHONY: ready
ready: ## Wait until the server answers and the dev database is migrated and seeded; TIMEOUT=120
	@end=$$(( $$(date +%s) + $(TIMEOUT) )); \
	  until curl -fsS -m 2 -o /dev/null "$(READY_URL)" 2>/dev/null; do \
	    [ "$$(date +%s)" -lt "$$end" ] || { echo "ready: $(READY_URL) did not answer within $(TIMEOUT)s. See: make logs" >&2; exit 1; }; sleep 1; done; \
	  if $(usable_probe); then echo "ready: $(APP_URL) answers; $(DEV_DB) is migrated and seeded"; \
	  else echo "ready: $(APP_URL) answers but $(DEV_DB) is not usable (pending migrations or no seeded account). Run: make bootstrap" >&2; exit 1; fi

.PHONY: status
status: ## Is the running server ours, built from this working tree, and usable? JSON=1 prints the contract report
	@{ rev=$$(cat "$(CLI_DIR)/up.rev" 2>/dev/null || true); \
	  for svc in $(STATUS_SERVICES); do name=$${svc%%:*}; port=$${svc##*:}; pid=$$(cat "$(CLI_DIR)/$$name.pid" 2>/dev/null || true); \
	    if [ -n "$$pid" ] && kill -0 "$$pid" 2>/dev/null; then owner=ours; built=$$rev; \
	    elif (exec 3<>"/dev/tcp/127.0.0.1/$$port") 2>/dev/null; then owner=foreign; built=; pid=$$(lsof -nP -iTCP:"$$port" -sTCP:LISTEN -t 2>/dev/null | head -n 1 || true); \
	    else echo "$$name|none||$$port||0|0"; continue; fi; \
	    ready=0; usable=0; \
	    if curl -fsS -m 2 -o /dev/null "$(READY_URL)" 2>/dev/null; then ready=1; if $(usable_probe); then usable=1; fi; fi; \
	    echo "$$name|$$owner|$$pid|$$port|$$built|$$ready|$$usable"; \
	  done; } | $(status_report)

.PHONY: logs
logs: ## Show the dev server log; TAIL=100, FOLLOW=1 follows
	@tail -n $(TAIL) $(if $(FOLLOW),-f,) "$(CLI_DIR)/web.log"

.PHONY: down
down: ## Stop the server this checkout's make up started, nothing else
	@pid=$$(cat "$(CLI_DIR)/web.pid" 2>/dev/null || true); \
	  if [ -n "$$pid" ] && kill -0 "$$pid" 2>/dev/null; then kill "$$pid"; for i in $$(seq 1 40); do kill -0 "$$pid" 2>/dev/null || break; sleep 0.25; done; echo "down: stopped web (pid $$pid)"; \
	  else echo "down: nothing of this checkout's is running"; fi; rm -f "$(CLI_DIR)/web.pid"

##@ Data

.PHONY: db-q
db-q: ## Read-only query against the dev SQLite database: Q="select ..."; WRITE=1 allows writes
	@test -n "$(Q)" || { echo 'Q is required. Example: make db-q Q="select id, name from accounts"' >&2; exit 2; }
	@sqlite3 -header -column '$(DEV_DB)' "$(if $(WRITE),,pragma query_only=1;) $$Q"

##@ Setup once

.PHONY: bootstrap
bootstrap: ## Fresh machine: mise, Ruby, system packages, gems, hooks, and a seeded dev database (bin/setup)
	@bin/setup --skip-server

.PHONY: restore
restore: ## Install the locked gems (bundle install)
	@$(TOOLCHAIN) bundle install

.PHONY: hooks
hooks: ## Point git at the committed .githooks/ (pre-commit runs prek: RuboCop and file checks)
	@git config core.hooksPath .githooks && echo "hooks: core.hooksPath=.githooks"

.PHONY: hook-pre-commit
hook-pre-commit: ## Run the pre-commit checks on staged files (what .githooks/pre-commit runs)
	@mise exec -- prek run

# cli-exclude: ci:docker * -- multi-arch image build, signing and manifests run only in GitHub Actions
# cli-exclude: .github/workflows/dependabot-sync-saas-lockfile.yml -- bot commits Gemfile.saas.lock in CI only
# cli-exclude: zizmor -- GitHub Actions audit runs as a hosted action in CI only
# cli-exclude: gh signoff -- bin/ci's final PR signoff, a GitHub status write, not a local gate
# cli-exclude: saas -- SaaS mode needs private gems; this CLI covers the OSS build
