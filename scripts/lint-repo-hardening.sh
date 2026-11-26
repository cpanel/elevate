#!/usr/bin/env bash
# harness-template: spoke-template/lint-repo-hardening v1 — written by template-lock.sh; keep it when you tune this script.
# lint-repo-hardening.sh — CI lint for the supply-chain + platform-hardening pillars.
# Re-checks the invariants that keep "merge green = safe" true: a committed lockfile, fail-closed
# installs, least-privilege, pinned and approved workflows on self-hosted runners, and the platform files (CODEOWNERS, SECURITY.md,
# Dependabot). Security invariants are hard failures; adoption checks (placeholders, digest-pinning)
# warn until SPOKE_ADOPTED=1. Non-zero exit gates a PR.
set -euo pipefail

fail=0
err()  { echo "FAIL: $*" >&2; fail=1; }
warn() { echo "warn: $*" >&2; }
ok()   { echo "ok:   $*"; }

# One repo-wide adoption flag: SPOKE_ADOPTED.
adopted="${SPOKE_ADOPTED:-0}"
wf=".github/workflows"

# ── 1. Reproducible installs ─────────────────────────────────────────────────
# A committed lockfile for whichever stack the spoke uses: uv.lock (Python), package-lock.json,
# pnpm-lock.yaml or yarn.lock (Node, by package manager), go.sum (Go), lockfile.json (Maven, via
# io.github.chains-project:maven-lockfile), gradle.lockfile or gradle/dependency-locks/*.lockfile
# (Gradle dependency locking).
#
# Maven without that plugin has no lockfile, and mostly needs none: it has no `^1.2.3` range
# semantics to resolve, so a pom declaring neither a version range nor a SNAPSHOT dependency pins
# its direct graph exactly, and released artifacts are immutable. That equivalence is what the
# pom.xml branch below checks, and it is deliberately weaker than a lockfile — it says nothing
# about the transitive closure, and nothing about a source (jitpack, say) that rebuilds an
# artifact from a git ref. A spoke wanting that guarantee adopts maven-lockfile and commits
# lockfile.json, which takes the first branch.
#
# Scanned regions are <properties> and the inside of each <dependency>, <plugin> and <parent>
# element. A module's own <version> belongs to none of those, so a project legitimately versioned
# 1.2.3-SNAPSHOT is not mistaken for a SNAPSHOT dependency. Scanning from <dependencies> to EOF
# instead would be wrong: Maven does not enforce element order, so a pom may declare its own
# <version> below its <dependencies>, and that version would then be read as a dependency's.
#
# Known limit: this is line-oriented, so a pom written entirely on one line puts the project's own
# <version> in the same line as its <dependency> elements and reads it as a dependency's. That fails
# a pom it should pass, which is over-strict rather than unsafe, and no pom a build tool wrote looks
# like that. Parsing XML properly is the fix if one ever does.
#
# Gradle takes the same two routes. A committed dependency lock (`gradle.lockfile`, or the
# per-configuration `gradle/dependency-locks/*.lockfile` of Gradle 4.8–6.7) is the lockfile branch.
# Without one, the build counts as pinned when no declared dependency, plugin or buildscript
# classpath entry uses a dynamic version: a `+`, a `latest.*` selector, a `[`/`(` range or a
# SNAPSHOT. The scan reads every `build.gradle` / `build.gradle.kts` in the tree, takes the version
# of each `group:artifact:version` string and `version: '…'` map entry on a dependency line (any
# configuration, variant-prefixed ones like `debugImplementation` included), each plugin
# `id(…)`/`kotlin(…)` `version '…'`, and each rich-version `strictly`/`require`/`prefer`, and
# resolves a `$name` / `${name}` reference through `gradle.properties`. A reference it cannot
# resolve there (an `ext` block, say) is reported, never assumed pinned: move the version to
# `gradle.properties` or commit the lock. A version catalog (`gradle/*.versions.toml`) holds only
# coordinates and versions, so every quoted value in it is checked. A catalog declared in code in
# `settings.gradle` is not read. A project's own `version=…-SNAPSHOT` is never read, because no
# dependency line references it.
gradle_unpinned() {
  local f v name val
  {
    find . -path ./.git -prune -o \( -name build.gradle -o -name build.gradle.kts \) -print \
      | while IFS= read -r f; do
          awk -v F="$f" '
            /^[[:space:]]*\/\// { next }
            /(strictly|require|prefer)[[:space:]]*\(?[[:space:]]*["\047][^"\047]+["\047]/ {
              v = $0; sub(/.*(strictly|require|prefer)[[:space:]]*\(?[[:space:]]*["\047]/, "", v); sub(/["\047].*/, "", v)
              print F "\t" v
            }
            /(^|[^A-Za-z0-9_.])([a-z][A-Za-z0-9]*)?([Cc]ompile|[Ii]mplementation|[Aa]pi|[Cc]ompileOnly|[Rr]untimeOnly|[Rr]untime|[Aa]nnotationProcessor|[Kk]apt|[Cc]lasspath)[[:space:]]*[( ]/ {
              if (match($0, /["\047][^"\047:[:space:]]+:[^"\047:[:space:]]+:[^"\047[:space:]]+["\047]/)) {
                n = split(substr($0, RSTART + 1, RLENGTH - 2), p, ":"); print F "\t" p[3]; next
              }
              if (match($0, /version:[[:space:]]*["\047][^"\047]+["\047]/)) {
                v = substr($0, RSTART, RLENGTH); sub(/version:[[:space:]]*["\047]/, "", v); sub(/["\047]$/, "", v)
                print F "\t" v; next
              }
            }
            /(id|kotlin)[[:space:]]*\(?[[:space:]]*["\047][^"\047]+["\047][[:space:]]*\)?[[:space:]]+version[[:space:]]*\(?[[:space:]]*["\047][^"\047]+["\047]/ {
              v = $0; sub(/.*version[[:space:]]*\(?[[:space:]]*["\047]/, "", v); sub(/["\047].*/, "", v)
              print F "\t" v
            }
          ' "$f"
        done
    for f in gradle/*.versions.toml; do
      [ -f "$f" ] || continue
      awk -v F="./$f" '
        /^[[:space:]]*#/ { next }
        { s = $0; while (match(s, /"[^"]*"/)) { print F "\t" substr(s, RSTART + 1, RLENGTH - 2); s = substr(s, RSTART + RLENGTH) } }
      ' "$f"
    done
  } \
    | while IFS=$'\t' read -r f v; do
        val="$v"
        if [[ "$v" =~ ^\$\{?([A-Za-z0-9_.]+)\}?$ ]]; then
          name="${BASH_REMATCH[1]}"
          val=$(grep -E "^[[:space:]]*${name//./\\.}[[:space:]]*=" gradle.properties 2>/dev/null | tail -1 | sed -E 's/^[^=]*=[[:space:]]*//; s/[[:space:]]*$//')
          [ -n "$val" ] || { echo "  unresolved: $f: \$$name (not in gradle.properties)"; continue; }
        fi
        case "$val" in
          *+*|latest.*|\[*|\(*|*SNAPSHOT*) echo "  dynamic:  $f: $v = $val" ;;
        esac
      done
}

# go.sum pins every module by cryptographic hash and `go build` verifies against it, so it is a
# lockfile in the only sense this check cares about: the same inputs resolve to the same bytes.
# It is listed beside the others rather than given a fallback branch, because a Go module without
# one is the same failure as a Node project without package-lock.json.
if [ -f uv.lock ] || [ -f package-lock.json ] || [ -f pnpm-lock.yaml ] || [ -f yarn.lock ] \
   || [ -f lockfile.json ] || [ -f gradle.lockfile ] \
   || [ -f go.sum ] \
   || compgen -G 'gradle/dependency-locks/*.lockfile' >/dev/null; then
  ok "lockfile committed"
elif [ -f pom.xml ]; then
  unpinned=$(awk '
    /<properties>/                            { inprops = 1 }
    /<dependency>|<plugin>|<parent>/          { indep   = 1 }
    (inprops || indep) && /SNAPSHOT/          { print "  SNAPSHOT: " $0 }
    (inprops || indep) && /<version>[[:space:]]*[\[(]/ { print "  range:    " $0 }
    # Closing rules last, so a one-line <dependency>...</dependency> is still scanned.
    /<\/properties>/                          { inprops = 0 }
    /<\/dependency>|<\/plugin>|<\/parent>/     { indep   = 0 }
  ' pom.xml)
  if [ -n "$unpinned" ]; then
    err "pom.xml is not reproducibly pinned (no lockfile, and these resolve at build time):"
    printf '%s\n' "$unpinned" >&2
  else
    ok "no lockfile, but pom.xml declares no version range and no SNAPSHOT dependency"
  fi
elif [ -f build.gradle ] || [ -f build.gradle.kts ]; then
  unpinned=$(gradle_unpinned)
  if [ -n "$unpinned" ]; then
    err "Gradle build is not reproducibly pinned (no lockfile, and these resolve at build time):"
    printf '%s\n' "$unpinned" >&2
  else
    ok "no lockfile, but the Gradle build declares no dynamic, range or SNAPSHOT version"
  fi
else
  err "no lockfile (uv.lock, package-lock.json, pnpm-lock.yaml, yarn.lock, lockfile.json, gradle.lockfile or go.sum) — installs can't run reproducibly (commit the lockfile)"
fi

# No silent non-reproducible fallback anywhere.
if grep -rqE "npm ci[[:space:]]*\|\|[[:space:]]*npm install" "$wf" 2>/dev/null; then
  err "found 'npm ci || npm install' fallback — use plain 'npm ci' (fail closed)"
else
  ok "no npm ci/install fallback"
fi

# ── 2. Workflow hygiene: least-privilege token + pinned, approved actions ───────
shopt -s nullglob
for f in "$wf"/*.yml "$wf"/*.yaml; do
  grep -qE "^permissions:" "$f" \
    || err "$(basename "$f"): no top-level 'permissions:' block (least-privilege token)"
done
# Pins, the approved-actions list and self-hosted runners live in one script: the hub's
# engineering-kit-workflow-lint copy, which new-spoke.sh stamps in as scripts/lint-workflows.sh.
# A spoke keeps the stamped defaults. The hub template runs this lint on itself without stamping a
# second copy: it points WORKFLOW_LINT / APPROVED_ACTIONS at kits/workflow-lint/ (repo-hardening-lint.yml).
WORKFLOW_LINT="${WORKFLOW_LINT:-$(dirname "$0")/lint-workflows.sh}"
APPROVED_ACTIONS="${APPROVED_ACTIONS:-.github/approved-actions.yaml}"
bash "$WORKFLOW_LINT" "$wf" "$APPROVED_ACTIONS" \
  || err "workflow lint failed (see above)"

# ── 3. Platform files exist ──────────────────────────────────────────────────
for p in CODEOWNERS SECURITY.md .github/dependabot.yml; do
  [ -f "$p" ] && ok "present: $p" || err "missing platform file: $p"
done
[ -f CONTRIBUTING.md ] || warn "no CONTRIBUTING.md (recommended, not gated)"

# One CODEOWNERS, at the repository root. GitHub reads .github/CODEOWNERS before the root one, so a
# second file silently decides every review route while the root file looks like the owner list.
for c in .github/CODEOWNERS docs/CODEOWNERS; do
  [ ! -f "$c" ] || err "$c exists beside CODEOWNERS — keep one CODEOWNERS, at the repo root"
done

# ── 4. Production Dockerfile — non-root + digest-pinned base, where one exists ─
if [ -f Dockerfile ]; then
  # `|| true`: no USER line makes grep exit 1, and pipefail would stop the lint here, silently.
  last_user=$(grep -iE "^[[:space:]]*USER[[:space:]]+" Dockerfile | tail -1 | awk '{print $2}' || true)
  case "${last_user:-}" in
    ""|root|0)
      # A root ENTRYPOINT that drops to an unprivileged user before any long-running process is
      # accepted, but only when it is declared AND verifiable: the Dockerfile carries the marker
      # `# hardening: root-entrypoint-drops-privileges <script>`, and that script execs gosu or
      # su-exec (a PaaS volume that mounts root:root needs the root step). Anything else fails.
      ep=$(grep -oE "^#[[:space:]]*hardening:[[:space:]]*root-entrypoint-drops-privileges[[:space:]]+[^[:space:]]+" Dockerfile | awk '{print $NF}' | head -1 || true)
      if [ -n "$ep" ] && [ -f "$ep" ] && grep -qE "exec[[:space:]]+(gosu|su-exec)[[:space:]]" "$ep"; then
        ok "Dockerfile ends on USER root by declaration; $ep drops privileges (gosu/su-exec) before any process runs"
      else
        err "Dockerfile: must end on a non-root USER (found: '${last_user:-none}')"
      fi ;;
    *) ok "Dockerfile runs non-root (USER ${last_user})" ;;
  esac
  last_from=$(grep -iE "^[[:space:]]*FROM[[:space:]]+" Dockerfile | tail -1 || true)
  if ! grep -qF "@sha256:" <<<"$last_from"; then
    if [ "$adopted" = "1" ]; then err "Dockerfile: base image must be digest-pinned (FROM ...@sha256:...)"
    else warn "Dockerfile: base image tag-pinned — digest-pin on adoption, then set SPOKE_ADOPTED=1"; fi
  else
    ok "Dockerfile base image is digest-pinned"
  fi
else
  # No root Dockerfile means no image for checks 4 to harden, and matrix rows 24 and 25 read n/a.
  # The old unconditional warning fired on every CLI, library and hub — including this hub's own
  # repository — and a warning nobody can ever act on is the one people learn to scroll past, which
  # costs the warnings beside it their weight.
  #
  # What is worth saying is the inconsistency: this repository ships a container from somewhere the
  # root Dockerfile does not describe, so nothing here checks the image it actually publishes. Two
  # pieces of evidence say so, and both are verifiable.
  # The evidence is a workflow that builds or pushes an image. A stray Dockerfile nowhere referenced
  # is not evidence: a hub ships them as spoke-template payload, and a tree scan also walks the
  # gitignored checkouts/ — both read as a container this repository publishes, and neither is one.
  img=""
  [ -d .github/workflows ] && img=$(grep -rlE 'docker/build-push-action|docker[[:space:]]+(buildx[[:space:]]+)?build' .github/workflows/ 2>/dev/null | head -3 || true)
  if [ -n "$img" ]; then
    warn "a container is built by $(echo "$img" | tr '\n' ' ')but there is no Dockerfile at the repo root — nothing here checks the image this repository publishes"
  fi
fi

# ── 5. Adoption checks — unreplaced placeholders in platform files ────────────
ph=$(grep -nE '<[a-z0-9._@/-]+>' CODEOWNERS SECURITY.md 2>/dev/null || true)
if [ -n "$ph" ]; then
  if [ "$adopted" = "1" ]; then echo "$ph" >&2; err "unreplaced <placeholders> in platform files (SPOKE_ADOPTED=1)"
  else warn "unreplaced <placeholders> in CODEOWNERS/SECURITY.md — fill on adoption, then set SPOKE_ADOPTED=1"; fi
fi

[ "$fail" -eq 0 ] && echo "repo-hardening lint: PASS" || { echo "repo-hardening lint: FAIL"; exit 1; }
