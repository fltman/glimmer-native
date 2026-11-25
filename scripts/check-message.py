#!/usr/bin/env python3 -I
"""The commit message promises only what the commit holds.

    scripts/check-message.py <file with the commit message>     exit 0 = holds

On 2026-11-25 a commit said "Manual: layers, paths, view" while the manual edits had never been
written: the script that made them failed in a heredoc, the command went on after it, and the gate
had nothing to catch it with (fixed afterwards in f9cd650). This compares what the message names with
what is changed in the working tree (the gate stages everything with `git add -A` right after):

  - a "Manual:" line           → something under site/manual/ or site/faq.md is changed
  - "Config/menus-en.txt"       → that file is changed
  - "site/agents.md"            → that file is changed
  - "TESTING-NOTES"             → docs/TESTING-NOTES.md is changed
  - a "Tests:" line naming Xxx  → each named test file or suite name occurs in a changed test file
"""
import os, re, subprocess, sys

root = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
message = open(sys.argv[1], encoding="utf8").read()
status = subprocess.run(["git", "-C", root, "status", "--porcelain"], capture_output=True, text=True, check=True).stdout
changed = [line[3:].split(" -> ")[-1].strip('"') for line in status.splitlines() if line.strip()]
problems = []

def touched(pred): return any(pred(p) for p in changed)

if re.search(r'(?<!")\bManual:\s+[a-z]', message) and not touched(lambda p: p.startswith("site/manual/") or p == "site/faq.md"):
    problems.append('the message says "Manual:", but nothing in site/manual/ or site/faq.md is changed')
for name, path in [("Config/menus-en.txt", "Config/menus-en.txt"), ("site/agents.md", "site/agents.md"), ("TESTING-NOTES", "docs/TESTING-NOTES.md")]:
    if name in message and not touched(lambda p, path=path: p == path):
        problems.append(f"the message names {name}, but {path} is not changed")

tests_line = re.search(r"(?ms)\bTests:\s*(.+?)(?:\.\s*(?:Manual:|$)|\n\s*\n|\Z)", message)
if tests_line:
    test_files = [p for p in changed if "/Tests/" in p and p.endswith(".swift")]
    texts = "".join(open(os.path.join(root, p), encoding="utf8").read() for p in test_files if os.path.exists(os.path.join(root, p)))
    for suite in set(re.findall(r"\b([A-Z][A-Za-z]+Tests)\b", tests_line.group(1))):
        if suite not in texts:
            problems.append(f"the message names {suite} under Tests:, but no changed test file has it")

for p in problems: print("✘ " + p)
if problems:
    sys.exit(1)
print("The message names nothing the commit doesn't hold.")
