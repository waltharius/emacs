;;; 204-denote.el --- Denote configuration with multi-silo support -*- lexical-binding: t; -*-

;; MyPKS-Requires:
;; MyPKS-Optional: no
;; Docs: ~/.emacs.d/function_helper.org::#notes-root-and-silos

;;; Commentary:
;; Denote note-taking system with 3 silos:
;; - ~/notes/journal/ - Private daily notes
;; - ~/notes/pks/     - Personal Knowledge System
;; - ~/notes/docu/    - Documentation and technical notes
;;
;; Updated to use new Denote 4.1.0 API (no deprecation warnings)
;;
;; NOTE: Visual-fill-column setup is handled entirely by 510-visual-fill.el.
;; Do not add visual-fill or fill-column hooks here.

;;; Code:

;; ============================================================
;; DENOTE: Core package
;; ============================================================

(use-package denote
  :ensure t
  :custom
  (denote-directory my-notes-dir)
  (denote-known-keywords my-denote-keywords)
  (denote-infer-keywords t)
  (denote-sort-keywords t)
  (denote-file-type nil)
  (denote-prompts '(title keywords)))

;; ============================================================
;; CONSULT-DENOTE: Better search integration
;; ============================================================

(use-package consult-denote
  :ensure t
  :after (denote consult)
  :config
  (consult-denote-mode 1))

;; ============================================================
;; NOTE PROMPTS: NEWEST NOTE FIRST
;; ============================================================
;; Denote sorts the candidates of its note prompt (`denote-file-prompt',
;; and consult-denote's prompt, which takes the same metadata) by the
;; time the file was last written, newest first: `denote-file-prompt-sort'
;; in `denote-file-prompt-extra-metadata'.  A journal entry from 2021
;; whose drawer was touched yesterday then stands above a note written
;; three days ago (seen by the owner, 2026-12-06).  Here the order is
;; the identifier's, the moment the note was created, which a later edit
;; does not move, whichever silo the note is in.  Files without an
;; identifier (a README, an attachment) come last, in the order they
;; came.
;;
;; Set in the metadata Denote reads, not by advice: the variable exists
;; for this ("Extra `completion-metadata' for the `denote-file-prompt'"),
;; and Vertico takes a `display-sort-function' from the metadata before
;; its own sorting.

(defun my/denote-sort-newest-first (files)
  "Return FILES, a list of note file names, newest note first.
By the identifier in the name (`denote-retrieve-filename-identifier'),
the moment the note was created; a later edit does not move it.  Files
without one come last, in the order they came.  Also used by
`my/notes-find-by-name' (341-notes-search.el).

Each identifier is read once, not at every comparison: a prompt over
four thousand notes would otherwise read it some fifty thousand times."
  (mapcar #'cdr
          (sort (mapcar (lambda (file)
                          (cons (or (denote-retrieve-filename-identifier file) "")
                                file))
                        files)
                (lambda (a b) (string> (car a) (car b))))))

(defvar denote-file-prompt-extra-metadata)

(with-eval-after-load 'denote
  (when (boundp 'denote-file-prompt-extra-metadata)
    (setf (alist-get 'display-sort-function denote-file-prompt-extra-metadata)
          #'my/denote-sort-newest-first)))

;; ============================================================
;; DENOTE-ORG: Links to a heading  (C-c n i l h, C-c n i l i)
;; Docs: ~/.emacs.d/function_helper.org::#fn-my-denote-link-to-heading
;; ============================================================
;; denote-org is Denote's own package for Org notes, by the same author,
;; on GNU ELPA (split out of Denote in its version 4.0).  Its command
;; `denote-org-link-to-heading' asks for a note, then for one of its
;; headings, and inserts [[denote:ID::#CUSTOM_ID][Title::Heading]].  A
;; heading without a CUSTOM_ID gets one, in a PROPERTIES drawer under
;; the heading, so the link survives renaming the heading.  With C-u the
;; heading is one of the current note.  Org notes only: in a Markdown
;; note it says so.
;;
;; A HEADING OF THE SAME NOTE: AN INTERNAL LINK (since 2026-12-14e,
;; reworked 2026-12-14f).  Denote's prompt for a note leaves out the
;; note being edited (`denote-file-prompt' asks `denote-directory-files'
;; to omit the current file), so a heading of this note is reached only
;; by C-u -- which has to be pressed inside the menu (C-c n i C-u l h):
;; pressed before C-c n it goes to the menu, not to the entry.  Hence
;; `my/denote-link-to-heading-here', its own key "li".
;;
;; denote-org has no option for the link itself: to the note's own
;; heading it still writes [[denote:ID::#...]].  Whenever the link just
;; inserted names the note the text is in, `my/denote-link-to-heading'
;; rewrites it into Org's link inside a file, [[#CUSTOM_ID][Heading]],
;; described by the heading's text alone.  "The note the text is in" is
;; also the target of a capture: a capture buffer has no file of its
;; own, but it is an indirect buffer of the note the entry goes into.
;; Choosing the heading and writing its CUSTOM_ID stay Denote's.  Such a
;; link is not found by `denote-org-backlinks-for-heading', which looks
;; for denote: links only.
;;
;; `denote-org-store-link-to-heading' stays nil on purpose.  The command
;; does not need it, and set to `id' it would make `org-store-link'
;; write a CUSTOM_ID under the heading of every capture started in a
;; note -- `org-capture' calls `org-store-link' -- whether the capture's
;; link is kept or not: what 306-capture.el avoids
;; (`my/capture-link-to-heading', 2026-11-27b).
;;
;; :defer t because the command is autoloaded by package.el.
;;
;; DENOTE 4.3 OR NEWER.  denote-org 0.3.1 calls
;; `denote-link--ol-format-heading-description', a name Denote has
;; only since 4.3.0 (renamed 2026-08-28; denote-org followed on
;; 2026-09-01).  Its Package-Requires says Denote 4.0.0, so package.el
;; installs it beside an older Denote, and the command then fails after
;; both prompts with "Symbol's function definition is void" (seen by
;; the owner on 2026-12-06).  `my/denote-org-usable-p' checks for that
;; function before anything is asked.

(use-package denote-org
  :ensure t
  :defer t)

(declare-function denote-org-link-to-heading "denote-org" (&optional current-file))
(declare-function denote-retrieve-filename-identifier "denote" (file))
;; Org is loaded whenever these run: denote-org's command works only in
;; an Org buffer.
(declare-function org-get-heading "org" (&optional no-tags no-todo no-priority no-comment))
(declare-function org-find-property "org" (property &optional value))
(declare-function org-link-make-string "ol" (link &optional description))
(declare-function org-link-unescape "ol" (link))
(defvar org-link-bracket-re)

;; package.el is loaded by then (package-initialize, early-init.el);
;; the require makes its names known to the byte compiler too.
(require 'package)

(defun my/denote--installed-version (package)
  "Return the installed version of PACKAGE as a string, or \"?\"."
  (or (ignore-errors
        (package-version-join
         (package-desc-version (cadr (assq package package-alist)))))
      "?"))

(defun my/denote-org-usable-p ()
  "Signal a `user-error' saying what to do when denote-org cannot work.
Missing package: how to install it.  Denote older than 4.3: how to
upgrade it (see the comment above `use-package denote-org').  Return t
otherwise."
  (unless (fboundp 'denote-org-link-to-heading)
    (user-error "Links to a heading need the package denote-org: M-x package-install RET denote-org"))
  (require 'denote-org)
  (unless (fboundp 'denote-link--ol-format-heading-description)
    (user-error "denote-org needs Denote 4.3 or newer, installed is %s: M-x my/packages-upgrade, then restart Emacs"
                (my/denote--installed-version 'denote)))
  t)

(defun my/denote-call-tidily (function)
  "Call FUNCTION; then save and close the notes it opened or changed.
Every file buffer other than the current one that had no unsaved change
before FUNCTION ran is saved if it has one now, and closed if FUNCTION
opened it.  A buffer with unsaved changes of its own is left as it was:
saving it would save the owner's half-done edit with ours.  Runs also
when FUNCTION is quit or fails.  Return what FUNCTION returns.

Shared by the commands that link to a place in another note: Denote's
`denote-org-link-to-heading' and the content search of
341-notes-search.el both open that note and write a CUSTOM_ID into it,
and neither would otherwise save it -- the link would point at an
identifier that exists only in a buffer nobody looks at.  The capture's
link to a heading does the same for its one note (306-capture.el)."
  (let ((here (current-buffer))
        (open (buffer-list))
        (unsaved (seq-filter #'buffer-modified-p (buffer-list))))
    (unwind-protect
        (funcall function)
      (dolist (buffer (buffer-list))
        (unless (or (eq buffer here)
                    (memq buffer unsaved)
                    (not (buffer-file-name buffer)))
          (with-current-buffer buffer
            (when (buffer-modified-p)
              (save-buffer)))
          (unless (memq buffer open)
            (kill-buffer buffer)))))))

(defun my/denote--this-note ()
  "Return the file of the note the text at point belongs to, or nil.
The buffer's own file; in a capture buffer, which has none, the file of
the buffer it is an indirect buffer of -- the note the entry goes into."
  (or buffer-file-name
      (and (buffer-base-buffer)
           (buffer-file-name (buffer-base-buffer)))))

(defun my/denote--internal-heading-link (start end identifier keep-description)
  "Turn the Denote link between START and END into an internal Org link.
The text there must be exactly one link [[denote:IDENTIFIER::#CUSTOM_ID]
[...]] (or ::*Heading text, Denote's `context' form), IDENTIFIER being
the note the link is in; anything else is left alone.  It becomes
[[#CUSTOM_ID][Heading]] (or [[*Heading text][...]]): a link inside the
same file, which Org follows by itself.

The description becomes the heading's own text, without the note's
title, TODO keyword, priority or tags -- `org-get-heading', read at the
heading that holds the CUSTOM_ID, in the whole buffer (a narrowed note
or a capture buffer shows only part of it).  With KEEP-DESCRIPTION
non-nil (the owner selected a region, which Denote made the
description) the description stays as it was.  The new link is built
by `org-link-make-string', which escapes brackets in the heading's
text."
  (save-excursion
    (goto-char start)
    (when (and identifier
               (looking-at org-link-bracket-re)
               (= (match-end 0) end))
      (let* ((path (org-link-unescape (match-string-no-properties 1)))
             (old-description (match-string-no-properties 2))
             (search (and (string-match "\\`denote:\\([^:]+\\)::\\([#*].+\\)\\'" path)
                          (equal (match-string 1 path) identifier)
                          (match-string 2 path)))
             (heading (cond ((null search) nil)
                            ((string-prefix-p "*" search) (substring search 1))
                            (t (save-restriction
                                 (widen)
                                 (let ((pos (org-find-property "CUSTOM_ID" (substring search 1))))
                                   (when pos
                                     (goto-char pos)
                                     (org-get-heading t t t t))))))))
        (when search
          (delete-region start end)
          (goto-char start)
          (insert (org-link-make-string
                   search
                   (if (or keep-description (null heading))
                       old-description
                     heading))))))))

(defun my/denote-link-to-heading (&optional current-file)
  "Insert a link to a heading of a note; save and close what it opened.
Runs `denote-org-link-to-heading' (CURRENT-FILE, from \\[universal-argument]
pressed inside the menu, or `my/denote-link-to-heading-here': a heading
of the current note).

That command opens the chosen note in a buffer, writes a CUSTOM_ID
under the heading when there is none, and leaves the buffer open and
unsaved: the identifier the new link points at would wait in a buffer
nobody looks at.  `my/denote-call-tidily' saves that note afterwards
and closes it if the command opened it; a note with unsaved changes of
its own is left as it was.

A link to a heading of the note the text is in -- the current note, or
in a capture buffer the note the entry goes into -- is turned into
Org's internal link [[#CUSTOM_ID][Heading]] by
`my/denote--internal-heading-link'; a selected region stays the
description."
  (interactive "P")
  (my/denote-org-usable-p)
  (let* ((note (my/denote--this-note))
         (identifier (and note (denote-retrieve-filename-identifier note))))
    (when (and current-file (null note))
      (user-error "This buffer is not a note: no headings to link to"))
    ;; Where the link will start: Denote deletes a selected region and
    ;; inserts the link in its place, else at point.  A marker, because
    ;; Denote may first write a PROPERTIES drawer above it in this very
    ;; buffer (a heading of the current note without a CUSTOM_ID).
    (let ((start (copy-marker (if (region-active-p) (region-beginning) (point))))
          (described (region-active-p)))
      (unwind-protect
          (progn
            (my/denote-call-tidily
             (lambda ()
               (if (and current-file (null buffer-file-name))
                   ;; A capture buffer: denote-org takes "the current
                   ;; note" from `buffer-file-name', which this buffer
                   ;; lacks.  Lending it the note's file would not do:
                   ;; Emacs would then take this narrowed buffer for
                   ;; the note's own and denote-org would list only the
                   ;; entry's headings.  So the note prompt is answered
                   ;; with the note instead, for this call only, and
                   ;; denote-org reads the note's own, whole buffer.
                   (let ((answer (lambda (&rest _) note)))
                     (advice-add 'denote-file-prompt :override answer)
                     (unwind-protect
                         (call-interactively #'denote-org-link-to-heading)
                       (advice-remove 'denote-file-prompt answer)))
                 (let ((current-prefix-arg current-file))
                   (call-interactively #'denote-org-link-to-heading)))))
            (when (> (point) start)
              (my/denote--internal-heading-link
               (marker-position start) (point) identifier described)))
        (set-marker start nil)))))

(defun my/denote-link-to-heading-here ()
  "Insert an internal link to a heading of the current note.
`my/denote-link-to-heading' with its CURRENT-FILE argument: the prompt
lists the headings of the note the text is in (in a capture buffer, of
the note the entry goes into), and the link is [[#CUSTOM_ID][Heading]].
Its own key, because Denote's note prompt leaves the current note out
and a \\[universal-argument] typed before the menu does not reach the entry."
  (interactive)
  (my/denote-link-to-heading '(4)))

(with-eval-after-load '212-transient
  (my/transient-append 'my/notes-insert-menu "lL"
                       '("lh" "Link to heading" my/denote-link-to-heading))
  (my/transient-append 'my/notes-insert-menu "lh"
                       '("li" "Link to heading in this note" my/denote-link-to-heading-here)))

;; ============================================================
;; HOW MULTI-SILO SEARCH WORKS
;; ============================================================
;;
;; KEY INSIGHT: denote-directory is set to ~/notes/ (root)
;;
;; This means ALL denote functions automatically search:
;; - ~/notes/journal/
;; - ~/notes/pks/
;; - ~/notes/docu/
;; - Any other subdirectories
;;
;; Individual note creation functions explicitly set target directory.

;; ============================================================
;; DENOTE CONVENIENCE SETTINGS
;; ============================================================

;; Enable buffer renaming for Denote notes once, at startup.
;; NOTE: previously this was added to `denote-after-new-note-hook',
;; which meant the (global) mode only became active after the first
;; note created in a session, and the hook re-ran the mode function on
;; every subsequent note.  Enabling it here is the intended usage.
(denote-rename-buffer-mode 1)
;; Named `denote-link-button-action' until Denote 4.0, an obsolete alias
;; of this one since (2026-10-23, weekly compilation).
(setq denote-open-link-function #'find-file)

;; ============================================================
;; ORG-MODE SETTINGS FOR DENOTE
;; ============================================================

;; Disable auto-indent in org-mode (controlled separately).  A named
;; function, so that it can be removed from the hook and reads as itself
;; in `describe-variable' (code review B2; a lambda until 2026-10-25).
(defun my/org-no-electric-indent ()
  "Turn electric indentation off in this Org buffer."
  (electric-indent-local-mode -1)
  (setq-local electric-indent-chars nil))

(add-hook 'org-mode-hook #'my/org-no-electric-indent)

(setq org-list-allow-alphabetical t)
(setq org-list-demote-modify-bullet
      '(("+" . "-") ("-" . "+") ("*" . "-") ("1." . "a.")))
(setq org-columns-default-format
      "%40ITEM(Title) %10STATUS %8YEAR %6PAGES %10PROJECT")
(setq org-return-follows-link t)
(setq org-mouse-1-follows-link t)

;; Confirm before executing elisp links (security: external .org files)
(setq org-link-elisp-confirm-function #'y-or-n-p)   ; renamed in Org 9.3

;; ============================================================
;; E4 — ORG-CLOCK PERSISTENCE IS OWNED BY 428-writing-projects.el
;; ============================================================
;; This block used to set `org-clock-persist' and `org-clock-persist-file'
;; to nil, on the grounds that time tracking was not part of this
;; workflow.  It now is: writing projects clock work against tasks in
;; their hub file, and a writing session outlives an Emacs session.
;;
;; Nothing is set here any more.  `org-clock-persist-file' in particular
;; must name a real file -- no-littering's, in var/ of this machine
;; (000-core.el): `org-clock-persistence-insinuate' writes to it on every
;; clock change, and a nil file name errors out.
;; See the Clock section of 428-writing-projects.el.

;; ============================================================
;; TITLE PROMPT: do not offer past titles as completion candidates
;; ============================================================
;; `denote-history-completion-in-prompts' makes Denote offer previous
;; minibuffer inputs as completion candidates for every prompt listed
;; in `denote-prompts-with-history-as-completion'.
;;
;; For KEYWORDS that is exactly right: reusing an existing keyword is
;; the whole point, and it keeps the vocabulary consistent.
;;
;; For TITLES it is actively misleading.  Every title ever typed stays
;; on the suggestion list for the rest of the session, including titles
;; that were later renamed away.  The list then advertises notes that
;; no longer exist under that name, which looks like duplicate notes
;; even though nothing is duplicated on disk.  Titles are also rarely
;; worth reusing verbatim, so the completion buys nothing in exchange.
;;
;; Only the title prompt is removed; the rest keep their history.

(with-eval-after-load 'denote
  (when (boundp 'denote-prompts-with-history-as-completion)
    (setq denote-prompts-with-history-as-completion
          (remq 'denote-title-prompt
                denote-prompts-with-history-as-completion))))

;; ============================================================
;; DIRED: highlight the parts of Denote file names
;; ============================================================
;; `denote-dired-mode' font-locks the components of a Denote file name
;; (identifier, signature, title, keywords) in different faces, which
;; makes long file names far easier to scan.  Harmless in directories
;; without Denote files: names that do not match are left alone.
;;
;; `dired-hide-details-mode' removes the permissions/owner/size/date
;; columns, leaving the file names themselves as the only content.

(add-hook 'dired-mode-hook #'denote-dired-mode)
(add-hook 'dired-mode-hook #'dired-hide-details-mode)

;; ============================================================
;; BACKLINKS: where the backlinks buffer appears
;; ============================================================
;; `denote-backlinks' (C-c d b) lists the notes that link to the current
;; one.  By default Denote shows that list wherever `display-buffer'
;; decides, which for a reference list is the wrong place: it is read
;; alongside the note, not instead of it.  A side window on the right at
;; a quarter of the frame width keeps both visible.
;;
;; This setting used to live in 815-workspace.el, whose header advertised
;; it as a "Denote backlinks panel" feature of the dashboard.  It is one
;; Denote variable and it belongs with the rest of the Denote
;; configuration.

(with-eval-after-load 'denote
  (setq denote-backlinks-display-buffer-action
        '((display-buffer-reuse-window
           display-buffer-in-side-window)
          (side . right)
          (slot . 0)
          (window-width . 0.25)
          (inhibit-same-window . t))))

;; ============================================================
;; SCANNING COST: what is deliberately NOT tuned
;; ============================================================
;; Every Denote prompt, backlink buffer and keyword completion is built
;; from `denote-directory-files', which walks the whole notes tree.  Two
;; tempting optimisations are refused here, on purpose:
;;
;; `denote-infer-keywords' stays t.  It makes Denote read the keyword
;; vocabulary from existing file names, which is what keeps the tag set
;; consistent and what makes `my/notes-read-keywords' (205-notes.el)
;; useful at all.  Turning it off would trade a correctness feature for
;; an unmeasured speedup.  If a profiler report ever shows keyword
;; inference dominating a prompt, the fix is to pin the vocabulary in
;; `denote-known-keywords' and set `denote-infer-keywords' to nil --
;; but measure first:
;;
;;   (benchmark-run 3 (denote-directory-files))
;;   (length (denote-directory-files))
;;
;; Nothing caches `denote-directory-files' globally.  A stale cache in a
;; tree that Syncthing writes into would list notes that no longer
;; exist, which is a worse failure than a slow prompt.  The one cache
;; that does exist (630-link-tooltips.el) is confined to tooltip text,
;; expires in seconds, and is unreachable from any prompt.
;;
;; If the file count is far above the number of real notes, the tree is
;; being walked into directories that hold none -- .git, Syncthing's
;; .stversions, attachment folders.  `denote-excluded-directories-regexp'
;; is owned by 425-inbox-review.el and widening it there is the fix that
;; helps every Denote operation at once.

(provide '204-denote)
;;; 204-denote.el ends here
