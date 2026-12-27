#!/bin/bash
# After a pull request is opened or merged, reminds Claude to put what it taught into the UI polish skill.
# Reads the tool call as JSON on stdin and only ever prints a reminder: it never edits, pushes or blocks.
command -v jq >/dev/null || exit 0
input=$(cat)
tool=$(jq -r '.tool_name // ""' <<<"$input" 2>/dev/null) || exit 0
cmd=$(jq -r '.tool_input.command // ""' <<<"$input")
api='gh api[^|;&]*'
event=""
case "$tool" in
  *create_pull_request) event=opened ;;
  *merge_pull_request) event=merged ;;
  Bash)
    if grep -qE "gh pr merge|${api}pulls/[^ /]+/merge" <<<"$cmd"; then event=merged
    elif grep -qE "gh pr create" <<<"$cmd"; then event=opened
    # A POST to .../pulls has fields. Listing pull requests has none, or says GET.
    elif grep -E "${api}/pulls['\"]?( |$)" <<<"$cmd" | grep -E -- '(-f|-F|--field|--raw-field|--input)[ =]' | grep -qvE -- '(-X|--method)[ =]*GET'; then event=opened
    fi ;;
esac
[ -n "$event" ] || exit 0
skill=.claude/skills/six-prompt-ui-polish/SKILL.md
cd "${CLAUDE_PROJECT_DIR:-.}" 2>/dev/null || exit 0
if [ "$event" = opened ]; then
  # Already part of this pull request: nothing to ask for.
  git diff --quiet origin/main...HEAD -- "$skill" 2>/dev/null || exit 0
  msg="A pull request was just opened and it doesn't change $skill. If the work taught something about polishing a screen (a prompt that didn't fit, a value that worked, a mistake a screenshot caught), add it under \"Learned on Lilac\" in that file and push it to the same pull request before merging."
else
  msg="A pull request was just merged. If it taught something about polishing a screen that $skill doesn't say yet, add it under \"Learned on Lilac\" in the next pull request."
fi
msg="$msg One line each: what went wrong, then what to do. Correct or remove a line that proved wrong instead of adding a second one. If there is no real lesson, change nothing and say so. No names, body numbers, goals or keys: this repo is public."
jq -n --arg m "$msg" '{hookSpecificOutput:{hookEventName:"PostToolUse",additionalContext:$m}}'
