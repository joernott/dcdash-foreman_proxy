#!/bin/sh
# Builds the gem and the .deb and .rpm packages into pkg/:
#   scripts/packages.sh
# The packages install the gem where the system Ruby finds it (Debian/Ubuntu:
# /usr/share/rubygems-integration/all, EL: /usr/share/gems) and the bundler.d file of the
# smart proxy. Uses gem and nfpm if installed, otherwise containers (docker or podman).
set -e
cd "$(dirname "$0")/.."
NFPM_IMAGE=goreleaser/nfpm:v2.49.2
RUBY_IMAGE=ruby:3.3

engine=$(command -v docker || command -v podman || true)
in_container() {
  image=$1
  shift
  [ -n "$engine" ] || { echo "$0: needs $1 or docker/podman" >&2; exit 1; }
  "$engine" run --rm --user "$(id -u):$(id -g)" -e HOME=/tmp -v "$PWD:/src:Z" -w /src "$image" "$@"
}
gem_cmd() {
  if command -v gem >/dev/null; then gem "$@"; else in_container "$RUBY_IMAGE" gem "$@"; fi
}
nfpm_cmd() {
  if command -v nfpm >/dev/null; then
    nfpm "$@"
  else
    [ -n "$engine" ] || { echo "$0: needs nfpm or docker/podman" >&2; exit 1; }
    "$engine" run --rm --user "$(id -u):$(id -g)" -v "$PWD:/src:Z" -w /src "$NFPM_IMAGE" "$@"
  fi
}

VERSION=$(sed -n "s/^ *VERSION = '\(.*\)'.*/\1/p" lib/smart_proxy_dcdash/version.rb)
[ -n "$VERSION" ] || { echo "$0: no VERSION in lib/smart_proxy_dcdash/version.rb" >&2; exit 1; }
gemfile=smart_proxy_dcdash-$VERSION.gem

rm -rf pkg
mkdir -p pkg/stage
gem_cmd build --silent smart_proxy_dcdash.gemspec --output "pkg/$gemfile"

# package name, gem directory, dependency, packager
build() {
  name=$1
  gem_cmd install --local --ignore-dependencies --no-document --no-user-install \
    --install-dir "pkg/stage/$name" "pkg/$gemfile" >/dev/null
  rm -rf "pkg/stage/$name/cache" "pkg/stage/$name/build_info" "pkg/stage/$name/doc" \
    "pkg/stage/$name/extensions" "pkg/stage/$name/plugins" "pkg/stage/$name/bin"
  sed -e "s|@PKG_NAME@|$name|g" -e "s|@VERSION@|$VERSION|g" -e "s|@GEM_DIR@|$2|g" -e "s|@DEPENDS@|$3|g" \
    packaging/nfpm.yaml > "pkg/stage/nfpm-$name.yaml"
  nfpm_cmd package --config "pkg/stage/nfpm-$name.yaml" --packager "$4" --target pkg/
}
build ruby-smart-proxy-dcdash /usr/share/rubygems-integration/all foreman-proxy deb
build rubygem-smart_proxy_dcdash /usr/share/gems foreman-proxy rpm
rm -rf pkg/stage
ls -1 pkg
