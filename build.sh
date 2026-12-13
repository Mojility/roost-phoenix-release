#!/usr/bin/env bash
set -euo pipefail
export LC_ALL=C
fail() { echo "::error::$1" >&2; exit 1; }

[[ $GITHUB_SHA =~ ^[a-f0-9]{40}$ && $(git rev-parse HEAD) == "$GITHUB_SHA" ]] ||
  fail "Check out the workflow commit before building."
segment='[A-Za-z0-9_-][A-Za-z0-9_.-]*'
[[ $PROJECT == . || ( $PROJECT =~ ^$segment(/$segment)*$ && ${#PROJECT} -le 255 ) ]] ||
  fail "Invalid project path."
[[ $RELEASE =~ ^[a-z][a-z0-9_]{0,63}$ ]] || fail "Invalid release name."
migration='^[A-Z][A-Za-z0-9_]*(\.[A-Z][A-Za-z0-9_]*)*\.[a-z_][a-z0-9_]*\(\)$'
[[ $MIGRATE =~ $migration && ${#MIGRATE} -le 255 ]] || fail "Invalid migration function."
[[ $TARGET =~ ^[A-Za-z0-9][A-Za-z0-9_.-]*$ ]] || fail "Invalid build stage."
[[ -z $RELEASE_DIR || $RELEASE_DIR =~ ^(/$segment)+$ ]] || fail "Invalid release directory."

tree=$GITHUB_SHA
if [[ $PROJECT != . ]]; then tree="$tree:$PROJECT"; fi
out=$(mktemp -d "$RUNNER_TEMP/roost.XXXXXXXX")
tag="roost-build:${out##*/}"
container=
cleanup() {
  if [[ -n $container ]]; then docker rm -fv "$container" >/dev/null || true; fi
  docker image rm "$tag" >/dev/null 2>&1 || true
  rm -rf "$out/root"
}
trap cleanup EXIT

# Use only the committed project. Never send the checkout's Git credentials,
# unrelated workspace files or generated output to the Docker daemon.
git archive --format=tar "$tree" | docker build --platform linux/amd64 --target "$TARGET" -t "$tag" -
if [[ -z $RELEASE_DIR ]]; then
  workdir=$(docker image inspect --format '{{.Config.WorkingDir}}' "$tag")
  RELEASE_DIR="${workdir%/}/_build/prod/rel/$RELEASE"
fi
docker run --rm --network none --platform linux/amd64 --entrypoint elixir "$tag" \
  -e "$(cat "$(dirname "$0")/verify.exs")" -- "$RELEASE_DIR" "$MIGRATE"
container=$(docker create --platform linux/amd64 --entrypoint /bin/true "$tag")
mkdir "$out/root"
docker cp "$container:$RELEASE_DIR/." "$out/root"
[[ -x "$out/root/bin/$RELEASE" && -f "$out/root/releases/start_erl.data" ]] ||
  fail "Missing release launcher or release metadata."
file "$out/root"/erts-*/bin/beam.smp | grep -q 'ELF 64-bit.*x86-64' ||
  fail "The release must include an x86-64 Linux runtime."

tar --sort=name --owner=0 --group=0 --numeric-owner -czf "$out/release.tgz" -C "$out/root" .
(( $(stat -c %s "$out/release.tgz") < 1073741824 )) || fail "Archive must be smaller than 1 GiB."
cd "$out"
sha256sum release.tgz > SHA256SUMS
printf '{"commit":"%s","project_path":"%s","release":"%s","migrate":"%s"}\n' \
  "$GITHUB_SHA" "$PROJECT" "$RELEASE" "$MIGRATE" > roost-release.json
echo "dir=$out" >> "$GITHUB_OUTPUT"
echo "sha256=$(cut -d' ' -f1 SHA256SUMS)" >> "$GITHUB_OUTPUT"
