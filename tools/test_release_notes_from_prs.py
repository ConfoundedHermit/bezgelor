#!/usr/bin/env python3
"""
Tests for release_notes_from_prs.py: reading a pull request's release note, ordering the groups, and refusing
text the server would refuse. Run:

    python3 -I tools/test_release_notes_from_prs.py
"""
import json
import os
import sys
import tempfile
import unittest
from pathlib import Path

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE))
import release_notes_from_prs as gen  # noqa: E402


def pr(number, body, title="a change"):
    return {"number": number, "title": title, "body": body}


def note(section, group, text, credit=None):
    lines = ["## What changes", "stuff", "", "## Release note", f"Section: {section}", f"Group: {group}", f"Text: {text}"]
    if credit:
        lines.append(f"Credit: {credit}")
    lines += ["", "## In-game test plan", "1. do it"]
    return "\n".join(lines)


class ParseBody(unittest.TestCase):
    def test_a_note_with_every_field(self):
        n = gen.parse_body(note("fixed", "Esper", "Crush hits more.", "Reported by players"))
        self.assertEqual(n, {"section": "fixed", "group": "Esper", "text": "Crush hits more.", "credit": "Reported by players"})

    def test_none_means_no_player_visible_change(self):
        self.assertEqual(gen.parse_body("Test only.\n\n## Release note\nNone\n"), "none")
        self.assertEqual(gen.parse_body("## release note\nnone (tests only)\n"), "none")

    def test_no_section_is_none_not_an_error_of_parsing(self):
        self.assertIsNone(gen.parse_body("Fixes #1. Test only."))
        self.assertIsNone(gen.parse_body(None))

    def test_the_section_ends_at_the_next_heading(self):
        n = gen.parse_body(note("new", "Quests", "A new quest line opens."))
        self.assertEqual(n["text"], "A new quest line opens.")

    def test_crlf_bodies(self):
        n = gen.parse_body(note("fixed", "World", "Doors open.").replace("\n", "\r\n"))
        self.assertEqual(n["group"], "World")

    def test_an_example_in_a_code_block_is_not_the_note(self):
        # A description that shows the format in a fenced block, then gives its own note (#1761's own body).
        body = "\n".join([
            "## What changes", "Each pull request describes it:", "", "```", "## Release note", "Section: fixed",
            "Group: Esper", "Text: Crush hits more.", "```", "", "~~~", "## Release note", "None", "~~~", "",
            "## Release note", "None",
        ])
        self.assertEqual(gen.parse_body(body), "none")

    def test_only_an_example_in_a_code_block_is_no_note(self):
        self.assertIsNone(gen.parse_body("```\n## Release note\nSection: fixed\nGroup: World\nText: Doors open.\n```\n"))

    def test_refusals(self):
        bad = {
            "unknown section": note("broken", "World", "Doors open."),
            "markup": note("fixed", "World", "Doors <b>open</b>."),
            "an issue id": note("fixed", "World", "Doors open (bez-1a2b)."),
            "a hash": note("fixed", "World", "Doors open since 9fe1c0d."),
            "a name we do not publish": note("fixed", "World", "Doors fixed with AI."),
            "too long": note("fixed", "World", "x" * 241),
            "no group": "## Release note\nSection: fixed\nText: Doors open.\n",
            "empty": "## Release note\n\n## Next\n",
        }
        for why, body in bad.items():
            with self.assertRaises(gen.NoteError, msg=why):
                gen.parse_body(body)

    def test_240_characters_are_allowed(self):
        self.assertEqual(gen.parse_body(note("fixed", "World", "x" * 240))["text"], "x" * 240)


class BuildEntry(unittest.TestCase):
    def test_groups_come_in_the_pages_order_and_prs_in_number_order(self):
        prs = [
            pr(9, note("fixed", "Website", "Website line.")),
            pr(8, note("fixed", "World", "World line B.")),
            pr(3, note("fixed", "World", "World line A.")),
            pr(7, note("fixed", "Quests", "Quest line.")),
            pr(6, note("fixed", "Stalker", "Stalker line.")),
            pr(5, note("fixed", "Engineer", "Engineer line.")),
            pr(4, note("fixed", "Everyone", "Everyone line.")),
            pr(2, note("improved", "World", "Improved line.")),
            pr(1, "Test only.\n\n## Release note\nNone\n"),
        ]
        entry, skipped, errors = gen.build_entry(prs, "1.2.2", "A title", "2026-12-12")
        self.assertEqual(errors, [])
        self.assertEqual(skipped, [1])
        self.assertEqual([i["text"] for i in entry["fixed"]],
                         ["Everyone line.", "Engineer line.", "Stalker line.", "Quest line.", "World line A.", "World line B.", "Website line."])
        self.assertEqual(entry["improved"], [{"text": "Improved line.", "group": "World"}])
        self.assertNotIn("new", entry)
        self.assertEqual((entry["version"], entry["date"], entry["title"]), ("1.2.2", "2026-12-12", "A title"))

    def test_credit_is_kept_only_when_given(self):
        entry, _, _ = gen.build_entry([pr(1, note("fixed", "World", "Doors open.", "Reported by players"))], "1.2.2", "t", "2026-12-12")
        self.assertEqual(entry["fixed"][0]["credit"], "Reported by players")

    def test_a_pr_without_a_note_is_an_error(self):
        _, _, errors = gen.build_entry([pr(5, "Fixes #5.", "Doors")], "1.2.2", "t", "2026-12-12")
        self.assertEqual(len(errors), 1)
        self.assertIn("#5", errors[0])

    def test_a_group_is_one_run_so_the_server_accepts_the_page(self):
        prs = [pr(n, note("fixed", g, f"Line {n}.")) for n, g in [(1, "World"), (2, "Esper"), (3, "World"), (4, "Esper")]]
        entry, _, _ = gen.build_entry(prs, "1.2.2", "t", "2026-12-12")
        groups = [i["group"] for i in entry["fixed"]]
        runs = [g for i, g in enumerate(groups) if i == 0 or groups[i - 1] != g]
        self.assertEqual(len(runs), len(set(runs)))


class Write(unittest.TestCase):
    def test_the_entry_goes_on_top_and_a_version_is_not_added_twice(self):
        entry = {"version": "1.2.2", "date": "2026-12-12", "title": "t", "fixed": [{"text": "Doors open.", "group": "World"}]}
        with tempfile.TemporaryDirectory() as d:
            path = os.path.join(d, "notes.json")
            with open(path, "w") as f:
                json.dump([{"version": "1.2.1", "date": "2026-12-10", "title": "old", "fixed": ["x"]}], f)
            gen.write_entry(entry, path)
            with open(path) as f:
                data = json.load(f)
            self.assertEqual([e["version"] for e in data], ["1.2.2", "1.2.1"])
            with self.assertRaises(SystemExit):
                gen.write_entry(entry, path)


if __name__ == "__main__":
    unittest.main()
