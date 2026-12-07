#!/bin/bash
# Self-test for the commit-message attribution check: only AI attribution is blocked,
# ordinary mentions of "Claude" (CLAUDE.md, .claude/, Claude Code features) are fine.
# Run: scripts/test-commit-msg.sh
set -u
cd "$(dirname "$0")/.."
tmp=$(mktemp)
trap 'rm -f "$tmp"' EXIT
fails=0

run_hook() { # $1 = message file
  bash .githooks/commit-msg "$1"
}

expect() { # expect pass|fail <message>
  printf '%b' "$2" > "$tmp"
  if run_hook "$tmp" >/dev/null 2>&1; then got=pass; else got=fail; fi
  if [ "$got" = "$1" ]; then
    echo "ok    $1: $(printf '%b' "$2" | tr '\n' '|')"
  else
    echo "FAIL  expected $1, got $got: $(printf '%b' "$2" | tr '\n' '|')"
    fails=$((fails + 1))
  fi
}

# Must pass
expect pass 'docs: update CLAUDE.md\n'
expect pass 'feat: add Claude Code agent support\n'
expect pass 'chore: .claude/skills cleanup\n'
expect pass 'fix: handle Co-Authored-By trailers from humans\n\nCo-Authored-By: Jane Doe <jane@example.com>\n'
expect pass 'fix: x\n\n# Co-Authored-By: Claude <noreply@anthropic.com>\n# Generated with Claude Code\n'
expect pass 'fix: x\n\n# ------------------------ >8 ------------------------\ndiff --git a/f b/f\n+Co-Authored-By: Claude <noreply@anthropic.com>\n'
# Must fail
expect fail 'feat: x\n\nCo-Authored-By: Claude <noreply@anthropic.com>\n'
expect fail 'feat: x\n\nco-authored-by: Claude Sonnet 5.5 <someone@example.com>\n'
expect fail 'feat: x\n\nCo-Authored-By: Some Bot <noreply@anthropic.com>\n'
expect fail 'feat: x\n\n🤖 Generated with [Claude Code](https://claude.com/claude-code)\n'
expect fail 'feat: x\n\ngenerated with claude code\n'
expect fail 'feat: x\n\nhttps://claude.ai/code/session_01abc\n'
expect fail 'feat: x\n\nClaude-Session: https://example.com/s/1\n'
expect fail 'feat: x\n\nwritten with help from Anthropic\n'
expect fail 'feat: x\n\nANTHROPIC.\n'

if [ "$fails" -ne 0 ]; then echo "$fails case(s) failed" >&2; exit 1; fi
echo "all cases passed"
