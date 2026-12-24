#!/usr/bin/env bash
# Attach packed releases to the GitHub Release of this tag. The descriptions go last:
# Roost offers a version only when it has one.
set -euo pipefail
export LC_ALL=C
fail() { echo "::error::$1" >&2; exit 1; }

[[ ${GITHUB_REF_TYPE:-} == tag ]] || fail "Run this for a tag: on push of a tag, or on a published release."
tag=$GITHUB_REF_NAME
out=$(mktemp -d)
trap 'rm -rf "$out"' EXIT

mapfile -t names < <(find "$DIR" -type f \( -name roost.json -o -name 'roost-*.json' \) -printf '%f\n' | sort -u)
(( ${#names[@]} )) || fail "No description in $DIR. Run the pack action first."
mkdir "$out/archives" "$out/descriptions"
for name in "${names[@]}"; do
  mapfile -t parts < <(find "$DIR" -type f -name "$name" | sort)
  # The archives of one version differ only in their target.
  jq -se '(map(del(.targets)) | unique | length) == 1 and
          (map(.targets[].arch) | length == (unique | length))' "${parts[@]}" >/dev/null ||
    fail "$name was packed from different sources, or twice for one architecture."
  jq -sc '.[0] + {targets: (map(.targets[]) | sort_by(.arch))}' "${parts[@]}" > "$out/descriptions/$name"
  [[ $(jq -r .commit "$out/descriptions/$name") == "$GITHUB_SHA" ]] || fail "$name is for another commit."
  for part in "${parts[@]}"; do
    file=$(jq -r '.targets[0].file' "$part")
    [[ -e $out/archives/$file ]] && fail "Two applications have the archive name $file."
    ln "$(dirname "$part")/$file" "$out/archives/$file" 2>/dev/null || cp "$(dirname "$part")/$file" "$out/archives/$file"
    echo "$(jq -r '.targets[0].sha256' "$part")  $out/archives/$file" | sha256sum -c --quiet - || fail "$file changed after it was packed."
  done
done

made=
if ! gh release view "$tag" --json id >/dev/null 2>&1; then
  # Files are added before it is published, so this also works with immutable releases.
  options=(--draft --verify-tag --generate-notes --title "$tag")
  [[ $tag == *-* ]] && options+=(--prerelease)
  gh release create "$tag" "${options[@]}"
  made=true
fi
gh release upload "$tag" "$out"/archives/*
gh release upload "$tag" "$out"/descriptions/*
if [[ $made ]]; then gh release edit "$tag" --draft=false; fi
