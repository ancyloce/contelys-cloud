#!/bin/sh
# PostToolUse hook for an Edit or Write of a Go file, called with the file's path by the hook in
# .claude/settings.json. It reports a file that gofmt cannot parse or would change, and the findings
# of go vet for the file's package, run in the file's own module with GOWORK=off so that it builds
# against that module's pinned dependencies, and under the build tags that the file's //go:build
# line names. In a module that keeps a comment check in test/comments, it also runs that check and
# reports the comment lines of the edited file that are too wide.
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
  */testdata/*) module= ;;
  *)
    module=$(dirname "$f")
    while [ "$module" != / ] && [ ! -f "$module/go.mod" ]; do
      module=$(dirname "$module")
    done
    ;;
esac

if [ -n "$module" ] && [ -f "$module/go.mod" ]; then
  dir=$(dirname "$f")
  # The names that the //go:build line requires, such as scenario in "contract || scenario":
  # neither a negated name, nor ignore, nor a Go release such as go1.22.
  tags=$(sed -n 's|^//go:build ||p' "$f" | head -n 1 | tr -c 'A-Za-z0-9_.!' '\n' |
    grep -E '^[A-Za-z_][A-Za-z0-9_.]*$' | grep -v -E '^(ignore|go1(\.[0-9]+)*)$' | paste -s -d, -)
  if ! vet=$(cd "$dir" && GOWORK=off go vet -tags "$tags" . 2>&1); then
    report "go vet reports for the package in $dir. A build error of a change that still spans other files waits until the change is complete:
$vet"
  fi
  # Each deployable's lint runs its own comment check, whose lines name a file by its path in the
  # module, after a space.
  if [ -d "$module/test/comments" ]; then
    relative=${f#"$module"/}
    wide=$(cd "$module" && GOWORK=off go test -tags comments -count=1 ./test/comments/ 2>&1 |
      grep -F " $relative:")
    [ -n "$wide" ] && report "the comment check of $module reports for $relative:
$wide"
  fi
fi

[ "$found" -eq 0 ] || exit 2
exit 0
