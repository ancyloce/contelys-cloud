#!/bin/sh
# PostToolUse hook for an Edit or Write of a Go file, called with the file's path by the hook in
# .claude/settings.json. It reports a file that gofmt cannot parse or would change, and the findings
# of go vet for the file's package, run in the file's own module with GOWORK=off so that it builds
# against that module's pinned dependencies.
# Findings go to stderr with exit code 2, the code that shows a PostToolUse hook's output to the
# agent; exit code 0 would show it to no one. A file outside a module, or under testdata/, gets
# gofmt only.

f=$1
case "$f" in
  '') exit 0 ;;
  /*) ;;
  *) f=$PWD/$f ;;
esac
[ -f "$f" ] || exit 0

found=0
report() {
  printf '%s\n' "$1" >&2
  found=1
}

if ! formatted=$(gofmt -l "$f" 2>&1); then
  report "gofmt cannot parse $f:
$formatted"
  exit 2
fi
[ -n "$formatted" ] && report "gofmt would change $f: run gofmt -w on it."

case "$f" in
  */testdata/*) ;;
  *)
    dir=$(dirname "$f")
    module=$dir
    while [ "$module" != / ] && [ ! -f "$module/go.mod" ]; do
      module=$(dirname "$module")
    done
    if [ -f "$module/go.mod" ] && ! vet=$(cd "$dir" && GOWORK=off go vet . 2>&1); then
      report "go vet reports for the package in $dir:
$vet"
    fi
    ;;
esac

[ "$found" -eq 0 ] || exit 2
exit 0
