#!/usr/bin/env bash
# Enforces CHANGELOG.md as the source of truth for release versions.
#
# Usage: check-changelog-version.sh <hook|pr|release>
#   hook     pre-commit: zero or one untagged version (reads the staged files)
#   pr       pull request: exactly one untagged version
#   release  push to main: prints the version to tag and release. Fails when no
#            version is untagged, unless this commit already carries the newest
#            version's tag (a re-run).
#
# A version is "tagged" when a vX.Y.Z tag with its name exists. In every mode:
# version headings are unique, and an untagged version must be X.Y.Z, be higher
# than every other version and tag, and head the changelog in both CHANGELOG.md
# and README.md.
#
# Kept compatible with bash 3.2, the macOS system bash.
set -euo pipefail

ccv_mode=${1:-}
case "${ccv_mode}" in
  hook | pr | release) ;;
  *)
    printf 'usage: %s <hook|pr|release>\n' "${0##*/}" >&2
    exit 2
    ;;
esac

ccv_fail() {
  printf 'check-changelog-version (%s): %s\n' "${ccv_mode}" "$*" >&2
  exit 1
}

# hook mode checks what is about to be committed, not the working tree
ccv_read() {
  if [[ "${ccv_mode}" == hook ]]; then
    git show ":$1"
  else
    cat -- "$1"
  fi
}

# Prints every "## [x]" heading's version in file order, skipping Unreleased
ccv_versions() {
  sed -nE 's/^## \[([^]]+)\].*/\1/p' | { grep -vix 'unreleased' || true; }
}

ccv_changelog=$(ccv_read CHANGELOG.md) || ccv_fail "cannot read CHANGELOG.md"
ccv_all=$(ccv_versions <<<"${ccv_changelog}")
[[ -n "${ccv_all}" ]] || ccv_fail "CHANGELOG.md has no version headings"
ccv_top=${ccv_all%%$'\n'*}

ccv_dupes=$(sort <<<"${ccv_all}" | uniq -d)
[[ -z "${ccv_dupes}" ]] || ccv_fail "duplicate CHANGELOG.md versions: $(tr '\n' ' ' <<<"${ccv_dupes}")"

ccv_untagged=""
while IFS= read -r ccv_v; do
  if ! git rev-parse -q --verify "refs/tags/v${ccv_v}" >/dev/null; then
    ccv_untagged+="${ccv_v}"$'\n'
  fi
done <<<"${ccv_all}"
ccv_untagged=${ccv_untagged%$'\n'}
ccv_count=$(grep -c . <<<"${ccv_untagged}" || true)

if ((ccv_count > 1)); then
  ccv_fail "only one untagged version is allowed, found: $(tr '\n' ' ' <<<"${ccv_untagged}")(if one was released, run 'git fetch --tags')"
fi

if ((ccv_count == 0)); then
  case "${ccv_mode}" in
    hook)
      exit 0
      ;;
    pr)
      ccv_fail "no new version in CHANGELOG.md; every PR needs a version increment"
      ;;
    release)
      ccv_tagged=$(git rev-parse -q --verify "refs/tags/v${ccv_top}^{commit}" || true)
      if [[ -n "${ccv_tagged}" && "${ccv_tagged}" == "$(git rev-parse HEAD)" ]]; then
        printf '%s\n' "${ccv_top}"
        exit 0
      fi
      ccv_fail "no untagged version in CHANGELOG.md, so this push to main is not a release"
      ;;
  esac
fi

ccv_new=${ccv_untagged}
[[ "${ccv_new}" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] \
  || ccv_fail "untagged version '${ccv_new}' must be X.Y.Z"
[[ "${ccv_top}" == "${ccv_new}" ]] \
  || ccv_fail "new version ${ccv_new} must be the first version heading in CHANGELOG.md, found ${ccv_top}"

ccv_others=$(
  grep -vxF -- "${ccv_new}" <<<"${ccv_all}" || true
  git tag -l 'v*' | sed 's/^v//'
)
ccv_highest=$(printf '%s\n%s\n' "${ccv_new}" "${ccv_others}" | sort -V | tail -n 1)
[[ "${ccv_highest}" == "${ccv_new}" ]] \
  || ccv_fail "new version ${ccv_new} must be higher than every other version, found ${ccv_highest}"

ccv_readme=$(ccv_read README.md) || ccv_fail "cannot read README.md"
ccv_readme_all=$(ccv_versions <<<"${ccv_readme}")
ccv_readme_top=${ccv_readme_all%%$'\n'*}
[[ "${ccv_readme_top}" == "${ccv_new}" ]] \
  || ccv_fail "README.md changelog must start with ${ccv_new}, found ${ccv_readme_top:-no version}"

if [[ "${ccv_mode}" == release ]]; then
  printf '%s\n' "${ccv_new}"
fi
