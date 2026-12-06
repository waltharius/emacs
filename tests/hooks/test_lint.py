"""Tests of hooks/lint.py: checks that cannot run say so, and do not pass.

Run with hooks/check-all, or:

    python3 -B -m unittest discover -s tests/hooks -v
"""

import os
import sys
import tempfile
import unittest
from unittest import mock

sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)),
                                "..", "..", "hooks"))
import lint  # noqa: E402


class DiscoveryFailureIsASkip(unittest.TestCase):
    """Outside a git repository the file lists cannot be made (audit 2026-10-20)."""

    def setUp(self):
        self.dir = tempfile.mkdtemp()
        patcher = mock.patch.object(lint, "ROOT", self.dir)
        patcher.start()
        self.addCleanup(patcher.stop)

    def test_repository_files(self):
        with self.assertRaises(lint.Skip):
            lint.repository_files()

    def test_code_folder(self):
        with self.assertRaises(lint.Skip):
            lint.check_code_folder()

    def test_staged_files(self):
        with self.assertRaises(lint.Skip):
            lint.staged_files()


class Changelog(unittest.TestCase):

    def check(self, staged):
        with mock.patch.object(lint, "staged_files", return_value=staged):
            return lint.check_changelog()

    def test_module_without_entry(self):
        self.assertTrue(self.check(["modules/200-foundation/205-notes.el"]))

    def test_module_with_entry(self):
        self.assertEqual([], self.check(["modules/200-foundation/205-notes.el", "changelog/2026-10.md"]))

    def test_index_alone_is_no_entry(self):
        """Since 2026-10-20k the entry is in a month's file; CHANGELOG.md is the index."""
        self.assertTrue(self.check(["modules/200-foundation/205-notes.el", "CHANGELOG.md"]))

    def test_other_file_in_folder_is_no_entry(self):
        self.assertTrue(self.check(["modules/200-foundation/205-notes.el", "changelog/notes.md"]))

    def test_nothing_staged(self):
        self.assertEqual([], self.check([]))


INDEX = """# Change log

| Month   | File                                         |
| 2026-10 | [changelog/2026-10.md](changelog/2026-10.md) |
| 2026-09 | [changelog/2026-09.md](changelog/2026-09.md) |

    ## Session YYYY-MM-DDx — Title

## Lessons Learned
"""

OCTOBER = """# Change log — October 2026

---
## Session 2026-10-20b — Second

text

---
## Session 2026-10-20a — First
"""

SEPTEMBER = """# Change log — September 2026

---
## Session 2026-09-30a — Last of September
"""


class ChangelogFiles(unittest.TestCase):
    """The month files of the change log (2026-10-20k)."""

    def run_check(self, files, index=INDEX):
        directory = tempfile.mkdtemp()
        for name, text in files.items():
            with open(os.path.join(directory, name), "w", encoding="utf-8") as f:
                f.write(text)
        index_file = os.path.join(directory, "..", os.path.basename(directory) + "-index.md")
        with open(index_file, "w", encoding="utf-8") as f:
            f.write(index)
        self.addCleanup(os.remove, index_file)
        return lint.check_changelog_files(directory, index_file)

    def test_good(self):
        self.assertEqual([], self.run_check({"2026-10.md": OCTOBER, "2026-09.md": SEPTEMBER}))

    def test_session_in_wrong_month(self):
        bad = OCTOBER + "\n---\n## Session 2026-09-01a — Moved\n"
        problems = self.run_check({"2026-10.md": bad, "2026-09.md": SEPTEMBER})
        self.assertTrue(any("belongs in changelog/2026-09.md" in p for p in problems))

    def test_oldest_first_refused(self):
        swapped = OCTOBER.replace("20b — Second", "20x").replace("20a — First", "20b — First")
        swapped = swapped.replace("20x", "20a — Second")
        problems = self.run_check({"2026-10.md": swapped, "2026-09.md": SEPTEMBER})
        self.assertTrue(any("newest first" in p for p in problems))

    def test_label_twice(self):
        twice = OCTOBER.replace("20b — Second", "20a — Second")
        problems = self.run_check({"2026-10.md": twice, "2026-09.md": SEPTEMBER})
        self.assertTrue(any("used twice" in p for p in problems))

    def test_heading_form(self):
        """A hyphen for the dash, or no letter: both happened before the check."""
        for heading in ("## Session 2026-10-20c - Hyphen", "## Session 2026-10-21 — No letter"):
            text = OCTOBER.replace("---\n## Session 2026-10-20b", heading + "\n\n---\n## Session 2026-10-20b")
            problems = self.run_check({"2026-10.md": text, "2026-09.md": SEPTEMBER})
            self.assertTrue(any("not of the form" in p for p in problems), heading)

    def test_letters_past_z(self):
        """After z come za to zz, in order; two letters before z are refused."""
        late = OCTOBER.replace("---\n## Session 2026-10-20b",
                               "## Session 2026-10-20zb — Later\n\n---\n"
                               "## Session 2026-10-20za — Late\n\n---\n"
                               "## Session 2026-10-20z — Last letter\n\n---\n"
                               "## Session 2026-10-20b")
        self.assertEqual(self.run_check({"2026-10.md": late, "2026-09.md": SEPTEMBER}), [])
        for label in ("20aa", "20zza"):
            text = OCTOBER.replace("---\n## Session 2026-10-20b",
                                   f"## Session 2026-10-{label} — Wrong\n\n---\n## Session 2026-10-20b")
            problems = self.run_check({"2026-10.md": text, "2026-09.md": SEPTEMBER})
            self.assertTrue(any("not of the form" in p for p in problems), label)

    def test_month_not_in_table(self):
        problems = self.run_check({"2026-10.md": OCTOBER, "2026-09.md": SEPTEMBER,
                                   "2026-11.md": "## Session 2026-11-01a — New\n"})
        self.assertTrue(any("2026-11.md: not linked" in p for p in problems))

    def test_session_left_in_index(self):
        index = INDEX + "\n## Session 2026-10-21a — Written in the wrong file\n"
        problems = self.run_check({"2026-10.md": OCTOBER, "2026-09.md": SEPTEMBER}, index)
        self.assertTrue(any("belongs in changelog/YYYY-MM.md" in p for p in problems))

    def test_stray_file(self):
        problems = self.run_check({"2026-10.md": OCTOBER, "2026-09.md": SEPTEMBER,
                                   "notes.md": "x\n"})
        self.assertTrue(any("not a month's file" in p for p in problems))

    def test_no_folder_is_a_skip(self):
        with self.assertRaises(lint.Skip):
            lint.check_changelog_files("/nonexistent-changelog", INDEX)


def fake_modules(files):
    """Patch lint.modules to yield FILES ({name: text})."""
    return mock.patch.object(lint, "modules", lambda: iter(sorted(files.items())))


MODULE = """;;; 20-b.el --- t -*- lexical-binding: t; -*-
;;; Code:
%s
"""


class Keys(unittest.TestCase):
    """The help text's keys must be bound by a binding form (audit 2026-10-20)."""

    def problems(self, code):
        keys_file = tempfile.NamedTemporaryFile(suffix=".el", delete=False)
        self.addCleanup(os.unlink, keys_file.name)
        with fake_modules({"20-b.el": MODULE % code}), \
                mock.patch.object(lint, "KEYS_FILE", keys_file.name), \
                mock.patch.object(lint, "help_text_keys",
                                  return_value=[("C-c x", "C-c x - do x")]):
            return lint.check_keybinding_help()

    def test_global_set_key(self):
        self.assertEqual([], self.problems('(global-set-key (kbd "C-c x") #\'my/x)'))

    def test_define_key(self):
        self.assertEqual([], self.problems('(define-key my/map (kbd "C-c x") #\'my/x)'))

    def test_keymap_set(self):
        self.assertEqual([], self.problems('(keymap-set global-map "C-c x" #\'my/x)'))

    def test_use_package_bind_pair(self):
        self.assertEqual([], self.problems('(use-package x :bind (("C-c x" . my/x)))'))

    def test_only_in_a_comment(self):  # audit
        self.assertTrue(self.problems(';; Old binding was "C-c x".'))

    def test_only_in_a_docstring(self):  # audit
        self.assertTrue(self.problems('(defun my/x () "Bound to \\"C-c x\\" once." nil)'))


class MenuKeys(unittest.TestCase):
    """Keys of one menu: no two commands on one key, no key beginning another
    (keys of two letters in the Insert menu, 2026-12-06)."""

    def problems(self, entries):
        with mock.patch.object(lint, "menu_entries", return_value=(entries, set())):
            return lint.check_menu_keys()

    def test_two_letter_keys_side_by_side(self):
        self.assertEqual([], self.problems([
            ("my/m", "ll", "denote-link", "212-a.el"),
            ("my/m", "lL", "my/linked", "212-a.el"),
            ("my/m", "lu", "my/web", "332-b.el"),
            ("my/m", "H", "my/hub", "333-c.el")]))

    def test_key_beginning_another(self):
        problems = self.problems([
            ("my/m", "ll", "denote-link", "212-a.el"),
            ("my/m", "l", "my/other", "419-d.el")])
        self.assertEqual(1, len(problems))
        self.assertIn('"l" (419-d.el) begins "ll"', problems[0])

    def test_same_key_in_two_menus(self):
        self.assertEqual([], self.problems([
            ("my/m", "ll", "denote-link", "212-a.el"),
            ("my/n", "l", "my/other", "419-d.el")]))

    def test_modifier_key_is_one_event(self):
        """"C-c" is one event, not C, - and c: it begins neither "C" nor "-"."""
        self.assertEqual([], self.problems([
            ("my/m", "C", "my/a", "212-a.el"),
            ("my/m", "C-c", "my/b", "212-a.el")]))

    def test_key_events(self):
        self.assertEqual(["l", "u"], lint.key_events("lu"))
        self.assertEqual(["C-c", "C-c"], lint.key_events("C-c C-c"))
        self.assertEqual(["<f5>"], lint.key_events("<f5>"))


class Functions(unittest.TestCase):
    """Every name of a Function line must exist (audit 2026-10-20)."""

    def problems(self, doc, known=("my/a", "my/a-one")):
        helper = tempfile.NamedTemporaryFile("w", suffix=".org", delete=False)
        helper.write(doc)
        helper.close()
        self.addCleanup(os.unlink, helper.name)
        with mock.patch.object(lint, "HELPER", helper.name), \
                mock.patch.object(lint, "definitions",
                                  return_value={k: [("x.el", 1)] for k in known}):
            return lint.check_documented_functions()

    def test_all_present(self):
        self.assertEqual([], self.problems("Function: =my/a= | Module: =x=\n"))

    def test_second_name_with_and(self):  # audit
        self.assertTrue(self.problems("Function: =my/a= and =my/b=\n"))

    def test_second_name_with_comma(self):
        self.assertTrue(self.problems("Function: =my/a=, =my/b= | Module: =x=\n"))

    def test_plural(self):
        self.assertTrue(self.problems("Functions: =my/b= | Module: =x=\n"))

    def test_continuation_line(self):
        self.assertTrue(self.problems("Function: =my/a=,\n=my/b= | Module: =x=\n"))

    def test_after_the_bar_not_read(self):
        self.assertEqual([], self.problems("Function: =my/a= | Variable: =my/zzz=\n"))

    def test_family(self):
        self.assertEqual([], self.problems("Functions: =my/a-*= | Module: =x=\n"))


class Definitions(unittest.TestCase):

    def test_forms(self):
        code = "\n".join(["(defsubst my/s () nil)", "(cl-defmacro my/m () nil)",
                          "(defface my/f nil \"f\")", "(define-inline my/i () nil)"])
        with fake_modules({"20-b.el": MODULE % code}):
            found = lint.definitions()
        for sym in ("my/s", "my/m", "my/f", "my/i"):
            self.assertIn(sym, found)


class Tests(unittest.TestCase):
    """The advisory 'tests' check: which modules a test file says it tests."""

    def problems(self, test_files, staged=(), texts=None):
        tests_dir = tempfile.mkdtemp()
        for name, text in test_files.items():
            with open(os.path.join(tests_dir, name), "w", encoding="utf-8") as f:
                f.write(text)
        texts = texts or {"10-a.el": "", "20-b.el": ""}
        with mock.patch.object(lint, "TESTS_DIR", tests_dir), \
                mock.patch.object(lint, "module_names", return_value=["10-a.el", "20-b.el"]), \
                mock.patch.object(lint, "modules", return_value=list(texts.items())), \
                mock.patch.object(lint, "staged_files", return_value=list(staged)):
            return lint.check_tests()

    def test_weekly_module_not_listed(self):
        found = self.problems({"test-a.el": ";; Tests: 10-a\n"},
                              texts={"10-a.el": "", "20-b.el": ";; MyPKS-Tests: weekly\n"})
        self.assertFalse(any("have none" in p for p in found))

    def test_weekly_module_changed_needs_no_test(self):
        found = self.problems({"test-a.el": ";; Tests: 10-a\n"}, staged=["modules/20-b.el"],
                              texts={"10-a.el": "", "20-b.el": ";; MyPKS-Tests: weekly\n"})
        self.assertEqual([], found)

    def test_untested_module_listed(self):
        found = self.problems({"test-a.el": ";;; x\n;; Tests: 10-a\n"})
        self.assertTrue(any("1 of 2 modules that need tests have none" in p and p.endswith(": 20-b")
                            for p in found))

    def test_unknown_module_named(self):
        found = self.problems({"test-a.el": ";; Tests: 10-a 20-b 99-gone\n"})
        self.assertTrue(any("99-gone" in p for p in found))

    def test_missing_header(self):
        found = self.problems({"test-a.el": ";;; no header\n"})
        self.assertTrue(any("no ';; Tests:' header" in p for p in found))

    def test_changed_module_without_its_test(self):
        found = self.problems({"test-a.el": ";; Tests: 10-a 20-b\n"},
                              staged=["modules/10-a.el"])
        self.assertTrue(any("none of its tests is staged" in p for p in found))

    def test_changed_module_with_its_test(self):
        found = self.problems({"test-a.el": ";; Tests: 10-a 20-b\n"},
                              staged=["modules/10-a.el", "tests/test-a.el"])
        self.assertEqual([], found)


if __name__ == "__main__":
    unittest.main()


class Slots(unittest.TestCase):
    """MyPKS-Provides: slots well formed, optional, one starting module per slot."""

    def mod(self, name, provides=None, optional="yes", default=None):
        head = f";;; {name}.el --- x\n;; MyPKS-Requires:\n;; MyPKS-Optional: {optional}\n"
        if provides is not None:
            head += f";; MyPKS-Provides: {provides}\n"
        if default:
            head += f";; MyPKS-Default: {default}\n"
        return (name + ".el", head + ";;; Commentary:\n;;; Code:\n")

    def test_one_per_slot(self):
        self.assertEqual(lint.slot_problems([self.mod("303-spelling", "spelling"),
                                             self.mod("51-jinx", "spelling", default="off")]), [])

    def test_two_starting(self):
        problems = lint.slot_problems([self.mod("303-spelling", "spelling"),
                                       self.mod("51-jinx", "spelling")])
        self.assertEqual(len(problems), 1)
        self.assertIn("303-spelling, 51-jinx", problems[0])

    def test_core_refused(self):
        self.assertTrue(lint.slot_problems([self.mod("02-x", "spelling", optional="no")]))

    def test_bad_name(self):
        self.assertTrue(lint.slot_problems([self.mod("03-x", "Spelling_check")]))

    def test_empty(self):
        self.assertTrue(lint.slot_problems([self.mod("03-x", "")]))

    def test_without_slot_nothing(self):
        self.assertEqual(lint.slot_problems([self.mod("03-x"), self.mod("04-y")]), [])

    def test_slot_only_in_code_ignored(self):
        name, text = self.mod("03-x")
        text += ";; MyPKS-Provides: spelling\n"
        self.assertEqual(lint.slot_problems([(name, text), self.mod("04-y", "spelling")]), [])


class Groups(unittest.TestCase):
    """The module map: tables read from Org, groups, requirements pointing down."""

    ORG = """#+title: x
* Groups
| Group | Name | Question |
|-------+------+----------|
|   100 | Emacs | a |
|   200 | Foundation | b |
* Map
| Module | Group | Plan |
|--------+-------+------|
| 01-a   |   100 | keep |
| 02-b   |   200 | keep |
* The move
| not | a | map |
|-----+---+-----|
| x   | y | z   |
"""

    def mod(self, name, requires=""):
        return (name + ".el", f";;; {name}.el --- x\n;; MyPKS-Requires: {requires}\n"
                              ";; MyPKS-Optional: yes\n;;; Commentary:\n;;; Code:\n")

    def test_tables_read(self):
        self.assertEqual(lint.org_section_table(self.ORG, "Map"),
                         [["01-a", "100", "keep"], ["02-b", "200", "keep"]])
        self.assertEqual([r[0] for r in lint.org_section_table(self.ORG, "Groups")], ["100", "200"])
        self.assertIsNone(lint.org_section_table(self.ORG, "Nothing"))

    def rows(self):
        return lint.org_section_table(self.ORG, "Map")

    def test_down_is_fine(self):
        self.assertEqual(lint.group_problems({100, 200}, self.rows(),
                                             [self.mod("01-a"), self.mod("02-b", "01-a")]), [])

    def test_up_refused(self):
        problems = lint.group_problems({100, 200}, self.rows(),
                                       [self.mod("01-a", "02-b"), self.mod("02-b")])
        self.assertEqual(len(problems), 1)
        self.assertIn("01-a (100) requires 02-b (200)", problems[0])

    def test_missing_from_map(self):
        problems = lint.group_problems({100, 200}, self.rows(),
                                       [self.mod("01-a"), self.mod("02-b"), self.mod("03-c")])
        self.assertEqual(problems, ["MODULES.org: 03-c is not in the map"])

    def test_row_without_file(self):
        problems = lint.group_problems({100, 200}, self.rows(), [self.mod("01-a")])
        self.assertEqual(problems, ["MODULES.org: 02-b has no file in modules/"])

    def test_folders(self):
        """With folders known: a module in the folder of its group, named
        with its digit, passes; another folder, a flat file or a name
        without the digit is refused."""
        rows = [["101-a", "100"], ["202-b", "200"]]
        good = {"101-a.el": "100-emacs", "202-b.el": "200-foundation"}
        mods = [self.mod("101-a"), self.mod("202-b")]
        self.assertEqual(lint.group_problems({100, 200}, rows, mods, good), [])
        wrong = dict(good, **{"202-b.el": "100-emacs"})
        problems = lint.group_problems({100, 200}, rows, mods, wrong)
        self.assertEqual(len(problems), 1)
        self.assertIn("202-b is in modules/100-emacs", problems[0])
        flat = dict(good, **{"101-a.el": ""})
        self.assertIn("modules/.", lint.group_problems({100, 200}, rows, mods, flat)[0])
        rows2 = [["01-a", "100"], ["202-b", "200"]]
        problems = lint.group_problems({100, 200}, rows2, [self.mod("01-a"), self.mod("202-b")],
                                       {"01-a.el": "100-emacs", "202-b.el": "200-foundation"})
        self.assertEqual(len(problems), 1)
        self.assertIn("01-a: the name begins with three digits", problems[0])

    def test_unknown_group_and_twice(self):
        rows = [["01-a", "100"], ["01-a", "100"], ["02-b", "900"]]
        problems = lint.group_problems({100, 200}, rows, [self.mod("01-a"), self.mod("02-b")])
        self.assertTrue(any("twice" in p for p in problems))
        self.assertTrue(any("'900'" in p for p in problems))
