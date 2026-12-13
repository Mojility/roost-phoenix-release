#!/usr/bin/env bash
set -euo pipefail
export LC_ALL=C
fail() { echo "::error::$1" >&2; exit 1; }

[[ $GITHUB_SHA =~ ^[a-f0-9]{40}$ && $(git rev-parse HEAD) == "$GITHUB_SHA" ]] ||
  fail "Check out the workflow commit before building."
segment='[A-Za-z0-9_-][A-Za-z0-9_.-]*'
[[ $PROJECT == . || ( $PROJECT =~ ^$segment(/$segment)*$ && ${#PROJECT} -le 255 ) ]] ||
  fail "Invalid project path."
[[ -z $RELEASE || $RELEASE =~ ^[a-z][a-z0-9_]{0,63}$ ]] || fail "Invalid release name."
migration='^[A-Z][A-Za-z0-9_]*(\.[A-Z][A-Za-z0-9_]*)*\.[a-z_][a-z0-9_]*\(\)$'
[[ -z $MIGRATE || $MIGRATE =~ $migration && ${#MIGRATE} -le 255 ]] || fail "Invalid migration function."
[[ $TARGET =~ ^[A-Za-z0-9][A-Za-z0-9_.-]*$ ]] || fail "Invalid build stage."
[[ -z $RELEASE_DIR || $RELEASE_DIR =~ ^(/$segment)+$ ]] || fail "Invalid release directory."

case "$(uname -m)" in
  x86_64) arch=amd64; elf=x86-64 ;;
  aarch64) arch=arm64; elf="ARM aarch64" ;;
  *) fail "Unsupported Linux architecture" ;;
esac
tree=$GITHUB_SHA
dockerfile=Dockerfile
if [[ $PROJECT != . ]]; then
  if [[ ${ROOT_CONTEXT:-false} == true ]]; then dockerfile="$PROJECT/Dockerfile"; else tree="$tree:$PROJECT"; fi
fi
key=$(printf %s "$PROJECT" | sha256sum | cut -c1-16)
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
git archive --format=tar "$tree" | docker build -f "$dockerfile" --platform "linux/$arch" --target "$TARGET" -t "$tag" -
if [[ -z $RELEASE_DIR ]]; then
  workdir=$(docker image inspect --format '{{.Config.WorkingDir}}' "$tag")
  RELEASE_DIR="${workdir%/}/_build/prod/rel"
  if [[ -n $RELEASE ]]; then RELEASE_DIR="$RELEASE_DIR/$RELEASE"; fi
elif [[ -z $RELEASE ]]; then fail "release-dir requires release"
fi
identity=$(docker run --rm --network none --platform "linux/$arch" --entrypoint elixir "$tag" \
  -e "$(cat "$(dirname "$0")/verify.exs")" -- "$RELEASE_DIR" "$RELEASE" "$MIGRATE")
[[ $identity != *$'\n'* ]] || fail "Unexpected build output"
read -r name call extra <<< "$identity"
[[ $name =~ ^[a-z][a-z0-9_]{0,63}$ && $call =~ $migration && -z $extra ]] || fail "Invalid release metadata"
if [[ -z $RELEASE ]]; then RELEASE_DIR="$RELEASE_DIR/$name"; fi
RELEASE=$name
MIGRATE=$call
container=$(docker create --platform "linux/$arch" --entrypoint /bin/true "$tag")
mkdir "$out/root"
docker cp "$container:$RELEASE_DIR/." "$out/root"
[[ -x "$out/root/bin/$RELEASE" && -f "$out/root/releases/start_erl.data" ]] ||
  fail "Missing release launcher or release metadata."
file "$out/root"/erts-*/bin/beam.smp | grep -q "ELF 64-bit.*$elf" ||
  fail "The release must include a matching native Linux runtime."

tar --sort=name --owner=0 --group=0 --numeric-owner -czf "$out/release.tgz" -C "$out/root" .
(( $(stat -c %s "$out/release.tgz") < 1073741824 )) || fail "Archive must be smaller than 1 GiB."
cd "$out"
sha256sum release.tgz > SHA256SUMS
printf '{"commit":"%s","project_path":"%s","release":"%s","migrate":"%s"}\n' \
  "$GITHUB_SHA" "$PROJECT" "$RELEASE" "$MIGRATE" > roost-release.json
echo "dir=$out" >> "$GITHUB_OUTPUT"
echo "sha256=$(cut -d' ' -f1 SHA256SUMS)" >> "$GITHUB_OUTPUT"
echo "key=$key" >> "$GITHUB_OUTPUT"
echo "arch=$arch" >> "$GITHUB_OUTPUT"
