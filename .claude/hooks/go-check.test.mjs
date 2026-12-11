// Tests of the hook that checks a Go file after an edit:
// node --test .claude/hooks/go-check.test.mjs
import { test } from 'node:test'
import assert from 'node:assert/strict'
import { spawnSync } from 'node:child_process'
import { mkdirSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from 'node:fs'
import { tmpdir } from 'node:os'
import path from 'node:path'
import { fileURLToPath } from 'node:url'

const hook = fileURLToPath(new URL('./go-check.sh', import.meta.url))
const projectDir = fileURLToPath(new URL('../..', import.meta.url))

const goMod = 'module example.com/check\n\ngo 1.22\n'
const clean = 'package check\n\nimport "fmt"\n\nfunc Hello() {\n\tfmt.Println("hello")\n}\n'
const unformatted = 'package check\n\nimport "fmt"\n\nfunc Hello() {\n    fmt.Println("hello")\n}\n'
const vetFinding = 'package check\n\nimport "fmt"\n\nfunc Hello() {\n\tfmt.Printf("%d\\n", "text")\n}\n'
const broken = 'package check\n\nfunc Hello( {\n}\n'
const tagged = (constraint, body) => `//go:build ${constraint}\n\n${body}`
// A comment line of 101 columns.
const wideComment = `package check\n\n// ${'w'.repeat(98)}\nfunc Wide() {}\n`

// A module's comment check, as each deployable keeps one in test/comments: it reports every comment
// line wider than 100 columns as <path in the module>:<line>.
const commentCheck = `//go:build comments

package comments

import (
	"bufio"
	"io/fs"
	"os"
	"path/filepath"
	"strings"
	"testing"
	"unicode/utf8"
)

func TestEveryCommentKeepsItsWidth(t *testing.T) {
	filepath.WalkDir("../..", func(path string, entry fs.DirEntry, err error) error {
		if err != nil || entry.IsDir() || !strings.HasSuffix(path, ".go") {
			return err
		}
		file, err := os.Open(path)
		if err != nil {
			return err
		}
		defer file.Close()
		relative, _ := filepath.Rel("../..", path)
		lines := bufio.NewScanner(file)
		for number := 1; lines.Scan(); number++ {
			line := lines.Text()
			if strings.HasPrefix(strings.TrimSpace(line), "//") && utf8.RuneCountInString(line) > 100 {
				t.Errorf("%s:%d: a comment line of %d columns, wider than 100", filepath.ToSlash(relative), number, utf8.RuneCountInString(line))
			}
		}
		return nil
	})
}
`

// A temporary directory holding the given files, removed after the test.
function tree(t, files) {
  const dir = mkdtempSync(path.join(tmpdir(), 'go-check-'))
  t.after(() => rmSync(dir, { recursive: true, force: true }))
  for (const [name, text] of Object.entries(files)) {
    mkdirSync(path.dirname(path.join(dir, name)), { recursive: true })
    writeFileSync(path.join(dir, name), text)
  }
  return dir
}

function run(file) {
  const result = spawnSync('sh', [hook, file], { encoding: 'utf8' })
  return { code: result.status, err: result.stderr }
}

test('passes a formatted file whose package go vet accepts', (t) => {
  const dir = tree(t, { 'go.mod': goMod, 'check.go': clean })
  assert.deepEqual(run(path.join(dir, 'check.go')), { code: 0, err: '' })
})

test('reports a file that gofmt would change', (t) => {
  const dir = tree(t, { 'go.mod': goMod, 'check.go': unformatted })
  const { code, err } = run(path.join(dir, 'check.go'))
  assert.equal(code, 2)
  assert.match(err, /gofmt would change .*check\.go/)
})

test('reports the findings of go vet for the package', (t) => {
  const dir = tree(t, { 'go.mod': goMod, 'check.go': vetFinding })
  const { code, err } = run(path.join(dir, 'check.go'))
  assert.equal(code, 2)
  assert.match(err, /go vet reports for the package in .*\. A build error of a change that still spans other files waits/)
  assert.match(err, /Printf/)
})

test('reports a file that does not parse, without running go vet', (t) => {
  const dir = tree(t, { 'go.mod': goMod, 'check.go': broken })
  const { code, err } = run(path.join(dir, 'check.go'))
  assert.equal(code, 2)
  assert.match(err, /gofmt cannot parse/)
  assert.doesNotMatch(err, /go vet reports/)
})

test('runs go vet in the module of a file in a nested package', (t) => {
  const dir = tree(t, { 'go.mod': goMod, 'internal/check/check.go': vetFinding })
  const { code, err } = run(path.join(dir, 'internal/check/check.go'))
  assert.equal(code, 2)
  assert.match(err, /go vet reports/)
})

test('vets a file with a build constraint under the tags that it names', (t) => {
  const dir = tree(t, { 'go.mod': goMod, 'check.go': tagged('scenario', clean) })
  assert.deepEqual(run(path.join(dir, 'check.go')), { code: 0, err: '' })
  const found = tree(t, { 'go.mod': goMod, 'check.go': tagged('contract || !scenario', vetFinding) })
  const { code, err } = run(path.join(found, 'check.go'))
  assert.equal(code, 2)
  assert.match(err, /Printf/)
})

test("reports the edited file's comment lines that its module's comment check finds", (t) => {
  const dir = tree(t, {
    'go.mod': goMod,
    'check.go': wideComment,
    'other/other.go': wideComment.replace('package check', 'package other'),
    'test/comments/comments_test.go': commentCheck,
  })
  const { code, err } = run(path.join(dir, 'check.go'))
  assert.equal(code, 2)
  assert.match(err, /check\.go:3: a comment line of 101 columns, wider than 100/)
  assert.doesNotMatch(err, /other\.go/)
  assert.deepEqual(run(path.join(dir, 'test/comments/comments_test.go')), { code: 0, err: '' })
})

test('checks no comment width in a module without a comment check', (t) => {
  const dir = tree(t, { 'go.mod': goMod, 'check.go': wideComment })
  assert.deepEqual(run(path.join(dir, 'check.go')), { code: 0, err: '' })
})

test('checks only the format of a file outside a module', (t) => {
  const dir = tree(t, { 'check.go': vetFinding })
  assert.deepEqual(run(path.join(dir, 'check.go')), { code: 0, err: '' })
})

test('checks only the format of a file under testdata/', (t) => {
  const dir = tree(t, { 'go.mod': goMod, 'testdata/check.go': vetFinding })
  assert.deepEqual(run(path.join(dir, 'testdata/check.go')), { code: 0, err: '' })
})

test('resolves a relative path against the working directory', (t) => {
  const dir = tree(t, { 'go.mod': goMod, 'check.go': unformatted })
  const result = spawnSync('sh', [hook, 'check.go'], { cwd: dir, encoding: 'utf8' })
  assert.equal(result.status, 2)
  assert.match(result.stderr, /gofmt would change/)
})

test('passes a missing file and an empty path', () => {
  assert.deepEqual(run('/nonexistent/check.go'), { code: 0, err: '' })
  assert.deepEqual(run(''), { code: 0, err: '' })
})

test('the PostToolUse hook in settings.json sends an edited Go file to this script', (t) => {
  const settings = JSON.parse(readFileSync(path.join(projectDir, '.claude/settings.json'), 'utf8'))
  const { command } = settings.hooks.PostToolUse.find((entry) => entry.matcher === 'Edit|Write').hooks[0]
  const dir = tree(t, { 'go.mod': goMod, 'check.go': unformatted })
  const result = spawnSync('sh', ['-c', command], {
    input: JSON.stringify({ tool_input: { file_path: path.join(dir, 'check.go') } }),
    encoding: 'utf8',
    env: { ...process.env, CLAUDE_PROJECT_DIR: projectDir },
  })
  assert.equal(result.status, 2)
  assert.match(result.stderr, /gofmt would change/)
})
