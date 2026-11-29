#!/usr/bin/env bash
# Functional test of install-monokai-merge.sh against fully synthetic fixtures: no real
# Sublime Merge and no network. Run it under the interpreter you want to exercise; the
# installer is executed with that same bash:
#     /bin/bash tools/test-macos.sh          # macOS stock bash 3.2, BSD sed and awk
#     bash tools/test-macos.sh               # whatever bash is first on PATH
set -uo pipefail

SRC="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
INSTALLER="$SRC/install-monokai-merge.sh"
ROOT="$(mktemp -d "${TMPDIR:-/tmp}/smtest-macos.XXXXXX")"
trap 'rm -rf "$ROOT"' EXIT

PASS=0
FAIL=0
ok()   { PASS=$((PASS + 1)); printf '  PASS  %s\n' "$1"; }
bad()  { FAIL=$((FAIL + 1)); printf '  FAIL  %s\n' "$1"; }
check() { if "${@:2}" >/dev/null 2>&1; then ok "$1"; else bad "$1"; fi; }

echo "interpreter: $BASH ($BASH_VERSION)"
echo "sed: $(command -v sed)   awk: $(command -v awk)"

MERGE="$ROOT/app/Contents/MacOS"
HOME_DIR="$ROOT/home"
if [ "$(uname -s)" = "Darwin" ]; then
    DATA="$HOME_DIR/Library/Application Support/Sublime Merge"
else
    DATA="$HOME_DIR/.config/sublime-merge"
fi
PK="$DATA/Packages"
THEME="$PK/Theme - Merge"
USERP="$PK/User"
CLONE="$PK/Monokai Theme"

# ------------------------------------------------------------------ fixtures
mkdir -p "$MERGE/Packages" "$CLONE/common" "$CLONE/Plus - Monokai" "$ROOT/pkg"

cat > "$ROOT/pkg/Merge.sublime-theme" <<'EOF'
{
    "rules": [
        { "class": "sidebar_tree", "layer0.tint": "#FCFDFD" }
    ]
}
EOF
cat > "$ROOT/pkg/Merge Dark.sublime-theme" <<'EOF'
{
    "extends": "Merge.sublime-theme",
    "rules": []
}
EOF
if command -v zip >/dev/null 2>&1; then
    (cd "$ROOT/pkg" && zip -q "$MERGE/Packages/Theme - Merge.sublime-package" \
        "Merge.sublime-theme" "Merge Dark.sublime-theme")
else
    python3 -I - "$ROOT/pkg" "$MERGE/Packages/Theme - Merge.sublime-package" <<'PY'
import sys, zipfile
src, out = sys.argv[1], sys.argv[2]
with zipfile.ZipFile(out, "w") as z:
    for n in ("Merge.sublime-theme", "Merge Dark.sublime-theme"):
        z.write(src + "/" + n, n)
PY
fi

# The last rule has no trailing comma, which the installer must repair before appending.
cat > "$CLONE/common/Monokai Plus.hidden-theme" <<'EOF'
{
    "extends": "Merge.sublime-theme",
    "variables": {},
    "rules": [
        { "class": "sidebar_tree", "layer0.tint": "#222222" },
        { "class": "tab_control", "layer0.tint": "#333333" }
    ]
}
EOF
cat > "$CLONE/Plus - Monokai/Monokai Plus.sublime-color-scheme" <<'EOF'
{
    "name": "Monokai Plus",
    "variables": {
        "background": "hsl(285, 5%, 17%)",
        "foreground": "hsl(0, 0%, 98%)",
        "selection": "hsl(285, 5%, 30%)",
        "comment": "hsl(285, 5%, 50%)"
    },
    "globals": {
        "background": "var(background)",
        "foreground": "var(foreground)",
        "caret": "var(foreground)"
    },
    "rules": [
        { "name": "Comment", "scope": "comment", "foreground": "var(comment)" }
    ]
}
EOF

run_installer() { HOME="$HOME_DIR" "$BASH" "$INSTALLER" "$@"; }

json_ok() {
    python3 -I - "$1" <<'PY'
import json, re, sys
t = open(sys.argv[1], encoding="utf-8").read()
t = re.sub(r"//[^\n]*", "", t)
t = re.sub(r",(\s*[}\]])", r"\1", t)
json.loads(t)
PY
}

# --------------------------------------------------------------------- tests
echo
echo "== syntax"
check "bash -n installer" "$BASH" -n "$INSTALLER"

echo
echo "== install (explicit --merge-dir; data dir auto-detected from HOME)"
if run_installer --merge-dir "$MERGE" > "$ROOT/install.log" 2>&1; then
    ok "installer exits 0"
else
    bad "installer exits 0"; sed 's/^/      /' "$ROOT/install.log"
fi

if [ "$(uname -s)" = "Darwin" ]; then
    check "data dir resolved to Library/Application Support" test -f "$USERP/Preferences.sublime-settings"
else
    check "data dir resolved to XDG config" test -f "$USERP/Preferences.sublime-settings"
fi

for f in "$THEME/Merge.sublime-theme" "$THEME/Merge Base.sublime-theme" \
         "$THEME/Merge Dark Base.sublime-theme" "$THEME/Widget - Merge.hidden-color-scheme" \
         "$THEME/Widget - Merge.sublime-settings" "$USERP/Monokai Plus Merge.sublime-color-scheme" \
         "$USERP/Diff.sublime-settings" "$USERP/Diff - Merge.sublime-settings" \
         "$USERP/File Mode - Merge.sublime-settings" "$USERP/Git Output - Merge.sublime-settings" \
         "$USERP/Commit Message - Merge.sublime-settings" \
         "$USERP/Commit Message (Read Only) - Merge.sublime-settings"; do
    check "exists: ${f#$PK/}" test -s "$f"
done

echo
echo "== extends chain"
check "Merge -> Merge Dark Base" grep -q '"extends": "Merge Dark Base.sublime-theme"' "$THEME/Merge.sublime-theme"
check "Merge Dark Base -> Merge Base" grep -q '"extends": "Merge Base.sublime-theme"' "$THEME/Merge Dark Base.sublime-theme"
check "Merge Base is the verbatim light root" cmp -s "$ROOT/pkg/Merge.sublime-theme" "$THEME/Merge Base.sublime-theme"

echo
echo "== color scheme"
SCHEME="$USERP/Monokai Plus Merge.sublime-color-scheme"
check "name replaced (BSD sed silently ignores 0,/re/)" grep -q '"name": "Monokai Plus Merge"' "$SCHEME"
check "only the first name replaced" test "$(grep -c '"name": "Monokai Plus Merge"' "$SCHEME")" = 1
check "rule name left alone" grep -q '"name": "Comment"' "$SCHEME"
check "globals are literal" grep -q '"background": "hsl(285, 5%, 17%)"' "$SCHEME"
check "caret resolved through var()" grep -q '"caret": "hsl(0, 0%, 98%)"' "$SCHEME"
check "no var() left in globals" test "$(awk '/"globals"/,/"rules"/' "$SCHEME" | grep -c 'var(')" = 0
check "rules keep their var() indirection" grep -q '"foreground": "var(comment)"' "$SCHEME"
check "widget palette carries the background" grep -q '"background": "hsl(285, 5%, 17%)"' "$THEME/Widget - Merge.hidden-color-scheme"

echo
echo "== generated theme rules"
T="$THEME/Merge.sublime-theme"
check "trailing comma repaired" grep -q 'tab_control.*#333333" },$' "$T"
check "details_panel fix" grep -q 'linear_container_control.*details_panel.*hsl(285, 5%, 17%)' "$T"
check "header fix" grep -q 'linear_container_control.*"class": "header"}.*hsl(285, 5%, 17%)' "$T"
check "header content_margin" grep -q '"class": "header", "content_margin": 0' "$T"
check "commit dialog fix" grep -q 'commit_dialog_summary_container.*hsl(285, 5%, 17%)' "$T"
check "windowed dialog fix" grep -q '"class": "window", "layer0.tint": "hsl(285, 5%, 17%)"' "$T"

echo
echo "== JSON validity"
if command -v python3 >/dev/null 2>&1; then
    for f in "$T" "$THEME/Merge Dark Base.sublime-theme" "$SCHEME" \
             "$THEME/Widget - Merge.hidden-color-scheme" "$USERP/Preferences.sublime-settings" \
             "$USERP/Commit Message - Merge.sublime-settings"; do
        check "valid: ${f#$PK/}" json_ok "$f"
    done
else
    echo "  SKIP  python3 not found"
fi

echo
echo "== idempotence"
before="$(cd "$PK" && find "Theme - Merge" User -type f -print | sort | while IFS= read -r f; do cksum < "$f"; done)"
if run_installer --merge-dir "$MERGE" > "$ROOT/rerun.log" 2>&1; then ok "second run exits 0"; else bad "second run exits 0"; fi
after="$(cd "$PK" && find "Theme - Merge" User -type f -print | sort | while IFS= read -r f; do cksum < "$f"; done)"
check "second run changes nothing" test "$before" = "$after"
check "existing clone reused, no network" grep -q 'already present' "$ROOT/rerun.log"

echo
echo "== existing Preferences is never rewritten"
printf '{\n\t// mine\n\t"font_size": 12,\n}\n' > "$USERP/Preferences.sublime-settings"
run_installer --merge-dir "$MERGE" > /dev/null 2>&1
check "Preferences untouched" grep -q '"font_size": 12' "$USERP/Preferences.sublime-settings"

echo
echo "== failure modes"
if run_installer --merge-dir "$ROOT/nowhere" > /dev/null 2>&1; then bad "bad --merge-dir fails"; else ok "bad --merge-dir fails"; fi
if run_installer --bogus > /dev/null 2>&1; then bad "unknown option fails"; else ok "unknown option fails"; fi

echo
echo "== uninstall"
run_installer --merge-dir "$MERGE" --uninstall > /dev/null 2>&1
check "uninstall exits 0" test $? -eq 0
check "no files left in Theme - Merge" test "$(find "$THEME" -maxdepth 1 -type f | wc -l | tr -d ' ')" = 0
check "scheme removed" test ! -e "$SCHEME"
check "clone kept" test -d "$CLONE/common"
check "Preferences kept" test -f "$USERP/Preferences.sublime-settings"

echo
printf '%d passed, %d failed\n' "$PASS" "$FAIL"
[ "$FAIL" -eq 0 ]
