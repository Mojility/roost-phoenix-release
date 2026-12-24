#!/usr/bin/env bash
# publish.sh against a stand-in for gh, which records what it is asked.
set -euo pipefail
here=$(cd "$(dirname "$0")/.." && pwd)
work=$(mktemp -d); trap 'rm -rf "$work"' EXIT
mkdir "$work/bin"
cat > "$work/bin/gh" <<'GH'
#!/usr/bin/env bash
[[ $2 == view ]] && exit "$RELEASE_EXISTS"
echo "${*/#*\//}" >> "$LOG"
[[ $2 == upload && $4 == *.json ]] && cp "$4" "$SEEN"
exit 0
GH
chmod +x "$work/bin/gh"
export PATH=$work/bin:$PATH LOG=$work/log SEEN=$work/seen.json RELEASE_EXISTS=1
export GITHUB_REF_TYPE=tag GITHUB_REF_NAME=v1.2.0 GITHUB_SHA=$(printf 'a%.0s' {1..40})
part() { # DIR ARCH [COMMIT]
  mkdir -p "$1"; echo "$2" > "$1/app-linux-$2.tar.gz"
  jq -nc --arg arch "$2" --arg commit "${3:-$GITHUB_SHA}" --arg sha "$(sha256sum < "$1/app-linux-$2.tar.gz" | cut -d' ' -f1)" \
    '{version:3,commit:$commit,targets:[{os:"linux",arch:$arch,file:"app-linux-\($arch).tar.gz",sha256:$sha}]}' > "$1/roost.json"
}
run() { : > "$LOG"; DIR=$1 bash "$here/publish/publish.sh" 2>"$work/error"; }
refuses() { if run "$1"; then echo "accepted $1"; exit 1; fi; grep -F "$2" "$work/error"; test ! -s "$LOG"; }

part "$work/two/x" amd64; part "$work/two/y" arm64
run "$work/two"
diff - "$LOG" <<'WANT'
release create v1.2.0 --draft --verify-tag --generate-notes --title v1.2.0
release upload v1.2.0 app-linux-amd64.tar.gz app-linux-arm64.tar.gz
release upload v1.2.0 roost.json
release edit v1.2.0 --draft=false
WANT
jq -e '[.targets[].arch] == ["amd64","arm64"]' "$SEEN" >/dev/null

part "$work/one" arm64
RELEASE_EXISTS=0 run "$work/one"
test "$(cut -d' ' -f2 "$LOG" | xargs)" = "upload upload"
GITHUB_REF_NAME=v1.2.0-rc.1 run "$work/one"
grep -q -- --prerelease "$LOG"

GITHUB_REF_TYPE=branch refuses "$work/one" "for a tag"
mkdir "$work/none"; refuses "$work/none" "No description"
part "$work/mixed/x" amd64; part "$work/mixed/y" arm64 "$(printf 'b%.0s' {1..40})"
refuses "$work/mixed" "different sources"
part "$work/twice/x" arm64; part "$work/twice/y" arm64
refuses "$work/twice" "twice"
part "$work/other" arm64 "$(printf 'b%.0s' {1..40})"
refuses "$work/other" "another commit"
part "$work/changed" arm64; echo more >> "$work/changed/app-linux-arm64.tar.gz"
refuses "$work/changed" "changed after"
echo "publish.sh behaves"
