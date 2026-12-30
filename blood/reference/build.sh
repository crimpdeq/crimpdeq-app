#!/bin/sh
# Compiles the reference: the app's own lib/, with stubs for the two Flutter
# plugins its models import. Usage: build.sh DART SOURCE OUTPUT [exe|js]
set -eu
dart=$1
source=$2
kind=${4:-exe}
mkdir -p "$(dirname "$3")"
out=$(cd "$(dirname "$3")" && pwd)/$(basename "$3")
here=$(cd "$(dirname "$0")" && pwd)
app=$(cd "$here/../.." && pwd)
cache=${PUB_CACHE:-$HOME/.pub-cache}/hosted/pub.dev
version() { sed -n "/^  $1:/,/version:/s/.*version: \"\(.*\)\"/\1/p" "$app/pubspec.lock"; }
config=$(dirname "$out")/package_config.json
entry() { printf '{"name":"%s","rootUri":"file://%s","packageUri":"%s","languageVersion":"%s"}' "$@"; }
{
  printf '{"configVersion":2,"packages":['
  entry crimpdeq "$app/" lib/ 3.13; printf ,
  entry fl_chart "$here/stubs/fl_chart/" ./ 3.13; printf ,
  entry flutter_blue_plus "$here/stubs/flutter_blue_plus/" ./ 3.13; printf ,
  entry freezed_annotation "$cache/freezed_annotation-$(version freezed_annotation)/" lib/ 3.8; printf ,
  entry json_annotation "$cache/json_annotation-$(version json_annotation)/" lib/ 3.8; printf ,
  entry collection "$cache/collection-$(version collection)/" lib/ 3.4; printf ,
  entry meta "$cache/meta-$(version meta)/" lib/ 3.5
  printf ']}'
} > "$config"
cd "$here"
[ "$kind" = js ] && set -- -O4 || set --
"$dart" compile "$kind" "$@" --packages="$config" "$here/$source" -o "$out"
