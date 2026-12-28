# Emacs — a personal knowledge and writing system

A single-purpose Emacs configuration built around [Denote](https://protesilaos.com/emacs/denote):
daily journalling, a zettelkasten, long-form academic writing, and the
maintenance tooling that keeps a few thousand notes honest. Everything
is local — no cloud services, no external database, no sync layer other
than the file system.

## Written by LLMs — read this first

**Every line of Elisp in this repository was written by a large
language model.** Not assisted, not autocompleted: written. The person
whose configuration this is does not program in Elisp and would need
years to reach the level the modules here operate at, quite apart from
learning Emacs internals well enough to know what is possible.

What the human contributed is the part that decides whether any of it
is worth having: the requirements, the working habits the system is
shaped around, and — more than anything — the rejections. A large share
of the design notes in `CHANGELOG.md` record ideas that were built,
examined and thrown away, because a coarser division of an axis already
covered was not worth a new note type, or because a module turned out
to be a leaf of another module rather than a functionality of its own.
That judgement is human. The Elisp implementing it is not.

**How it is checked.** Quality, security and data privacy matter here,
so nothing goes in on one model's word. Code is cross-reviewed by
models from different companies, on the reasoning that independently
trained systems are less likely to share a blind spot than one system
asked twice. Design decisions are argued rather than accepted, and the
CHANGELOG exists partly so that the reasoning behind each one survives
the conversation that produced it. `tests/` and `hooks/` exist for the
same reason: mechanical checks do not get tired, and they do not agree
with you out of politeness.

**What that verification is not.** Several models agreeing is not the
same as review by an experienced Elisp programmer, and it is not a
security audit. Models share training data and can share mistakes. A
subtle bug that every reviewer's priors accept — a race in a hook, a
misused Org internal, an assumption that holds until a package updates
— survives cross-checking exactly as easily as it survives a single
review. Nothing here has been read by a person who could catch that
class of error.

So: **read this before running it.** That is ordinary advice for any
configuration off the internet, and it applies here with more force
than usual. The code touches your notes directory, commits to git on a
timer, and shells out to ImageMagick and LibreOffice. Those are
reasonable things for a notes system to do and bad things to run
unread.

**On privacy.** The notes themselves have never been sent anywhere —
the whole system is local by design, and that is much of its point. The
*configuration* is a different matter: writing it meant sharing this
repository with hosted models, so the code has been through them and
the notes have not. If that distinction matters to you, it is the one
worth knowing about.

This disclaimer is here because "written by an LLM" is information a
reader is entitled to before deciding whether to trust a codebase, not
because it is an apology. The code works, it is documented past the
point most personal configurations are, and its reasoning is written
down. Judge it on that.

## Where this came from

It started as two needs, and everything else grew around them.

**Writing a journal entry or a plain note has to be instant.** Not
"open an app, click New, choose a folder, type a title" — a key, a
prompt, and a cursor already in the right place. `C-c n c j` either
creates today's entry with its front matter written or appends a
timestamped heading to the one that exists, and the decision between
those two is not the writer's problem. Everything about note creation
here is measured against that: how many keystrokes, how many decisions,
how much of it can be inferred.

**Notes have to connect and accumulate without ceremony.** Linking is a
completing prompt over every note in every silo. A new note can be
created already linked in both directions. Existing notes are gathered
into hubs, into folgezettel sequences, into writing projects — each of
those a different shape of connection, none of them requiring the note
itself to be edited to join.

**The keyboard does everything.** There are no graphical menus in this
configuration and none are wanted. Every operation is a key sequence or
a transient menu, and a transient menu is a keyboard interface that
happens to be visible — you can click it, but that is not what it is
for. `which-key` exists to make the keyboard discoverable so that the
mouse never becomes the shortcut for "I forgot the key". The layered
`C-c n` tree is what makes forty modules' worth of commands reachable
without memorising forty prefixes.

**The notes are meant to be thought with later, by a machine as well as
a person.** This is why journal entries carry `#+schema:`, why metrics
are front-matter keywords with an explicit "absent means not measured"
rule rather than zeroes, why `#+project:`, `#+week:` and `#+language:`
exist as structured fields instead of prose. The intended reader of
that structure is a local LLM: the plan is to build a wiki and other
derived views over the collection, and to be able to ask questions of
it that span years. Structured, honest, machine-readable metadata is
what makes that possible later, so it is written now, while the note is
being made and the facts are known. The model configuration itself is
not here — it lives in a separate NixOS repository covering all
machines and servers.

Nothing in the system depends on the LLM existing. The metadata is
useful on its own — it is what the gaps report, the statistics and the
dashboards read — and if the analysis never happens, nothing was lost
except a few keywords.

## Read this before cloning

**Pierwsze kroki po polsku (Fedora):** [docs/pl/PIERWSZE-KROKI.md](docs/pl/PIERWSZE-KROKI.md)
-- installation and the first day, for someone new to Emacs, in Polish;
a test version, reports welcome.

**This is not a starter kit, and it is not trying to be one.** It is
one person's working environment, shaped around one person's habits,
one language, one machine, and one way of thinking about notes. Several
decisions here are actively hostile to anyone who did not make them:

- **Default Emacs keys are rebound.** `C-f` starts an incremental
  search, `C-s` saves, `C-z` undoes, `C-x u` opens the visual undo
  tree. If twenty years of muscle memory matter to you, delete
  `modules/100-emacs/102-editing.el` before the first launch.
- **The interface language is mixed.** Code, comments and commit
  messages are English; docstrings are English; prompts, note templates
  and the philosophy note types are Polish. Journal front matter is
  written with `#+language: pl`.
- **Paths are assumed, not configured.** `~/notes/` with three silos,
  an inbox and an attachments folder, and `~/projects/planner/`. They are
  variables in `000-core.el`, but nothing checks whether the layout
  makes sense for you.
- **It assumes Linux.** Developed on NixOS with GNOME under Wayland.
  It should run elsewhere; the external tools it shells out to are
  named below and their absence degrades rather than breaks.

What is worth stealing is rarely the whole thing. Individual modules
are close to self-contained and several are useful on their own — the
transclusion wizard, the hub notes, the image compression ladder, the
identifier integrity checks, the transient menu extension mechanism.
Take those.

---

## Requirements

**Emacs 29 or later.** Uses `when-let*`/`if-let*` with the modern
semantics, `string-trim-right`, the list form of `encode-time`, and
`transient` as a package rather than as part of Magit.

**Packages** are installed from GNU ELPA and MELPA by `use-package`
with `use-package-always-ensure`, so the first launch downloads them.
Nothing is vendored and there is no lockfile.

| Area | Packages |
|------|----------|
| Notes | `denote`, `consult-denote`, `denote-org`, `denote-explore`, `denote-sequence` |
| Completion | `vertico`, `orderless`, `marginalia`, `consult` |
| Org | `org-modern`, `org-transclusion`, `org-web-tools` |
| Bibliography | `citar`, `citar-denote`, `citeproc` |
| Document viewers | `pdf-tools`, `nov` |
| Version control | `magit` |
| Appearance | `modus-themes`, `ef-themes`, `standard-themes`, `doric-themes`, `doom-themes`, `spacious-padding`, `lin`, `pulsar`, `visual-fill-column`, `default-text-scale` |
| Editing | `which-key`, `vundo`, `undo-fu-session`, `flyspell-correct`, `captain` |
| Other | `keyfreq`, `nov`, `org-drill` |

**External programs.** Each is looked up with `executable-find`, and a
missing one disables a feature rather than breaking the configuration:

| Program | Used for | Module |
|---------|----------|--------|
| `git` | auto-commit, `git mv` for moved notes | `207-git.el`, `205-notes.el` |
| `hunspell` | spell checking (Polish and English dictionaries) | `303-spelling.el` |
| `magick` or `convert` (ImageMagick) | image attachment compression | `331-org-images.el` |
| `libreoffice` / `soffice` | ODT → DOCX conversion | `729-writing-export.el` |
| `pandoc` | Markdown → Org conversion for the Obsidian import, and for the one-off migration | `tools/obsidian_import.py`, `convert_journal.py` |
| `python3` with PyYAML | runs the Obsidian import script | `442-obsidian-import.el` |
| LaTeX | PDF export | `716-org-export.el` |

Typing analytics (`114-typing-analytics.el`): command frequency
(`keyfreq`, from MELPA) is on; the character-level keystroke log is
**off by default** (`my/keylog-enabled`) and never records notes of a
private silo.

---

## Expected file layout

```
~/notes/                    Denote directory — the root, so search spans all silos
├── journal/                daily entries          keyword: journal
├── pks/                    personal knowledge     zettelkasten lives here
├── docu/                   technical notes        keyword: docu
├── inbox/                  staging for migrated notes (excluded from Denote)
├── attachments/            compressed images      (excluded from Denote)
├── csl-locales/            CSL locale files for citation export
├── pdf/                    PDF export destination
└── refs.bib                exported from Zotero via Better BibTeX

~/projects/<slug>/          writing-project scaffolding (not notes)
~/projects/planner/         tasks.org, habits.org  (own git repository)
~/.emacs.d/                 this repository: code and documentation only
~/.config/mypks/            settings of each machine (hosts/<host>/), set
                            in C-c n , , -- may be moved into the notes
```

`denote-directory` is `~/notes/` rather than any single silo, which is
what makes every Denote command search across all of them at once.
Silos are ordinary subdirectories; note-creating commands choose the
target explicitly.

---

## First run

```sh
git clone <this repo> ~/.emacs.d
emacs
```

The first launch installs packages and will be slow. Afterwards startup
time is printed to `*Messages*`.

Early in that first launch one question is asked: where the notes are to
be kept. `~/notes/`, a folder that exists already, or a new one elsewhere.
The folder becomes a git repository with everything in it in the first
commit (nothing is sent anywhere), so a folder with files in it is used
only after a yes. When `~/notes/` holds notes already, nothing is asked.
The folders inside it (`journal/`, `pks/`, `docu/`) appear with their
first note. The Notes Dashboard opens once startup finishes.

If you want to try it without committing to the key rebindings, comment
out `102-editing.el` in `init.el`.

---

## How the configuration is put together

### Explicit load order

`init.el` loads every module by full path, in a hand-written sequence.
Not `load-path` plus `require`, and not a directory glob. The order is
part of the design and the file says why at each point where it is not
simply numeric.

The consequence to know when writing a module: `require` on a sibling
module does not work, because siblings are not on `load-path`. Modules
that need something from another one either guard with `fboundp` or
load by explicit path.

### Optional modules

Modules whose absence should degrade rather than break are loaded with
`load`'s NOERROR argument:

```elisp
(load (concat modules-dir "534-appearance.el") t)
```

Deleting such a file removes its commands and its menu entries and
leaves everything else working. Roughly a third of the modules are
optional. Note the limit: NOERROR suppresses "file not found", not an
error *inside* the file.

### Menu extension without coupling

`212-transient.el` defines the menu skeleton — `C-c n` and its
submenus. Feature modules add their own entries at load time through
`my/transient-append`, which does nothing (and says so) when the prefix
is missing, when the anchor key is absent, or when the key is already
bound:

```elisp
(with-eval-after-load '212-transient
  (my/transient-append 'my/notes-insert-menu "L"
                       '("H" "Add to HUB" my/denote-add-to-hub)))
```

The rule that makes this safe: **anchor only on keys defined in
`212-transient.el` itself**, never on a key contributed by another
optional module. Anchoring on another module's key is how the Insert
menu silently lost four entries in August 2026.

Raw `transient-append-suffix` signals when its anchor is missing, and
signalling during module load aborts `init.el` partway through — which
turns "I deleted a module I do not use" into a broken Emacs, with an
error naming the wrong file.

### Naming

`my/` prefixes commands and functions, `my-` prefixes plain
configuration variables, and a double dash marks a symbol as internal
to its module. That last convention is currently violated by
twenty-one symbols; see *Known issues*.

### Documentation is part of every change

Two files are kept current with every commit:

- **`CHANGELOG.md`** and **`changelog/`** — sessions newest-first,
  one file per month (`changelog/2026-10.md`), headed
  `## Session YYYY-MM-DDx — Title`, where `x` is a letter counting
  sessions within a day and is always present. `CHANGELOG.md` holds
  the table of months, the heading convention and the lessons learned. It records reasoning and
  rejected alternatives, not just what changed. It is the longer half
  of this documentation and the part worth reading if you want to know
  *why* anything is the way it is.
- **`function_helper.org`** — user-facing reference for every command
  and menu, with `CUSTOM_ID` anchors. Modules point at it from their
  headers (`Docs: ~/.emacs.d/function_helper.org::#anchor`) and `C-c n h`
  opens it.

---

## Module map

Mandatory modules are loaded without NOERROR; deleting one breaks
startup. Optional ones can be removed.

### Foundation

| Module | | Purpose |
|--------|---|---------|
| `000-core.el` | required | Package system, silo paths, backup/autosave policy, persisted UI state, front-matter keyword helpers. 24 other modules depend on it. |
| `101-ui.el` | required | Sessions (`desktop`), window splitting, tab-bar, `my/fixed-tab-goto`, completion, the mode line. |
| `501b-frame-bars.el` | optional | Tool bar and scroll bar off, menu bar on, again after a desktop restore. |
| `102-editing.el` | required | which-key, vundo, undo-fu-session, **and the rebound default keys**. |
| `302b-bold-marker.el` | required | Obsidian-style `word*` inline emphasis. |
| `303-spelling.el` | required | Hunspell, Polish and English. |
| `304-sentence-capitals.el` | optional | Capital letter at sentence start while typing in Org (captain); the owner's abbreviations in the settings folder. Off on a new machine. |
| `503b-fonts.el` | required | Per-silo fonts: journal Playpen Sans, pks Source Sans 3, docu JetBrains Mono. |
| `204-denote.el` | required | Denote itself, multi-silo setup, backlink window placement, links to a heading (`denote-org`, `C-c n i l h`; of the same note, internal: `C-c n i l i`). |
| `208-keybindings.el` | required | Not where keys are defined — a reference buffer (`C-c h k`) plus a few helpers. |
| `212-transient.el` | required | The `C-c n` menu skeleton and `my/transient-append`. |
| `253-menu-search.el` | optional | Every entry of the menus found by words, with its keys. |

### Notes and writing

| Module | | Purpose |
|--------|---|---------|
| `206-similar-names.el` | optional | Warns before a name close to an existing one is used (capture headings, new notes, promotion, hubs, philosophy and writing-project notes). |
| `205-notes.el` | required | Journal (today and backdated), plain notes, essays, linked notes, silo moves, the shared keyword prompt, week-day link lists. |
| `405b-journal-metrics.el` | optional | Structured daily metrics as front-matter keywords. |
| `405c-journal-places.el` | optional | The place a journal day was spent, as a `#+place:` keyword, with the places used so far offered in the order of last visit. |
| `306-capture.el` | optional | Idea capture that records where it came from, files into threads, and promotion to a full note. |
| `419-philosophy-notes.el` | required | Five note types: literatura, pojęcie, myśliciel, problem, mapa. |
| `420-transclusion.el` | required | `org-transclusion` wizard and live-sync editing. |
| `422-zettelkasten.el` | required | Folgezettel sequences via `denote-sequence`, scoped to `pks/`. |
| `333-denote-hubs.el` | required | Hub notes: curated link lists with descriptions, kept in chronological order. |
| `428-writing-projects.el` | optional | Project registry, membership by `#+project:`, progress tracking, clocking. |
| `729-writing-export.el` | optional | Org → ODT → DOCX via LibreOffice. |
| `331-org-images.el` | required | Image attachments with a compression ladder to a 300 kB budget. |
| `332-web-links.el` | required | Insert an Org link with the page title fetched. |

### Reading in, cleaning up

| Module | | Purpose |
|--------|---|---------|
| `417-bibliography.el` | optional | Citar, the `.bib` files (from Zotero or any other program), CSL, references as text, the citation key check, the bibliography menu (`C-c x`). |
| `117b-document-viewers.el` | optional | PDF (`pdf-tools`) and EPUB (`nov`) viewers. |
| `417c-zotero.el` | optional, off on a new machine | Zotero's attachments folder, where `C-c x f` finds a reference's PDF. |
| `424-readwise.el` | required | Incremental import of Readwise highlights. |
| `425-inbox-review.el` | required | Review queue for notes migrated from Obsidian. |
| `442-obsidian-import.el` | optional | Front end for `tools/obsidian_import.py`: dry run, import, report (`C-c n t o`). |
| `826-maintenance.el` | optional | Integrity checks, keyword inventory, identifier and link repairs; the Maintenance menu. |
| `826b-maintenance-repairs.el` | optional | Renaming or removing a keyword across the collection. |
| `227-denote-identifiers.el` | required | Duplicate identifiers, broken links, self-links. |
| `149-packages.el` | optional | Upgrade the installed packages after copying the package folder; go back to a copy (`C-c n !`, `U` `B` `L`). |
| `450-cite-preview.el` | optional | The citation under point shown in the echo area as the export will render it (ElDoc). |

### Reports

| Module | | Purpose |
|--------|---|---------|
| `815-workspace.el` | required | The Notes Dashboard: clickable sections in columns, in its own tab. |
| `821-dashboards.el` | required | "This day in history" and "this day, every month". |
| `835-journal-gaps.el` | optional | Days with no entry, or an entry with no metrics or no place. |
| `836-notes-stats.el` | optional | Collection statistics, two tiers: cheap from file names, expensive on demand. |
| `837-tag-occurrences.el` | optional | When a tag of the journal occurred, the intervals between, the years by months. |

### Tasks

| Module | | Purpose |
|--------|---|---------|
| `437-tasks.el` | optional | Task capture without leaving the buffer, routed by `#+project:`; owns `org-agenda-files`. |
| `438-habits.el` | optional | org-habit setup, fast logging, history derived from journal file names. |
| `439-project-git.el` | optional | Remotes and staleness checks for project repositories. |
| `441-project-server.el` | optional | The projects' git server through its API (ghub): repositories made before the first push, the organisation, projects moved into it. |

### Learning

| Module | | Purpose |
|--------|---|---------|
| `443-drill.el` | optional | Flashcards in Denote notes tagged `karty`, reviewed with `org-drill` (`C-c n r`). |

### Appearance and comfort

| Module | | Purpose |
|--------|---|---------|
| `509-theme.el` | required | Five theme collections, `<F4>`/`<F5>` cycling, choice persisted. |
| `510-visual-fill.el` | required | Single source of truth for wrapping. No other module may set `visual-fill-column-*`. |
| `511-org-appearance.el` | optional | Org visual behaviour: emphasis markers, quote blocks, block-marker symbols, org-modern. Faces belong to `custom.el`. |
| `313-centered-writing.el` | required | Recentring that only fires while typing. |
| `323-fixed-tabs.el` | required | Routes chosen commands into named tabs, by advice. |
| `630-link-tooltips.el` | required | Cheap `denote:` tooltips — Denote's own freeze on large collections. |
| `534-appearance.el` | optional | Padding, shared faces, `lin`, `pulsar`, text scaling. |

### Infrastructure

| Module | | Purpose |
|--------|---|---------|
| `207-git.el` | required | Magit; auto-commit *and push* on idle and on exit, for notes and writing projects (this repo only if asked). Switch `my/auto-commit-mode` turns the automatic part off on a machine. |
| `114-typing-analytics.el` | required | keyfreq and keylog. Data is gitignored. |
| `716-org-export.el` | required | PDF export and LaTeX preamble. |
| `717-pdf-settings.el` | optional | How a PDF looks, chosen in a menu; presets shared by the machines. |

---

## Keybindings

`which-key` is on: press a prefix and wait, and the rest is listed live.
`C-c h k` opens a hand-maintained summary. The menus themselves are the
primary interface — the global bindings below are shortcuts to the
things used most often.

### The menu

`C-c n` opens the notes menu:

```
c  Create      new note / journal today / journal for a date / essay /
               linked note / metrics / captures
f  Find        find file / grep / backlinks / dashboard / tag stats /
               random / history / journal gaps / statistics /
               occurrences of a tag
i  Insert      link / linked note / time / date / week's days /
               transclusion / image / attachments / web link / hub
d  Document    rename / keywords / change silo / delete
x  Export      PDF / PDF settings / batch by any keyword /
               batch by all keywords / ODT / DOCX
v  View        centre text / writing mode / indent / emphasis markers /
               tooltips / theme / padding / detach to frame
t  Tools       Zotero / spelling / Readwise / inbox / Obsidian import
l  Philosophy  five note types                     (419-philosophy-notes.el)
z  Zettelkasten                                    (422-zettelkasten.el)
p  Projects                                        (428-writing-projects.el)
!  Maintenance                                     (826-maintenance.el)
/  Search      any entry of these menus, by words  (253-menu-search.el)
h  Function help — opens function_helper.org
```

Entries after `t` are appended at load time by their own modules, which
is why they disappear cleanly when a module is removed.

### Global

| Prefix | |
|--------|---|
| `C-c n` | notes menu |
| `C-c d` | Denote quick access: `f` find, `l` link, `b` backlinks, `r` rename, `t` keywords; also `s`/`k`/`p` for desktop session |
| `C-c v` | version control: `s`/`c` notes status and commit, `S`/`C` config, `d` diff, `h` history, `a` commit everything, `l` log |
| `C-c g` | Magit: `s` status, `l` log, `b` blame (plus `C-x g`) |
| `C-c t` | tabs: `n` new, `c` close, `o` switch, `r` rename |
| `C-c w` | workspace: `d` dashboard, `x` tag stats, `r` random note, `s` statistics |
| `C-c u` | appearance: `w` text width, `f` font size, `p` padding, `+`/`-`/`0` scale, `s` save scale to note |
| `C-c r` | Readwise: `s` sync, `r` review books, `d` `w` `m` quotes of the last day, week, month, `y` random old quotes, `o` open folder |
| `C-c y` | typing analytics: `k` command frequency, `s` keylog status, `t`/`T` keylog off/on for the session |
| `C-c m` | `c` create submenu, `w` writing mode, `k` keywords |
| `C-c e` | `b` eval buffer, `r` eval region |
| `C-c o i` | open `init.el` |
| `C-c h k` | keybinding summary |

Single keys: `C-c a` agenda, `C-c c` capture, `C-c p` export to PDF,
`C-c x` Zotero menu, `C-c s` correct previous misspelling, `C-c S` add
to dictionary, `C-;` correct word at point, `<F4>`/`<F5>` cycle themes.

### Rebound defaults

```
C-f      isearch-forward        (not forward-char)
C-s      save-buffer            (not isearch)
C-z      undo                   (not suspend-frame)
C-S-z    undo-redo
C-x C-b  ibuffer
C-x u    vundo
M-Q      unfill region
```

`C-a` is stock `move-beginning-of-line`. It was `mark-whole-buffer`
until August 2026 — convenient once a week, in the way of a movement
command used hundreds of times an hour. Select-all is `C-x h`, which is
what the rest of Emacs already calls it.

---

## Note types and what they write

### Journal — today (`C-c n c j`)

Creates `~/notes/journal/IDENTIFIER--YYYY-MM-DD__journal.org` if today
has none, otherwise appends a `* HH:MM` heading to the existing file:

```org
#+title:      2026-08-31
#+date:       [2026-08-31 Mon 09:14]
#+filetags:   :journal:
#+identifier: 20260831T091412
#+language:   pl
#+schema:     2

* 09:14
```

No metrics placeholder. Metrics are front-matter keywords added later
by `C-c n c w`, so a file created without `405b-journal-metrics.el` is
simply a journal with no metrics rather than a template with a hole in
it.

### Journal — a specific date (`C-c n c J`)

Same shape, with the identifier clock zeroed (`T000000`) as this
configuration's marker for "the time of day was not recorded", and a
supplement heading carrying the real write time:

```org
* Uzupełnienie
:PROPERTIES:
:ADDED_AT:   [2026-08-31 Mon 21:40]
:EVENT_DATE: [2026-08-24]
:END:
```

If the day already has a journal, the heading is appended to it instead.

### Plain note (`C-c n c n`)

Title, keywords, silo. Denote writes its own four front-matter lines;
`#+language:` and `#+schema:` are appended afterwards rather than by
overriding `denote-org-front-matter`, so this configuration is not on
the hook for keeping Denote's format string in step with upstream.

### Essay (`C-c n c e`)

Title prefixed `ESEJ:`, keywords `esej` + `project` + the project
keywords, always in `pks/`, with a scaffold: Metadata, Essay Plan,
Bibliography, Working Notes.

### Philosophy types (`C-c n l`)

Five templates, Polish, in `pks/`: literatura, pojęcie, myśliciel,
problem, mapa.

### Hub (`C-c n i H`)

A note with the `hub` keyword whose body is a list of links with
descriptions. Membership is **derived**, never stored: a note is in a
hub because the hub links to it, and that link is the only record.
Entries are kept in identifier order and a hub out of order is sorted
before a new entry is placed.

### Transclusion (`C-c n i t`)

The answer to "I want this passage in two places without keeping two
copies of it". A wizard picks a note, then whole note / heading /
paragraph, generates a stable anchor for the target — `CUSTOM_ID` for a
heading, `<<target>>` for a paragraph — and inserts two lines:

```org
#+transclude: [[denote:20260715T101500::#some-heading]]
#+INCLUDE: "path" :only-contents t
```

`#+transclude:` is live: `org-transclusion` pulls the text into the
buffer for reading, and it can be made editable in place so that
changes go back to the source note. `#+INCLUDE:` is the static twin
used at export time, because the exporter does not understand
transclusion.

This is what makes composing a long piece out of existing notes
practical. A chapter draft can be assembled from paragraphs that stay
where they were written; the source note remains the single copy, and
editing it updates everywhere it appears. For anyone browsing this
repository for one idea to take away, this and the hub notes are the
two most portable.

Auto-transclusion on file open is deliberately off
(`org-transclusion-add-all-on-activate` is nil): on a collection this
size, opening a file with many transclusions would be slow enough to
notice. `g` in the submenu refreshes on demand.

Known limitation: `#+INCLUDE:` paths break when the target note is
renamed. Denote identifier links do not, which is why the live half of
the pair uses them.

### Capture (`C-c n c i`)

Opens a capture buffer to the right of the current note and files the
entry into `~/notes/journal/captures.org` under `* Ideas`. The template
records the note it was started from and when; `C-c C-c` asks whether
to keep that link (`y`, default no), then where the entry goes:

- `TAB` onto an existing heading, `RET`: the text joins that thread. A
  `Source:` line marks a new origin; headings that already hold a link
  to the same note say so in the list.
- a new name, `RET`: a new heading.
- empty, `RET`: the entry stays a heading of its own.

A title typed on the entry's `**` line makes it a subheading (`***`) of
the heading chosen, or joins a subheading of that title already there.
`C-c n c m` promotes an entry to a full Denote note in a silo of your
choice, carrying the source lines across. In the generic `C-c c` menu
the template is under `i` (`my/capture-key`). The module is optional:
`C-c n , m` turns it off and on without a restart.

---

## Writing somewhere else: the Obsidian import

Emacs on a phone is not a serious proposition. Obsidian is: it is a very
good notes application, it runs on Android and iOS, and it stores plain
Markdown files rather than a proprietary database. The gap it leaves is
that those files are not Org, carry YAML front matter instead of Org
keywords, and know nothing about Denote identifiers.

`tools/obsidian_import.py`, driven from `C-c n t o`, closes that gap in
one direction: a note written in Obsidian is converted to Org and filed
into the silos, and a daily note is merged into the journal entry for its
own date under an `* Obsidian` heading, where it can be read, edited and
folded into the rest of the day.

Nothing about this is phone-specific. The importer reads one folder in a
vault; whether that vault is on a phone, a tablet, another computer, or
installed locally on the same laptop is not something it can tell or
needs to. A second Obsidian on the desktop, used when Emacs is not the
right tool for the moment, goes through exactly the same path.

### What it does

| Source in the vault | Destination |
|---------------------|-------------|
| `YYYY-MM-DD.md` (a daily note) | the journal note for that date, under `* Obsidian`; the note is created if the day has none |
| any other note | `~/notes/inbox/`, for review with `425-inbox-review.el` |
| images linked from the note | copied into `~/notes/attachments/` with the note's identifier as prefix |
| the Markdown file itself | moved to `Imported2Emacs/<year>` inside the vault |

A day that already holds imported material gets the new entry appended
inside the existing `* Obsidian` subtree, as another `** HH:MM` heading
with its own `:SOURCE:` and `:IMPORTED_AT:` properties, so several
imports of one day stay in one place.

### What it does not do

- **It is not a migration tool.** Converting an entire vault of thousands
  of notes one-to-one is a different problem with different rules —
  folder-derived dates, wikilink resolution across the whole tree, tag
  normalisation, duplicate identifiers at scale — and it was done once,
  by `convert_journal.py`, which is kept in the repository as a record
  rather than as a tool. The importer assumes a handful of notes in a
  dedicated folder and an existing collection to merge them into.
- **It is not a sync tool.** Getting the vault from one device to the
  machine running Emacs belongs to a layer below this one: Syncthing
  here, but Obsidian Sync, Git, or any shared folder would serve.
  Replication delay, offline edits and conflict files are that layer's
  business and are not something Emacs can decide about. The one
  concession is `--settle`: files modified within the last minute are
  skipped, so a note still being written or still being replicated is
  never imported in half.
- **It is not two-way.** Nothing is written back into the vault except
  the move of the imported file, and attachments are copied rather than
  moved, so everything the vault used to render it still renders.
  Editing an imported note in Emacs has no effect in Obsidian, and is
  not meant to.
- **It keeps no state of its own.** Whether a note has been imported is
  answered by where the note is: still in the inbox folder means
  pending, in `Imported2Emacs/<year>` means done. There is no database,
  no ledger file, no marker written into the Markdown. The consequence
  worth knowing: move a file back and it will be imported again, as a
  second entry rather than as an overwrite.
- **It does not understand everything Obsidian can write.** Conversion
  is pandoc's, so wikilinks, embeds and transclusions (`![[note]]`),
  Dataview queries, and plugin-specific syntax pass through as text or
  as links that resolve nowhere. Two constructs are repaired before
  pandoc sees them — the horizontal rule the daily template puts under
  its time heading, which pandoc would otherwise read as a setext
  underline, and callouts (`> [!NOTE] Title`) — and everything else is
  as pandoc leaves it.

### Requirements

Two programs beyond Emacs, both packaged everywhere:

| Distribution | Command |
|--------------|---------|
| Debian, Ubuntu | `sudo apt install pandoc python3 python3-yaml` |
| Fedora, RHEL | `sudo dnf install pandoc python3 python3-pyyaml` |
| Arch | `sudo pacman -S pandoc-cli python python-yaml` |
| openSUSE | `sudo zypper install pandoc python3 python3-PyYAML` |
| NixOS, or any distribution with Nix | `nix-shell -p pandoc python3Packages.pyyaml` |
| any, via pip | `pip install --user pyyaml` (pandoc still has to come from the distribution) |

Both are checked before anything runs; a missing one is reported as a
message, and the rest of the configuration is unaffected.

### Vault setup

The importer reads what Obsidian writes, so Obsidian decides most of
this. In *Settings → Daily notes*:

| Setting | Value | Why |
|---------|-------|-----|
| Date format | `YYYY-MM-DD` | the file name is where the date is read from |
| New file location | `10 Emacs Inbox` | the only folder the importer looks at |
| Template file location | a template with `date`, `created` and `tags` | `created` supplies the Denote identifier |

The daily template used here writes `created` with seconds
(`{{date:YYYY-MM-DDTHH:mm:ss}}`), because an identifier is
`YYYYMMDDTHHMMSS` and a template without seconds leaves the last two
digits to be invented. In *Settings → Files and links*, Markdown links
(*Use [[Wikilinks]]* off) and *Absolute path in vault* keep links
readable outside Obsidian; an attachment folder fixed per note
(`./attachments`) keeps images findable.

Any other folder name works — `my/obsidian-vault-directory` and
`my/obsidian-inbox-subdir` are customisable, and the script takes
`--vault` and `--notes` — but the folder must be dedicated to pending
imports. Pointing the importer at a folder that also holds finished
notes would empty it into the silos.

### Use

```
C-c n t o  d   dry run — reports what would happen, writes nothing
           i   import
           l   the last report again
           o   the vault inbox folder in Dired
```

Modified buffers under `~/notes/` are saved before the import starts and
the written files are reverted afterwards, because the files being
appended to are usually open. The list of files to revert comes from the
script, which knows what it wrote.

The script runs on its own as well, which is the way to use it from a
machine where this configuration is not installed:

```sh
python3 tools/obsidian_import.py                 # dry run
python3 tools/obsidian_import.py --write
```

---

## What happens without being asked

- **Auto-commit and push.** Five minutes idle and on exit, for `~/notes`
  and for this repository. Notes get `Auto-commit: <date>`; the
  configuration does not — a config change is a decision worth
  describing.
- **The dashboard opens** once startup finishes.
- **Buffers are renamed** to note titles (`denote-rename-buffer-mode`).
- **Dired shows Denote name components** in distinct faces.
- **Wrapping and fonts are chosen per silo** when a note is visited.
- **The session is restored**, with a trim policy; pinned buffers
  (`C-c d k`) survive it.
- **Backups and autosaves are separated** by location — note backups go
  to `~/notes/.backups/`, everything else to `~/.emacs.d/backups/` — and
  ten versions are kept.

---

## Design principles

These recur, and most of them were learned by getting them wrong first.
`CHANGELOG.md` has the incidents.

**Derived, never stored.** A fact computable from another fact is
computed. Hub membership is not recorded in the member note; the
weekday is not written into a journal title; backlinks are not a front
matter field. Two copies of one fact drift, and the drift is silent.

**Structure identifies, prose does not.** A journal note is recognised
by its `journal` keyword and its date, never by its title or slug.
Titles are prose and must stay free to change. This was originally
wrong — eight places across four modules tested a `-journal` slug — and
the fix is why a journal can now be retitled to "Obrona licencjatu"
without disappearing from four reports.

**One owner per variable.** `org-agenda-files` belongs to `437-tasks.el`
and `428-writing-projects.el` delegates to it; `visual-fill-column-*`
belongs to `510-visual-fill.el` and nothing else may touch it. Two
modules setting one variable means the load order decides the
behaviour.

**Degrade, do not signal.** A missing optional module costs its own
features and nothing else. Menu entries skip, file lists filter,
missing helpers produce a sentence instead of a backtrace.

**Reuse upstream.** Denote's own prompts, link formats and rename
machinery are called rather than reimplemented, so this configuration
does not have to track their internals. Where a package already solves
a problem — `org-web-tools`, `org-transclusion`, `denote-sequence` — it
is used.

**Measure before optimising.** `denote-infer-keywords` stays on and
`denote-directory-files` is not cached globally, both deliberately: a
stale cache in a directory Syncthing writes into is a worse failure
than a slow prompt.

**Batch operations preview first.** Anything touching hundreds of files
offers a dry run.

---

## Known issues

From an audit on 2026-08-31, recorded rather than silently carried:

1. **Twenty-one privately-named symbols are called across module
   boundaries.** The double-dash convention has stopped being reliable.
   Worst case: `227-denote-identifiers.el` is a library by every measure
   and half its exported API is named as internal.
2. **`428-writing-projects.el` and `437-tasks.el` reference each other.**
   Both directions are guarded, but the arrow from `28` to its own
   extension is backwards; `28` already has the hook mechanism to avoid
   it.
3. ~~**`18-zotero-transient.el` is a menu with no other content**~~ --
   resolved 2026-10-25zg: the menu is at the bottom of
   `417-bibliography.el`, whose commands it runs.
4. **`#+INCLUDE:` paths break on rename**; Denote identifier links do
   not. Known limitation of the writing-project and transclusion export
   path.
5. **The help text in `208-keybindings.el` is a hand-maintained snapshot
   of facts that live in three other places** — the bindings
   themselves, `which-key`, and `function_helper.org`. It has drifted
   twice. `hooks/lint.py` now catches keys it advertises that nothing
   binds, but a checker treats the symptom; generating the buffer from
   the live keymaps would remove the possibility.

## Repository contents

```
init.el                  module load order, with the reasoning
custom.el                Customize-managed settings; the faces block is
                         deliberately empty — see the note at the top
modules/                 the configuration, one folder per group of MODULES.org:
  000-loader/            000-core.el: the loader, settings, silos, dates
  100-emacs/             Emacs itself, whatever the notes
  200-foundation/        what everything else needs
  300-notes-core/        the daily way of writing notes
  400-notes-extensions/  optional additions to the notes
  500-look/              the default look
  600-look-modifications/ changes to that look
  700-output/            PDF, DOCX, sites
  800-overview/          reports on the collection
MODULES.org              which group each module is in, and why
function_helper.org      user-facing command reference (C-c n h)
CHANGELOG.md             session log: months, conventions, lessons learned
changelog/               the sessions, one file per month: what changed and why
tests/                   ERT tests, run with emacs -Q --batch
hooks/                   pre-commit consistency checks
tools/                   scripts driven from Emacs
  obsidian_import.py     incremental Obsidian → Denote import (C-c n t o)
  repo-docs-build.el     the repository docs site generated in batch, for a server
  blog-sites-build.el    sites of notes (746-blog.el) generated in batch, for a server
convert_journal.py       one-off Obsidian → Denote migration script, kept
                         as a record of the 2026-07 migration
ui-state.el              persisted UI choices (theme, sizes)
theme-state.el           persisted theme choice
.gitignore               privacy-oriented: session state, typing data,
                         undo history and desktop files are never committed
```

## Before committing a change

Automated. Install the hooks once per clone:

```sh
git config core.hooksPath hooks
```

Six checks then run on every commit — that modules still read as Lisp,
that no symbol is defined twice, that every `Docs:` anchor exists, that
every documented function still does, that every key the help text
advertises is still bound, and that modules were not staged without a
CHANGELOG entry. Further checks block privately-named symbols crossing
module boundaries, one menu key given to two commands, and personal
strings in committed files; the full list is in `hooks/HOOKS-README.md`.

Run them by hand at any time with `python3 hooks/lint.py`; see
`hooks/HOOKS-README.md` for what each one can and cannot see.

## Licence

No licence has been chosen. Everything here is written for one person's
use; treat it as reference material rather than as something to depend
on.
