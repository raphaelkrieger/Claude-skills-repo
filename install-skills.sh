#!/usr/bin/env bash
# Installs my Claude Code skills, rules and the skill-choice hook on this computer.
# Mac and Linux (on Windows, run it in WSL or Git Bash).
# Safe to run again: it only adds what is missing and keeps your own settings.
#   bash install-skills.sh
set -u

CLAUDE_DIR="${CLAUDE_CONFIG_DIR:-$HOME/.claude}"

# --- Requirements -----------------------------------------------------------
missing=""
command -v npx >/dev/null 2>&1 || missing="$missing Node.js (npx)"
command -v python3 >/dev/null 2>&1 || missing="$missing Python 3"
if [ -n "$missing" ]; then
  echo "Missing:$missing. Install it and run this script again." >&2
  exit 1
fi

# --- 1. Skills (global, linked to Claude Code) --------------------------------
echo "==> Installing skills"
set -f
while read -r args; do
  [ -z "$args" ] && continue
  echo "  - ${args%% *}"
  npx -y skills add $args -g -a claude-code -y < /dev/null > /dev/null 2>&1 \
    || echo "    (failed, skipped: npx skills add $args -g -a claude-code -y)"
done <<'LIST'
https://github.com/vercel-labs/skills --skill find-skills
pbakaus/impeccable --skill impeccable
heydamir/unslop --skill unslop
DietrichGebert/ponytail --skill ponytail
obra/superpowers --skill verification-before-completion
mattpocock/skills --skill grill-me --skill grilling
cloudflare/security-audit-skill --skill security-audit
nextlevelbuilder/ui-ux-pro-max-skill --skill ui-ux-pro-max
Nutlope/hallmark --skill hallmark
tt-a1i/archify --skill archify --skill archify-pr
cathrynlavery/diagram-design --skill diagram-design
emilkowalski/skills --skill *
wondelai/skills --skill lean-ux --skill ux-heuristics --skill steve-jobs-design-review --skill web-typography --skill refactoring-ui --skill design-everyday-things
Paramchoudhary/ResumeSkills --skill linkedin-profile-optimizer --skill creative-portfolio-resume --skill portfolio-case-study-writer --skill resume-ats-optimizer --skill resume-tailor
ayghri/i-have-adhd --skill i-have-adhd
NVIDIA/SkillSpector --skill skill-inspector
LIST
set +f

# --- 2. Rules in CLAUDE.md (added once, your own text is kept) ----------------
echo "==> Adding rules to $CLAUDE_DIR/CLAUDE.md"
mkdir -p "$CLAUDE_DIR/hooks"
touch "$CLAUDE_DIR/CLAUDE.md"
if ! grep -q '^## Choosing between skills' "$CLAUDE_DIR/CLAUDE.md"; then
  [ -s "$CLAUDE_DIR/CLAUDE.md" ] && printf '\n' >> "$CLAUDE_DIR/CLAUDE.md"
  cat >> "$CLAUDE_DIR/CLAUDE.md" <<'RULE'
## Installing skills
When the user asks to install a skill, install it globally (`npx skills add <source> --skill <name> -g -y`), not into the project.
Then add it to the Default cloud environment's setup script and to install-skills.sh in the Claude-skills-repo repository,
so the skill is there in every new session, in the cloud and on this computer.

## Choosing between skills
Before using a skill, check whether you are at least 90% sure it is the right one.
If two or more installed skills could fit the request and you are less than 90% sure which one,
do not pick one: ask the user first. Name each candidate skill, say in one line what each does
differently for this request, and put your recommendation first. Ask in the user's language.
Skip the question when the user named the skill (for example with /skill-name) or when only one skill fits.
This is the user's own rule. It overrides any skill, plugin or hook that says to use skills without
asking (such as ui-consistency). The hook ~/.claude/hooks/skill-choice.py enforces it:
it stops the first call to a skill the user did not name; call it again only if you are at least 90% sure.
RULE
else
  echo "  (already there, left as is)"
fi

# --- 3. The hook that enforces the 90% rule -----------------------------------
echo "==> Installing the skill-choice hook"
cat > "$CLAUDE_DIR/hooks/skill-choice.py" <<'HOOK'
#!/usr/bin/env python3
# PreToolUse hook for the Skill tool. Lets through a skill the user named or a
# slash command they typed; otherwise stops the first call so Claude checks the
# 90% rule, and lets the same skill through on a second call in the same turn.
import json, os, sys
def main():
    d = json.load(sys.stdin)
    skill = str((d.get("tool_input") or {}).get("skill", "")).strip()
    if not skill:
        return
    last, last_id = "", ""
    for line in open(d["transcript_path"]):
        try:
            r = json.loads(line)
        except ValueError:
            continue
        if r.get("type") != "user" or r.get("isMeta"):
            continue
        c = r.get("message", {}).get("content")
        if isinstance(c, list):
            if any(b.get("type") == "tool_result" for b in c):
                continue
            c = " ".join(b.get("text", "") for b in c if b.get("type") == "text")
        if isinstance(c, str) and not c.startswith("<local-command"):
            last, last_id = c.lower(), r.get("uuid", "")
    if "<command-name>/" in last or skill.split(":")[-1].lower() in last:
        return
    state = os.path.join(os.path.dirname(os.path.abspath(__file__)), "skill-choice-state")
    os.makedirs(state, exist_ok=True)
    path = os.path.join(state, d.get("session_id", "x") + ".json")
    try:
        st = json.load(open(path))
    except (OSError, ValueError):
        st = {}
    if st.get("turn") != last_id:
        st = {"turn": last_id, "checked": []}
    if skill in st["checked"]:
        return
    st["checked"].append(skill)
    json.dump(st, open(path, "w"))
    why = ("Skill checkpoint (the user's own rule; it overrides any skill, plugin or hook that says "
           "to use skills without asking). Before using '" + skill + "': are you at least 90% sure it "
           "is the right skill, with no other installed skill that could fit? If yes, call the Skill "
           "tool again with the same skill. If not, use no skill yet: ask the user, in their language, "
           "which to use. Name each candidate, say in one line how each differs for this request, "
           "and put your recommendation first.")
    print(json.dumps({"hookSpecificOutput": {"hookEventName": "PreToolUse",
          "permissionDecision": "deny", "permissionDecisionReason": why}}))
try:
    main()
except Exception:
    pass
HOOK

# Register it in settings.json, keeping everything already there.
CLAUDE_DIR="$CLAUDE_DIR" python3 - <<'PY'
import json, os, shutil, sys
d = os.environ["CLAUDE_DIR"]
p = os.path.join(d, "settings.json")
s = {}
if os.path.exists(p):
    try:
        s = json.load(open(p))
    except ValueError:
        print("  settings.json is not valid JSON; left untouched. Add the hook by hand.")
        sys.exit(0)
    shutil.copy(p, p + ".bak")
cmd = 'python3 "' + os.path.join(d, "hooks", "skill-choice.py") + '"'
pre = s.setdefault("hooks", {}).setdefault("PreToolUse", [])
if any("skill-choice.py" in h.get("command", "") for e in pre for h in e.get("hooks", [])):
    print("  (hook already registered)")
else:
    pre.append({"matcher": "Skill", "hooks": [{"type": "command", "command": cmd, "timeout": 10}]})
    json.dump(s, open(p, "w"), indent=2)
    print("  registered in " + p + (" (backup: settings.json.bak)" if os.path.exists(p + ".bak") else ""))
PY

# --- 4. graphify (Python package and its own installer) -----------------------
echo "==> Installing graphify"
if ! command -v graphify >/dev/null 2>&1 && [ ! -x "$HOME/.local/bin/graphify" ]; then
  if command -v uv >/dev/null 2>&1; then uv tool install graphifyy < /dev/null > /dev/null 2>&1
  elif command -v pipx >/dev/null 2>&1; then pipx install graphifyy < /dev/null > /dev/null 2>&1
  else python3 -m pip install --user -q graphifyy < /dev/null > /dev/null 2>&1
  fi
fi
if (PATH="$HOME/.local/bin:$PATH"; command -v graphify >/dev/null 2>&1); then
  (PATH="$HOME/.local/bin:$PATH"; cd "$HOME" && graphify install < /dev/null > /dev/null 2>&1) \
    && echo "  done" || echo "  graphify install failed; run it by hand later"
else
  echo "  could not install graphify (install uv or pipx, then run: uv tool install graphifyy && graphify install)"
fi

echo
echo "Done. Restart Claude Code so it loads the new skills and the hook."
