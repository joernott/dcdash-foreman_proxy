#!/bin/sh
# Runs the tests and RuboCop in a Ruby container (docker or podman):
#   scripts/test.sh [ruby image, default ruby:3.3] [smart-proxy branch, default develop]
set -e
cd "$(dirname "$0")/.."
image=${1:-ruby:3.3}
branch=${2:-develop}
engine=$(command -v docker || command -v podman)
exec "$engine" run --rm --user "$(id -u):$(id -g)" -e HOME=/tmp -v "$PWD:/src:Z" -w /src -e SMART_PROXY_BRANCH="$branch" -e BUNDLE_PATH=/src/vendor/bundle \
  "$image" sh -c 'rm -f Gemfile.lock && bundle install --quiet && bundle exec rake test && bundle exec rubocop'
