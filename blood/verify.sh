#!/bin/sh
# Records what the app's Dart code prints for generated inputs, and gates the
# Blood port on printing the same bytes. Needs blood 0.0.25, dart and
# blood-anything on the PATH. Usage: verify.sh [SEEDS]
set -eu
cd "$(dirname "$0")"
seeds=${1:-10}
work=.ports
rm -rf "$work"
mkdir -p "$work"
reference/build.sh dart reference.dart "$work/reference"
{
  printf '{"kind":"cli","command":["./reference"],"cases":['
  comma=
  for scenario in protocol force calibration training; do
    seed=1
    while [ "$seed" -le "$seeds" ]; do
      printf '%s{"args":["%s","%s"]}' "$comma" "$scenario" "$seed"
      comma=,
      seed=$((seed + 1))
    done
  done
  printf ']}\n'
} > "$work/cases.json"
blood-anything app record "$work/cases.json" "$work/recording"
# As a binary: blood-anything takes a workspace for one that it generated.
blood build crimpdeq.main -o "$work/port"
blood-anything app gate "$work/recording" --binary "$work/port"
