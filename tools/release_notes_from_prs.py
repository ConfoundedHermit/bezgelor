#!/usr/bin/env python3
"""Build a release's entry for apps/bezgelor_world/priv/release_notes.json from the pull requests of its milestone.

    python3 -I tools/release_notes_from_prs.py --milestone 1.2.2 --title "..." [--date 2026-12-12]
    python3 -I tools/release_notes_from_prs.py --milestone 1.2.2 --title "..." --write
    python3 -I tools/release_notes_from_prs.py --milestone 1.2.2 --title "..." --open   # a dry run on open pull requests
    python3 -I tools/release_notes_from_prs.py --from-json prs.json --version 1.2.2 --title "..."

Pull requests do not edit the notes file. Each one that changes what a player sees carries a section in its
description, and this script collects them when the release is built:

    ## Release note
    Section: fixed
    Group: Esper
    Text: Crush now hits the enemies around its target as well as the target.
    Credit: Reported by players

`Section` is new, improved, fixed or known_issues. `Group` is Everyone, a class, Quests, World or Website (or
another heading of up to 40 characters). `Text` is one plain sentence of up to 240 characters. `Credit` is optional.
A change players do not see (a test, a refactor) says `## Release note` followed by `None`. A section inside a
fenced code block (an example of the format) is not read.

A merged pull request on the milestone with neither form is an error, so none is forgotten. The text is checked
the way the server checks it (BezgelorWorld.BugReport.ReleaseNotes.Parser): no markup, issue ids, commit
hashes or names we do not publish. Within a section the groups come in the order the notes page uses: Everyone,
the classes, Quests, World, Website, then any other, and a pull request keeps its number order inside a group.

Without --write the entry is printed as JSON. With --write it is put at the top of the notes file; then run
`python3 -I tools/release_notes.py` and commit both. Standard library and the `gh` command only.
"""
import argparse
import datetime
import json
import os
import re
import subprocess
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
SOURCE = os.path.join(ROOT, "apps", "bezgelor_world", "priv", "release_notes.json")
REPO = "jrimmer/bezgelor"

SECTIONS = ("new", "improved", "fixed", "known_issues")
CLASSES = ("Engineer", "Esper", "Medic", "Spellslinger", "Stalker", "Warrior")
FIXED_GROUPS = ("Everyone", "Quests", "World", "Website")
MAX_TEXT = 240
MAX_GROUP = 40

HEADING = re.compile(r"^#{1,6}\s*release note\s*$", re.IGNORECASE)
ANY_HEADING = re.compile(r"^#{1,6}\s")
FIELD = re.compile(r"^(section|group|text|credit)\s*:\s*(.*)$", re.IGNORECASE)
FENCE = re.compile(r"^(```|~~~)")


class NoteError(Exception):
    pass


def check_text(text, where):
    """The server's checks on a line of player text (a copy of the Parser's rules)."""
    if not text or not text.strip():
        raise NoteError(f"{where}: empty text")
    if text != text.strip():
        raise NoteError(f"{where}: text with surrounding spaces")
    if len(text) > MAX_TEXT:
        raise NoteError(f"{where}: text longer than {MAX_TEXT} characters ({len(text)})")
    if re.search(r"[<>&]", text):
        raise NoteError(f"{where}: markup characters in the text")
    if re.search(r"\b(bez|bz)-[0-9a-z]+\b", text, re.IGNORECASE):
        raise NoteError(f"{where}: an issue id in the text")
    for word in re.split(r"[^0-9A-Za-z]+", text):
        if re.fullmatch(r"[0-9a-f]{7,40}", word) and re.search(r"\d", word) and re.search(r"[a-f]", word):
            raise NoteError(f"{where}: a commit hash in the text")
    if re.search(r"\b([c]laude|[a]nthropic|ai|llm|llms)\b", text, re.IGNORECASE):
        raise NoteError(f"{where}: a name we do not publish in the text")
    return text


def without_code_blocks(lines):
    """The lines outside fenced code blocks (``` or ~~~): a description that shows the format in an example is
    not taken at its example's word."""
    out, fence = [], None
    for line in lines:
        m = FENCE.match(line.strip())
        if fence is None and m:
            fence = m.group(1)
        elif fence is not None and line.strip().startswith(fence):
            fence = None
        elif fence is None:
            out.append(line)
    return out


def parse_body(body, where="pull request"):
    """The release note of a description: a dict (section, group, text, credit), the string "none", or None
    when the description has no such section."""
    lines = without_code_blocks((body or "").replace("\r\n", "\n").split("\n"))
    start = next((i for i, line in enumerate(lines) if HEADING.match(line.strip())), None)
    if start is None:
        return None
    block = []
    for line in lines[start + 1:]:
        if ANY_HEADING.match(line.strip()):
            break
        block.append(line.strip())
    block = [line for line in block if line]
    if not block:
        raise NoteError(f"{where}: the Release note section is empty (write the fields, or None)")
    if re.fullmatch(r"none\b.*", block[0], re.IGNORECASE) and not FIELD.match(block[0]):
        return "none"
    fields = {}
    for line in block:
        m = FIELD.match(line)
        if m:
            fields[m.group(1).lower()] = m.group(2).strip()
    section = fields.get("section", "").lower()
    if section not in SECTIONS:
        raise NoteError(f"{where}: Section must be one of {', '.join(SECTIONS)} (got {section!r})")
    group = fields.get("group")
    if not group:
        raise NoteError(f"{where}: Group is missing")
    if len(group) > MAX_GROUP:
        raise NoteError(f"{where}: Group is longer than {MAX_GROUP} characters")
    check_text(group, f"{where} group")
    text = check_text(fields.get("text", ""), where)
    credit = fields.get("credit") or None
    if credit:
        check_text(credit, f"{where} credit")
    return {"section": section, "group": group, "text": text, "credit": credit}


def group_rank(group):
    if group == "Everyone":
        return (0, "")
    if group in CLASSES:
        return (1, group)
    if group in FIXED_GROUPS:
        return (1 + FIXED_GROUPS.index(group), "")
    return (9, group)


def build_entry(prs, version, title, date):
    """The notes entry of `prs` (dicts with number, title, body). Returns (entry, skipped, errors)."""
    items = {key: [] for key in SECTIONS}
    skipped, errors = [], []
    for pr in sorted(prs, key=lambda p: p["number"]):
        where = f"#{pr['number']}"
        try:
            note = parse_body(pr.get("body"), where)
        except NoteError as e:
            errors.append(str(e))
            continue
        if note is None:
            errors.append(f"{where}: no Release note section ({pr.get('title', '')[:60]})")
        elif note == "none":
            skipped.append(pr["number"])
        else:
            items[note["section"]].append((pr["number"], note))
    entry = {"version": version, "date": date, "title": title}
    for key in SECTIONS:
        ordered = sorted(items[key], key=lambda it: (group_rank(it[1]["group"]), it[0]))
        out = []
        for _, note in ordered:
            item = {"text": note["text"], "group": note["group"]}
            if note["credit"]:
                item["credit"] = note["credit"]
            out.append(item)
        if out:
            entry[key] = out
    return entry, skipped, errors


def fetch(milestone, include_open):
    state = "open" if include_open else "merged"
    out = subprocess.run(
        ["gh", "pr", "list", "-R", REPO, "--state", state, "--search", f'milestone:"{milestone}"',
         "--json", "number,title,body", "--limit", "1000"],
        check=True, capture_output=True, text=True,
    ).stdout
    return json.loads(out)


def write_entry(entry, path=SOURCE):
    with open(path, encoding="utf-8") as f:
        entries = json.load(f)
    if any(e.get("version") == entry["version"] for e in entries):
        raise SystemExit(f"{path} already has an entry for {entry['version']}")
    entries.insert(0, entry)
    with open(path, "w", encoding="utf-8", newline="\n") as f:
        json.dump(entries, f, indent=2, ensure_ascii=False)
        f.write("\n")


def main(argv):
    p = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    p.add_argument("--milestone", help="the release's milestone, e.g. 1.2.2 (also its version)")
    p.add_argument("--version", help="the entry's version when it differs from the milestone")
    p.add_argument("--title", required=True, help="the entry's headline (written by a person)")
    p.add_argument("--date", default=datetime.date.today().isoformat())
    p.add_argument("--open", action="store_true", help="read open pull requests instead of merged ones (a dry run)")
    p.add_argument("--from-json", help="a file of pull requests (number, title, body) instead of GitHub")
    p.add_argument("--write", action="store_true", help="put the entry at the top of the notes file")
    args = p.parse_args(argv)

    version = args.version or args.milestone
    if not version or not re.fullmatch(r"\d+\.\d+\.\d+", version):
        p.error("give --milestone (or --version) as MAJOR.MINOR.PATCH")
    if args.from_json:
        with open(args.from_json, encoding="utf-8") as f:
            prs = json.load(f)
    elif args.milestone:
        prs = fetch(args.milestone, args.open)
    else:
        p.error("give --milestone or --from-json")

    entry, skipped, errors = build_entry(prs, version, args.title, args.date)
    for e in errors:
        print(f"error: {e}", file=sys.stderr)
    if errors:
        return 1
    if not any(entry.get(k) for k in SECTIONS):
        print("error: no pull request has a release note", file=sys.stderr)
        return 1
    print(f"{sum(len(entry.get(k, [])) for k in SECTIONS)} items from {len(prs) - len(skipped)} pull requests; "
          f"{len(skipped)} with no player-visible change", file=sys.stderr)
    if args.write:
        write_entry(entry)
        print(f"wrote the {version} entry to {SOURCE}; now run: python3 -I tools/release_notes.py", file=sys.stderr)
    else:
        print(json.dumps(entry, indent=2, ensure_ascii=False))
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
