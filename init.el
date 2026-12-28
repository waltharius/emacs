;;; init.el --- Clean Emacs configuration (Refactor 2026-01) -*- lexical-binding: t; -*-
;;; Commentary:
;; Minimal configuration - only essential features
;; Built from scratch, tested incrementally

;;; Code:
(setq use-package-compute-statistics t)
;; ============================================================
;; PERFORMANCE: Startup optimization
;; ============================================================

(setq gc-cons-threshold most-positive-fixnum)

;; Steady-state collector threshold, restored once startup is over.
;;
;; NOTE ON THE VALUE: 26-performance.el used to set this to 64 MB on the
;; grounds that inline images raise the allocation rate.  That setting
;; never took effect -- modules load from this file's body, so
;; `after-init-hook' ran afterwards and put the value back to 16 MB.
;; Emacs has therefore been running at 16 MB all along, apparently
;; without trouble.  The value is left where it demonstrably works;
;; raising it is an experiment to run deliberately and measure, not a
;; side effect of moving a setting between files.
(add-hook 'after-init-hook
          (lambda ()
            (setq gc-cons-threshold (* 16 1024 1024))
            (message "✨ Emacs ready (Main)!")))

;; ============================================================
;; CUSTOM FILE: one per machine, hosts/<host>/custom.el
;; ============================================================
;; Set and loaded at the top of modules/000-loader/000-core.el, before any option
;; is defined and before any package loads Org (which is what loading
;; it early here was for).  See "Settings of this machine" there.

;; ============================================================
;; WINDOW TITLE: Identify this is window
;; ============================================================

(setq frame-title-format
      '("Emacs [My note system] - "
        (:eval (if (buffer-file-name)
                   (file-name-nondirectory (buffer-file-name))
                 "%b"))))

;; ============================================================
;; LOAD MODULES (in correct order)
;; ============================================================
;; 000-core.el first, by path: it reads this machine's settings and
;; defines the loader.  Every other module is named once below, in load
;; order, and `my/modules-load' (000-core.el) loads it -- or leaves it
;; out when its header says it is optional and this machine has it in
;; `my/modules-off' (C-c n , m), or when a module it needs was not
;; loaded.  An error inside an optional module is reported after
;; start-up instead of stopping it; a core module still stops it.
;; Which modules are optional, and what each needs, is in each file's
;; header (MyPKS-Optional, MyPKS-Requires), not here.

(load (expand-file-name "modules/000-loader/000-core.el" user-emacs-directory)) ; Package system + variables

(my/modules-load
 '(
   "101-ui"                   ; Sessions, windows, completion, mode line
   "501b-frame-bars"        ; Tool bar and scroll bar off (optional)
   "102-editing"              ; Modern conveniences
   "302b-bold-marker"         ; Obsidian-style bold (word*)
   "303-spelling"             ; Spellcheck (WORKING!)
   "304-sentence-capitals"    ; Capital letter at sentence start (captain)
   "503b-fonts"               ; Fonts (PlaypenSans for journals)
   "204-denote"               ; Denote multi-silo
   "205-notes"                ; Note functions
   ;; Optional: without it nothing warns of a name close to an existing
   ;; one, and nothing else changes.
   "206-similar-names"        ; Similar-name warnings (capture headings)
   ;; Optional: without it there are no metrics commands and no menu
   ;; entries for them, and nothing else changes.
   "405b-journal-metrics"     ; Journal metrics (C-c n c w / W)
   ;; Optional: without it there is no place command and no menu entry
   ;; for it; `#+place:' keywords already in the notes stay there.
   "405c-journal-places"      ; Place of a journal day (C-c n i g)
   "306-capture"              ; Org-capture (SMART DATE!)
   "207-git"                  ; Git auto-commit
   "208-keybindings"          ; Keybindings
   "509-theme"                ; Theme (light)
   "510-visual-fill"          ; Centered text
   "511-org-appearance"       ; Org visual enhancements
   "212-transient"            ; Transient menu (C-c n)
   ;; Optional: every entry of the menus found by words, with its keys.
   ;; The menus are read when it is called, so its place here is free.
   "253-menu-search"          ; Search of the menus (C-c n /)
   "313-centered-writing"     ; Writeroom mode (C-c n W)
   "114-typing-analytics"     ; Typing statistics (keyfreq + keylog)
   "815-workspace"            ; Obsidian-like panels (EXPERIMENTAL)
   "716-org-export"
   ;; Optional: how a PDF looks, chosen in a menu; needs 716-org-export.el.
   "717-pdf-settings"         ; PDF settings (C-c n x s)
   "417-bibliography"         ; Citar, CSL, references
   "117b-document-viewers"    ; pdf-tools and nov (optional)
   "417c-zotero"              ; Zotero's attachments folder (off on a new machine)
   "417d-zotero-annotations"  ; Zotero annotations into a note (C-c x a; off on a new machine)
   "419-philosophy-notes"     ; Philosophy note types (C-c n l)
   "420-transclusion"         ; transclusion for note linking inside other notes
   "821-dashboards"           ; Historical dashboards (C-c n f h)
   "422-zettelkasten"         ; Folgezettel sequences (C-c n z)
   "323-fixed-tabs"           ; Route commands to named tabs
   "424-readwise"             ; Readwise import (C-c r s)
   ;; This block is in dependency order rather than numeric order.
   ;; 227-denote-identifiers.el owns the identifier helpers; 25 loads them
   ;; by path when they are missing, which used to make this file load 27
   ;; a second time, and 26 calls them too.  Loading 27 first makes that
   ;; fallback dormant, which is what it is for.
   "227-denote-identifiers"   ; Identifier integrity after md files moved to org format
   "425-inbox-review"         ; Inbox review for old notes from Obsidian
   "826-maintenance"          ; Integrity checks and repairs (C-c n !)
   ;; Optional: renaming a keyword across the collection, K in the
   ;; repairs column of the Maintenance menu (826-maintenance.el's).
   "826b-maintenance-repairs" ; Keyword repairs (C-c n ! K)
   "428-writing-projects"     ; Writing projects (C-c n p)
   "729-writing-export"       ; ODT/DOCX export via ox-odt + LibreOffice
   "630-link-tooltips"        ; Cheap mouse tooltips over denote: links
   "331-org-images"           ; Image attachments (C-c n i i)
   "332-web-links"            ; insert web link (C-c n i l u)
   "333-denote-hubs"          ; Hub notes (C-c n i H)
   ;; Optional: link texts brought up to the titles of the notes they
   ;; open.  Loaded after 227-denote-identifiers.el, whose identifier
   ;; table it reads, and after 212-transient.el, whose Document menu it
   ;; inserts into (it waits for it otherwise).
   "334-link-titles"          ; Link titles (C-c n d t / p / T)
   ;; Loaded last, and optional.  It appends to the View menu
   ;; from 212-transient.el and defines the faces that 815-workspace.el
   ;; references, both of which degrade rather than fail when absent:
   ;; a missing face renders as `default', and `my/transient-append'
   ;; skips a menu whose anchor it cannot find.
   "534-appearance"           ; Padding, faces, pulse (C-c u)
   ;; Optional: reports days missing from the journal series.
   ;; Degrades on its own if 405b-journal-metrics.el or 821-dashboards.el
   ;; are absent -- see the header of the module.
   "835-journal-gaps"         ; Journal gaps (C-c n f j)
   ;; Optional: summary statistics for the collection.  Reads
   ;; helpers from 26 and 27 and signals a readable error if either is
   ;; missing, rather than measuring nothing and reporting zero.
   "836-notes-stats"          ; Statistics (C-c n f s)
   ;; Optional: when a tag of the journal occurred, the intervals, and the
   ;; years by months.
   "837-tag-occurrences"      ; Occurrences of a tag (C-c n f o)
   ;; Optional: task capture, project routing, agenda files.
   ;; Loaded after 428-writing-projects.el on purpose: it takes over
   ;; `org-agenda-files' from that module, and taking over requires
   ;; having the last word.  Without 28 it still works and the agenda
   ;; holds this module's own files only.
   "437-tasks"                ; Tasks & agenda (f8, C-c n A)
   ;; Optional: org-habit setup, fast logging, derived history.
   ;; Loaded after 437-tasks.el because it adds its file to that module's
   ;; `my/tasks-extra-agenda-files' and appends to its menu.  Without 37
   ;; the commands still work; the habit file is simply not in the
   ;; agenda, so no consistency graphs are drawn.
   "438-habits"               ; Habits (f9, C-c n H)
   ;; Optional: remotes and staleness checks for project
   ;; repositories.  Loaded after 428-writing-projects.el, whose creation
   ;; hook it uses; without that module every command reports that there
   ;; are no projects and does nothing.
   "439-project-git"          ; Project git (C-c n p G)
   ;; Optional: the projects' git server through its API --
   ;; repositories made before the first push, the organisation set up
   ;; or made, projects moved into it.  After 439-project-git.el, whose
   ;; settings, hooks and menu it extends.
   "441-project-server"       ; Project server API (C-c n p G o, M)
   ;; Optional: markdown-mode set up to match the Org notes,
   ;; and a Markdown note-creation command.  Loaded last because it only
   ;; borrows -- the per-silo typeface from 503b-fonts.el, the docu column
   ;; width from 510-visual-fill.el, two menu entries via 212-transient.el,
   ;; `my/denote-base' from 205-notes.el -- and every borrow is guarded, so
   ;; deleting the file removes Markdown support and nothing else.
   "440-markdown"             ; Markdown notes (C-c n t m)
   ;; Optional: the advanced search commands.  Loaded after
   ;; 212-transient.el because it takes over the "g" entry of the Find
   ;; menu through `my/transient-replace'; without this file that entry
   ;; keeps its original `consult-denote-grep' binding, which is the
   ;; intended degradation.
   "341-notes-search"         ; Search (C-c n f g / n)
   ;; Optional: the front end for tools/obsidian_import.py.
   ;; Loaded after 212-transient.el, whose Tools menu it appends to, and
   ;; after 000-core.el, whose `my-notes-dir' it passes to the script.
   ;; Without this file the import is still available from a shell; only
   ;; the menu entry and the buffer handling around it disappear.
   "442-obsidian-import"      ; Obsidian import (C-c n t o)
   ;; Optional: spaced repetition with org-drill.  Loaded after
   ;; 212-transient.el, whose main menu it appends to, and after
   ;; 204-denote.el, whose file-name keywords identify the card decks.
   ;; Without this file org-drill is simply not installed; nothing else
   ;; refers to it.
   "443-drill"                ; Flashcards (C-c n r)
   ;; Optional: hide or show inline images in the buffer being
   ;; written in.  Loaded after 212-transient.el, whose View menu it
   ;; appends to, and after 440-markdown.el, so that the Markdown half is
   ;; there when the command asks for it.  Without this file images are
   ;; governed by `org-startup-with-inline-images' and Org's own
   ;; C-c C-x C-v alone.
   "644-image-display"        ; Images on/off (C-c u i)
   ;; Optional: the words of the prose and their growth in the session,
   ;; in the mode line; standard pages in the report.  101-ui.el asks
   ;; for it through `featurep', so without this file the mode line
   ;; counts every word of the buffer, without growth.  Loaded after
   ;; 212-transient.el, whose Document menu it adds a column to.
   "645-standard-pages"       ; Prose count (C-c n d w, W)
   ;; Optional: the type of each file (ORG, MD, PDF ...) after the date
   ;; in Denote's prompts for a note.  Without it the prompts show
   ;; Denote's own lines; nothing else refers to it.
   "646-file-type-labels"     ; File types in note prompts
   ;; Optional: selected notes published as a Hugo blog.
   ;; Loaded after 212-transient.el, whose Export menu it appends to, and
   ;; after 716-org-export.el, whose denote-link filter it switches off
   ;; for its own exports only.  Without this file nothing is published
   ;; and no other module notices.
   "746-blog"                 ; Blog (C-c n x b)
   ;; Optional: Markdown docs of the NixOS repository as a
   ;; separate Hugo site.  Loaded after 212-transient.el, whose Export
   ;; menu it appends to; depends on no other module.
   "747-repo-docs"            ; Repo docs (C-c n x r)
   ;; Optional: favourite and recently changed settings.
   ;; Loaded after 212-transient.el, whose settings menu it appends to,
   ;; and after 000-core.el, whose settings folder keeps its record.
   ;; Without this file Customize works as before.
   "148-settings-tools"       ; Settings tools (C-c n , * r z)
   ;; Optional: upgrade the installed packages after copying the
   ;; package folder, and go back to such a copy.  Loaded after
   ;; 826-maintenance.el, whose Maintenance menu it adds a column to;
   ;; without that module the commands remain for M-x.
   "149-packages"             ; Package upgrades (C-c n ! U B L)
   ;; Optional: the citation under point shown in the echo area as the
   ;; export will render it.  Needs 417-bibliography.el, whose renderer
   ;; and settings it uses; adds no key and no menu entry.
   "450-cite-preview"         ; Citation preview (echo area)
   ;; Optional: glossary of terms and concept notes, looked up from any
   ;; buffer into a side window.  Loaded after 212-transient.el, whose
   ;; Create menu it appends to (it waits for it otherwise).
   "451-glossary"             ; Glossary (C-c i, C-c n c g, C-c n f R)
   ;; Optional: dated observations of one subject in one note, with
   ;; conclusions below and a link in the journal on request.  Loaded
   ;; after 212-transient.el, whose Create menu it appends to.
   "452-observations"         ; Observations (C-c n c o, D, O, l)
   ;; Optional: the built-in tab line -- a row of tabs at the top of
   ;; each window, one per buffer the window has shown -- on at every
   ;; start, hidden in side windows.  Loaded after 212-transient.el,
   ;; whose View menu it inserts into (it waits for it otherwise), and
   ;; after 644-image-display.el, so that its entry comes after m.
   ;; Without this file the tab line is off unless switched on by hand.
   "103-window-tabs"          ; Tabs in windows (C-c u l, C-c n v l)
   ))

(add-hook 'emacs-startup-hook
          (lambda ()
            (message "TOTAL startup: %.3f seconds"
                     (float-time (time-subtract (current-time)
                                                before-init-time)))))

(provide 'init)
;;; init.el ends here
