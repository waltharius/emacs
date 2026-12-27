;;; 306-capture.el --- Org-capture for ideas -*- lexical-binding: t; -*-

;; MyPKS-Requires: 205-notes
;; MyPKS-Optional: yes
;; MyPKS-Switch: my/capture-mode
;; Docs: ~/.emacs.d/function_helper.org::#capture-system

;;; Commentary:
;; Quick capture system for ideas and fleeting thoughts.
;;
;; C-c n c    — Ideas capture (opens to the RIGHT of the current window)
;; C-c c      — Standard org-capture menu
;;
;; Confirming a capture with C-c C-c asks two questions.  The first,
;; "Keep source link? (y/N)", decides whether the SOURCE property
;; survives; any key other than y drops it, RET included, because a link
;; back to the note that happened to be open rarely says anything about
;; a fleeting thought.  The second has three answers: TAB onto an
;; existing capture heading files the capture under it, typed text names
;; a new heading, and an empty answer leaves the capture where it is.
;; An untitled capture filed under an existing heading is appended
;; directly below the last line of that heading's own text -- a new list
;; item lands right under the previous one -- with a source line only
;; when the origin differs from the last one already recorded there.  A
;; capture given a title on its `**' line becomes a subheading instead
;; (`my/capture--ask-target' has the table).  A continuing thread stays
;; one heading rather than becoming two nearly identical ones.
;;
;; Processing captures:
;; C-c n c m  — Promote heading to Denote note (create or append)
;; C-c C-w    — Refile heading to existing note (standard org-refile)
;;
;; A capture heading gathered this way holds material from several
;; origins.  C-c n c m carries each across in capture order with its own
;; source line, emitting one only when the origin changes.
;;
;; Keywords for a promoted note are read by `my/notes-read-keywords'
;; from 205-notes.el, which init.el loads first, so that every tag
;; prompt in this configuration completes against the same vocabulary.
;;
;; When 206-similar-names.el is loaded (optional), a new heading name
;; close to an existing one, or a title close to a subheading of the
;; heading chosen, is offered the existing one first.
;;
;; HOW THE RIGHT-SIDE WINDOW WORKS
;; --------------------------------
;; org-capture-mode-hook fires after the capture buffer is created
;; and displayed. At that point we:
;;   1. Remember which window was selected when capture was invoked
;;      (stored in my/capture-origin-window before org-capture runs).
;;   2. In the hook, delete all windows except the origin, then split
;;      right, and display the capture buffer in the new right window.
;; This bypasses display-buffer-alist entirely, which org-capture
;; ignores for its own buffer management.

;;; Code:

;; Bound with `let' in this module to put a note in one folder.
;; Declared special here, because Denote may not be loaded yet when that
;; `let' runs: the binding would then be lexical, and Denote, loading
;; inside it, stops with "Defining as dynamic an already lexical var"
;; (tests/test-declarations.el).
(defvar denote-directory)

(require 'org)
(require 'org-capture)
(require 'org-element)
(require 'subr-x)
(require 'seq)
;; This module calls `denote' and `denote-retrieve-filename-identifier',
;; so declare the dependency explicitly
;; instead of relying on load order of other modules.
(require 'denote)

;; ============================================================
;; CAPTURE WINDOW: track origin window before capture fires
;; ============================================================

;; `my/capture-origin-window' and `my/org-capture-beside', which sets
;; and clears it, are in 000-core.el (since 2026-11-26), shared with the
;; task and habit captures.

(defun my/capture--show-right ()
  "Place the just-created capture buffer to the right of the origin window.
Called from `org-capture-mode-hook'.
Only acts when `my/capture-origin-window' is set, that is when the
capture was started through `my/org-capture-beside' (the ideas, task
and habit commands), not from the generic org-capture menu."
  (when (and my/capture-origin-window
             (window-live-p my/capture-origin-window))
    (let ((cap-buf (current-buffer))
          (origin  my/capture-origin-window))
      (setq my/capture-origin-window nil)
      ;; Placing the window is a convenience: if it fails -- a frame
      ;; too narrow to split -- the capture goes on where Org showed
      ;; it.  An error in `org-capture-mode-hook' aborts the capture
      ;; itself (outside review of 2026-11-26, B9; the side-window case
      ;; of that finding is handled in `my/org-capture-beside').
      (condition-case err
          (progn
            (delete-other-windows origin)
            (let ((right-win (split-window origin nil 'right)))
              (set-window-buffer right-win cap-buf)
              (select-window right-win)))
        (error
         (unless (get-buffer-window cap-buf)
           (pop-to-buffer cap-buf))
         (message "Capture not placed on the right: %s"
                  (error-message-string err)))))))

;; Added and removed by `my/capture-mode' (ON AND OFF, at the end).

;; ============================================================
;; ORG-CAPTURE: Templates
;; ============================================================

(defun my/capture--ensure-captures-file (&optional only-if-folder-exists)
  "Create `my-journal-captures' with its heading when it does not exist.
With ONLY-IF-FOLDER-EXISTS, do nothing while the journal silo has no
folder yet: at start-up a new, empty notes folder is left empty, and
the file is made by the first capture instead."
  (unless (file-exists-p my-journal-captures)
    (when (or (not only-if-folder-exists)
              (file-directory-p (file-name-directory my-journal-captures)))
      (make-directory (file-name-directory my-journal-captures) t)
      (with-temp-file my-journal-captures
        (insert "#+title: Ideas\n")
        (insert "#+filetags: :captures:\n\n")
        (insert "* Ideas\n\n")))))

(defun my/capture--template-string ()
  "Return the Ideas capture template for the buffer capture starts in.

Org calls this before it switches buffers, so the current buffer is
the one the capture comes from.  The SOURCE line is there only when
that buffer visits a file (`my/org-capture-origin').

The link is made by Org's `org-link-make-string' and goes in through
`my/org-capture-literal'.  Until 2026-11-26 the template was
`[[%(id)][%(title)]]': a title ending in `]' (\"Kant [KrV]\") closed
the link early, and Org, expanding the template after the title was in,
took `%^{...}' in a title for a prompt.  A buffer with no file gave a
link to \"Untitled\", removed again at C-c C-c.

Text selected when the capture starts goes in as a quote, the cursor
below it (`my/capture--quote', since 2026-11-26)."
  (let ((origin (my/org-capture-origin))
        (quote  (my/capture--quote)))
    (concat "* \n:PROPERTIES:"
            (when origin
              (concat "\n:SOURCE: "
                      (my/org-capture-literal (my/capture--source-link origin))))
            "\n:CAPTURED: %U\n:END:\n\n"
            (when quote (concat (my/org-capture-literal quote) "\n\n"))
            "%?")))

(defcustom my/capture-link-to-heading 'id
  "Where the source link of a capture from an Org Denote note points.

`id'      the heading point is under, by its CUSTOM_ID: stays right when
          the heading is renamed.  A heading without one gets it from
          Denote (`denote-link-ol-get-id') -- a drawer under the heading
          in the source note -- but only when the link is kept (y at
          C-c C-c), not for every capture.
`context' the heading point is under, by its text: changes nothing in
          the source note, breaks when the heading is renamed.
nil       the note as a whole, as before 2026-11-27.

Before the first heading, and in other notes, the link is to the note."
  :type '(choice (const :tag "Heading, by its CUSTOM_ID" id)
                 (const :tag "Heading, by its text" context)
                 (const :tag "The note only" nil))
  :group 'my/capture)

(declare-function denote-link-ol-get-id "denote" ())
(declare-function my/note-entry-position "205-notes" ())

(defun my/capture--origin-heading ()
  "Return (MARKER . TITLE) for the Org heading point is under, or nil.
Nil before the first heading, outside Org, for a heading with no title,
or when `my/capture-link-to-heading' is nil."
  (when (and my/capture-link-to-heading
             (derived-mode-p 'org-mode)
             (not (org-before-first-heading-p)))
    (save-excursion
      (org-back-to-heading t)
      (let ((title (org-get-heading t t t t)))
        (when (and title (not (string-empty-p (string-trim title))))
          (cons (point-marker) (string-trim title)))))))

(defun my/capture--source-link (origin)
  "Return the SOURCE link for ORIGIN, (LINK . TITLE) of the buffer.
For a Denote note with point under a heading, a link to that heading
as `my/capture-link-to-heading' says, described \"Title::Heading\" as
Denote's own heading links are (since 2026-11-27).  A heading with no
CUSTOM_ID yet gets a link to the note for now, and its marker is put in
the capture's properties (`:my/capture-heading'): `my/capture--ask-source'
makes the heading link when the link is kept."
  (let ((heading (and (string-prefix-p "denote:" (car origin))
                      (my/capture--origin-heading))))
    (if (not heading)
        (org-link-make-string (car origin) (cdr origin))
      (let ((description (format "%s::%s" (cdr origin) (cdr heading)))
            (custom-id (org-entry-get (car heading) "CUSTOM_ID")))
        (cond
         ((and custom-id (string-match-p "\\S-" custom-id))
          (org-link-make-string (format "%s::#%s" (car origin) custom-id)
                                description))
         ((eq my/capture-link-to-heading 'context)
          (org-link-make-string (format "%s::*%s" (car origin) (cdr heading))
                                description))
         (t
          (org-capture-put :my/capture-heading (car heading))
          (org-link-make-string (car origin) description)))))))

(defun my/capture--link-heading (source)
  "Return SOURCE turned into a link to the heading the capture recorded.
The heading gets a CUSTOM_ID from Denote if it has none; its note is
saved when it had no other unsaved change, so that the identifier does
not wait in a modified buffer.  SOURCE unchanged when there is no
recorded heading or its buffer is gone."
  (let ((marker (org-capture-get :my/capture-heading))
        (target (my/capture--link-target source)))
    (if (not (and marker (marker-buffer marker)
                  (buffer-live-p (marker-buffer marker))
                  target (fboundp 'denote-link-ol-get-id)
                  (string-match org-link-bracket-re source)))
        source
      (let ((description (match-string 2 source))
            (id (with-current-buffer (marker-buffer marker)
                  (let ((was-modified (buffer-modified-p)))
                    (prog1 (save-excursion
                             (goto-char marker)
                             (denote-link-ol-get-id))
                      (unless was-modified (save-buffer)))))))
        (org-link-make-string (format "%s::#%s" target id) description)))))

(declare-function org-escape-code-in-string "org-src" (s))

(defun my/capture--quote ()
  "Return the selected text of the current buffer as a quote block, or nil.

Org's `%i' would insert the selection as it is; a quote block keeps it
apart from the thought written under it.  Lines of it starting with `*'
or `#+' are escaped with a comma by Org's own `org-escape-code-in-string',
the escape Org uses inside blocks: as they stood, a heading in the
selection would have become a heading of captures.org, and `#+end_quote'
would have closed the block.  Nil without an active region, or with
one holding only whitespace."
  (when (use-region-p)
    (let ((text (string-trim
                 (buffer-substring-no-properties (region-beginning) (region-end)))))
      (unless (string-empty-p text)
        (require 'org-src)
        (concat "#+begin_quote\n"
                (org-escape-code-in-string text)
                "\n#+end_quote")))))

(defgroup my/capture nil
  "Ideas capture into `my-journal-captures'."
  :tag "Capture"
  :group 'mypks-writing)

(defcustom my/capture-key "i"
  "Key of the Ideas template inside `org-capture-templates'.

What to press after `C-c c' (the generic capture menu) for an idea;
`C-c n c i' fires the template directly whatever it is.  Takes effect at
once.  \"j\" until 2026-11-26, left from an early plan of a journal
capture; \"i\" for ideas since (asked by the owner)."
  :type 'string
  :set (my/settings-apply-on-set #'my/capture--register-template)
  :group 'my/capture)

(defconst my/capture--template
  '("i" "Ideas capture" entry
    (file+headline my-journal-captures "Ideas")
    (function my/capture--template-string)
    :empty-lines 1
    :prepend nil)
  "The Ideas capture template, added and removed by `my/capture-mode'.
Its key, the first element, is replaced by `my/capture-key' when it is
registered (`my/capture--register-template').
Until 2026-10-22 it was set as the whole of `org-capture-templates' at
load, which also dropped any template added before this module.")

(defun my/capture--register-template ()
  "Register the Ideas template under `my/capture-key'.
Only while `my/capture-mode' is on; otherwise the template is removed.
A changed key replaces the template rather than adding a second one,
both being found by their target."
  (if (bound-and-true-p my/capture-mode)
      (my/settings-capture-template
       (cons my/capture-key (cdr my/capture--template)))
    (my/settings-capture-template-remove (nth 3 my/capture--template))))

;; ============================================================
;; DIRECT CAPTURE: C-c n c i fires the template without menu
;; ============================================================


;; ============================================================
;; SOURCE LINES: one format, used in both files
;; ============================================================
;; A capture carries where it came from and when.  Under its own heading
;; that is a property drawer, which Org only recognises directly beneath
;; a heading.  A fragment appended into an existing heading has no
;; heading of its own, so the same information has to be body text, and
;; body text is also what a promoted note receives.  One format serves
;; both:
;;
;;   Source: [[denote:20260715T101500][Przewodnik po bibliografii]] — [2026-08-02 nie 18:10]
;;
;; Both sides of this file read and write it through the three functions
;; below, so the capture side and the promotion side cannot drift apart.
;;
;; CAVEAT worth knowing: a line of ordinary prose that begins with
;; "Source:" will be read as metadata.  Indent it or rephrase it.

(defconst my/capture-source-line-regexp "\\`Source:[ \t]*\\(.+\\)\\'"
  "Match a source line, capturing everything after the label.")

(defun my/capture--source-value (source captured)
  "Combine SOURCE and CAPTURED into the value of a source line.
Either may be nil.  Returns nil when SOURCE is missing, since a
timestamp without an origin says nothing useful."
  (when (and source (not (string-empty-p (string-trim source))))
    (if (and captured (not (string-empty-p (string-trim captured))))
        (format "%s — %s" (string-trim source) (string-trim captured))
      (string-trim source))))

(defun my/capture--source-key (value)
  "Return the identity of source line VALUE for duplicate suppression.

The bracket link when there is one, so that the same origin captured
at two different times counts as one source; otherwise the whole
value.  Returns nil for nil."
  (when value
    (if (string-match "\\[\\[.*?\\]\\]" value)
        (match-string 0 value)
      (string-trim value))))

;; ============================================================
;; FILING A CAPTURE UNDER AN EXISTING HEADING
;; ============================================================
;; A capture often continues a thread that already has a heading in
;; captures.org.  Retyping that heading is how near-duplicates are born:
;; "Do poprawy w moim systemie notowania Emacs" against the same words
;; with one letter different is two headings to Org, and two notes once
;; each is promoted.
;;
;; So the choice is offered at the moment of confirming, when what was
;; written is on screen and it is clear which thread it belongs to.
;; Choosing an existing heading appends the text under it with a source
;; line instead of a drawer -- no second heading, nothing to retype, and
;; nothing for `my/capture-promote-to-note' to mistake for a separate
;; subject.  A capture with a title of its own is a subject of its own,
;; so it becomes a subheading of the heading chosen (since 2026-11-26),
;; with the same source line under its headline.
;;
;; The same prompt names a capture that is starting a new thread, because
;; that is the same decision seen from the other side, and because the
;; template leaves the headline empty: without somewhere to type a title,
;; every new capture arrives unnamed and promotion has no default.
;;
;; HOW IT WORKS, AND WHERE IT IS FRAGILE
;;
;; org-capture decides where an entry goes before the buffer is opened,
;; and nothing in its API changes that decision at the end.  The entry is
;; therefore allowed to file normally and moved afterwards:
;;
;;   `org-capture-prepare-finalize-hook'  ask, while the buffer is still
;;                                        on screen; record the answer
;;   `org-capture-after-finalize-hook'    move the stored entry
;;
;; Two things make that safe rather than clever.  The hook asks nothing
;; when `org-note-abort' is set, so `C-c C-k' stays silent.  And the
;; entry to move is identified twice over: it is the last level-2
;; heading under `Ideas', and its CAPTURED property must equal the one
;; read from the capture buffer a moment earlier.  If those disagree --
;; because the entry was refiled with `C-c C-w', or a template changed,
;; or Org filed it somewhere unexpected -- nothing is moved and the
;; capture is left exactly where Org put it, with a message saying so.
;; Failing visibly and changing nothing is the whole point of the second
;; check.

(defconst my/capture-ideas-heading "Ideas"
  "Top-level heading in `my-journal-captures' that captures are filed under.
Must match the headline named in `org-capture-templates'.")

(defvar my/capture--attach-target nil
  "Where the capture being finalised goes, or nil to leave it alone.
The name of an existing heading, or (new . NAME) for a new one.")

(defvar my/capture--attach-stamp nil
  "CAPTURED value of the entry being finalised, used to identify it.")

(defun my/capture--captures-buffer ()
  "Return a buffer visiting `my-journal-captures', or nil."
  (when (and (boundp 'my-journal-captures)
             (file-exists-p my-journal-captures))
    (find-file-noselect my-journal-captures)))

(defun my/capture--ideas-bounds ()
  "Return (BEG . END) of the `Ideas' subtree in the current buffer, or nil."
  (when-let* ((beg (org-find-exact-headline-in-buffer
                    my/capture-ideas-heading (current-buffer) t)))
    (save-excursion
      (goto-char beg)
      (cons beg (save-excursion (org-end-of-subtree t t) (point))))))

(defun my/capture--own-entry-p (exclude)
  "Non-nil when the heading the last search matched starts at EXCLUDE.
EXCLUDE is the position of the capture being finalised, or nil."
  (and exclude (= (match-beginning 0) exclude)))

(defun my/capture--existing-headings (&optional exclude)
  "Return the non-empty capture headings currently under `Ideas'.

EXCLUDE is the position of the capture being finalised, which Org has
already written into the buffer of captures.org, unsaved: it is not
offered.  Until 2026-11-26 a titled capture was listed among the
headings it could be filed under, and choosing itself put it, as a
subheading, under the heading before it.

Level-2 headings only: a capture is a direct child of `Ideas', and
anything deeper belongs to a capture rather than being one.  Headings
with no text are skipped -- the template leaves the headline empty, so
an unnamed capture is one that was never given a subject and cannot
serve as a destination for another."
  (let (headings)
    (when-let* ((buffer (my/capture--captures-buffer)))
      (with-current-buffer buffer
        (org-with-wide-buffer
         (when-let* ((bounds (my/capture--ideas-bounds)))
           (goto-char (car bounds))
           (while (re-search-forward "^\\*\\* \\(.*\\)$" (cdr bounds) t)
             (let ((title (string-trim (match-string-no-properties 1))))
               (unless (or (string-empty-p title)
                           (my/capture--own-entry-p exclude))
                 (push title headings))))))))
    (nreverse headings)))

(defun my/capture--link-target (value)
  "Return the note the first bracket link in VALUE points to, or nil.
\"denote:20261126T100000\" for \"[[denote:20261126T100000][Title]] — ...\":
the description is left out, since a note renamed since the last
capture keeps its identifier, and so is a search option such as a
heading (\"::#h:...\", since 2026-11-27): two captures from two headings
of one note come from the same note."
  (when (and value (string-match "\\[\\[\\([^]]+?\\)\\(?:::[^]]*\\)?\\]" value))
    (match-string 1 value)))

(defun my/capture--link-annotations (target &optional exclude)
  "Return a hash of capture heading to the note beside it in the prompt.
Only headings under `Ideas' whose subtree already links to TARGET (a
link target such as \"denote:20261126T100000\"): in a SOURCE property or
a \"Source:\" line, the heading's own or a subheading's.  Shown as in the
hub prompt of 333-denote-hubs.el, so that a thread already holding
captures from the same note is seen while choosing, without a question
of its own (decided with the owner 2026-11-26: a note may feed several
threads, so the choice stays free).  EXCLUDE as in
`my/capture--existing-headings': the capture's own link is not a sign
of anything."
  (let ((annotations (make-hash-table :test #'equal))
        (link-re (concat "^\\(?:[ \t]*:SOURCE:[ \t]*\\|Source:[ \t]+\\)\\[\\["
                         (regexp-quote target) "\\]")))
    (when-let* ((buffer (my/capture--captures-buffer)))
      (with-current-buffer buffer
        (org-with-wide-buffer
         (when-let* ((bounds (my/capture--ideas-bounds)))
           (goto-char (car bounds))
           (while (re-search-forward "^\\*\\* \\(.*\\)$" (cdr bounds) t)
             (let* ((own (my/capture--own-entry-p exclude))
                    (title (string-trim (match-string-no-properties 1)))
                    (end (save-excursion (org-end-of-subtree t t) (point)))
                    (count 0))
               (save-excursion
                 (while (re-search-forward link-re end t)
                   (setq count (1+ count))))
               (when (and (> count 0) (not own) (not (string-empty-p title)))
                 (puthash title
                          (propertize
                           (concat "  has a link to this note"
                                   (when (> count 1) (format "  [%d]" count)))
                           'face 'completions-annotations)
                          annotations))))))))
    annotations))

(defun my/capture--find-child (parent title)
  "Return a marker on the first direct subheading of PARENT titled TITLE.
Nil when there is none.  PARENT is a position on a heading.  A
subheading matches when TITLE equals its text as listed at \"File
under\" (everything after the stars) or its bare title (without TODO
keyword, priority or tags).

Direct subheadings only.  Until 2026-11-26 the heading chosen at \"File
under\" was found by name anywhere in the file, so a `*** Foo' standing
before `** Foo' would have received the capture; with titled captures
filed as subheadings, such a `***' became likely."
  (save-excursion
    (goto-char parent)
    (let (found)
      (when (org-goto-first-child)
        (while (and (not found)
                    (progn
                      (when (or (equal title (string-trim
                                              (buffer-substring-no-properties
                                               (progn (skip-chars-forward "*")
                                                      (skip-chars-forward " ")
                                                      (point))
                                               (line-end-position))))
                                (equal title (org-get-heading t t t t)))
                        (setq found (copy-marker (line-beginning-position))))
                      (beginning-of-line)
                      (and (not found) (org-get-next-sibling))))))
      found)))

(defun my/capture--child-titles (heading)
  "Return the titles of the subheadings of capture HEADING, bare.
HEADING is a name offered at \"File under\"; nil when it is not found."
  (when-let* ((buffer (my/capture--captures-buffer)))
    (with-current-buffer buffer
      (org-with-wide-buffer
       (when-let* ((bounds (my/capture--ideas-bounds))
                   (marker (my/capture--find-child (car bounds) heading)))
         (prog1
             (save-excursion
               (goto-char marker)
               (let (titles)
                 (when (org-goto-first-child)
                   (push (org-get-heading t t t t) titles)
                   (while (org-get-next-sibling)
                     (push (org-get-heading t t t t) titles)))
                 (nreverse (delq nil titles))))
           (set-marker marker nil)))))))

(defun my/capture--last-entry-position (bounds)
  "Return the position of the last level-2 heading within BOUNDS, or nil."
  (save-excursion
    (goto-char (car bounds))
    (let (last)
      (while (re-search-forward "^\\*\\* " (cdr bounds) t)
        (setq last (match-beginning 0)))
      last)))

(defvar vertico-preselect)

(defun my/capture--read-destination (headings &optional title annotations)
  "Read where the capture being finalised should go.

Returns one of HEADINGS to file it there, a new heading's name, or an
empty string to leave the capture where org-capture put it.  TITLE, the
capture's own headline when it was given one, is shown in the prompt:
since 2026-11-26 a typed name no longer replaces it but becomes the
heading above it, which the prompt has to say.  ANNOTATIONS, a hash
from `my/capture--link-annotations', is shown beside the headings,
which keep their order in the file.

The prompt behaves like the keyword prompts in 205-notes.el, and for the
same reason: with Vertico's own settings, RET submits the highlighted
candidate rather than what was typed, so a new heading whose name begins
like an existing one could not be entered at all.  Binding
`my/notes-keyword-preselect' here makes RET literal and TAB the way to
step onto an existing heading, which is the behaviour already learnt
from tagging.  The variable is named for keywords because that is where
it was first needed; it governs one behaviour and is deliberately not
duplicated under a second name.

Unlike a keyword prompt this one reads a single value, so no separator
key is installed: a heading may contain a comma."
  (let ((vertico-preselect (if (boundp 'my/notes-keyword-preselect)
                               my/notes-keyword-preselect
                             'prompt)))
    (string-trim
     (minibuffer-with-setup-hook
         (:append (lambda ()
                    (when (fboundp 'my/notes-completion-keys)
                      ;; No separator argument: a heading is a single
                      ;; value and may legitimately contain a comma.
                      (my/notes-completion-keys))))
       (completing-read
        (if (and title (not (string-empty-p title)))
            (format "File «%s» under (TAB for existing, text for a new heading, empty for none): "
                    title)
          "File under (TAB for existing, text for a new heading, empty for none): ")
        (if annotations
            (my/completion-table-annotated headings annotations)
          headings)
        nil nil)))))

(defun my/capture--buffer-captured ()
  "Return the CAPTURED property of the capture entry in this buffer."
  (save-excursion
    (goto-char (point-min))
    (org-entry-get (point) "CAPTURED")))

(defun my/capture--entry-position ()
  "Return where the capture entry of this buffer starts in captures.org.
The capture buffer is an indirect buffer narrowed to the entry, and an
indirect buffer shares its positions with its base buffer."
  (save-excursion
    (goto-char (point-min))
    (skip-chars-forward " \t\n")
    (line-beginning-position)))

(defun my/capture--buffer-title ()
  "Return the headline of the capture entry in this buffer, trimmed."
  (save-excursion
    (goto-char (point-min))
    (string-trim (or (and (org-at-heading-p) (org-get-heading t t t t)) ""))))

(defun my/capture--set-heading (title)
  "Give the capture entry in this buffer the headline TITLE."
  (save-excursion
    (goto-char (point-min))
    (when (org-at-heading-p)
      (org-edit-headline title))))

(defun my/capture--ask-target ()
  "Ask where the capture being finalised should go.
Runs from `org-capture-prepare-finalize-hook'.

The answer and whether the capture's `**' line was given a title
decide the outcome (the move itself is `my/capture--attach-last-entry'):

  answer               untitled capture         titled capture
  existing heading     text into its own text   `*** title' under it, or
                                                its text into the `***'
                                                of that title already there
  new text             `** text'                `** text' > `*** title'
  nothing              `**' untitled            `** title'

Until 2026-11-26 a titled capture filed under an existing heading lost
its heading, the title becoming a paragraph, and a typed answer
replaced the title without a word.

Naming happens here, by editing the capture buffer while it is still
open, rather than after filing: the headline is right there, and Org
writes it out for us.

Stays silent in three cases: an abort, a template other than the Ideas
one, and a refile.  `C-c C-w' already chooses a destination and moves
the entry itself; asking as well would have two mechanisms moving one
entry."
  (setq my/capture--attach-target nil
        my/capture--attach-stamp nil)
  (when (and (not (bound-and-true-p org-note-abort))
             (not (bound-and-true-p org-capture-is-refiling))
             (equal (org-capture-get :key) my/capture-key))
    (let* ((own      (my/capture--entry-position))
           (headings (my/capture--existing-headings own))
           (title    (my/capture--buffer-title))
           ;; The link as kept by the question before this one: none
           ;; when it was dropped, and so no note beside any heading.
           (target   (my/capture--link-target
                      (save-excursion
                        (goto-char (point-min))
                        (org-entry-get (point) "SOURCE"))))
           (answer   (my/capture--read-destination
                      headings title
                      (and target (my/capture--link-annotations target own)))))
      ;; A new name close to an existing heading: that heading offered
      ;; instead (206-similar-names.el, when loaded; since 2026-11-27).
      (when (and (not (string-empty-p answer))
                 (not (member answer headings))
                 (fboundp 'my/similar-names-ask))
        (when-let* ((closest (my/similar-names-ask answer headings "heading")))
          (setq answer closest)))
      ;; A titled capture going under an existing heading: a subheading
      ;; of a close title offered, and if taken the capture's title
      ;; becomes it, so that the text joins that subheading.
      (when (and (member answer headings)
                 (not (string-empty-p title))
                 (fboundp 'my/similar-names-ask))
        (let ((children (my/capture--child-titles answer)))
          (unless (member title children)
            (when-let* ((closest (my/similar-names-ask title children "subheading")))
              (my/capture--set-heading closest)))))
      (cond
       ((member answer headings)
        (setq my/capture--attach-target answer
              my/capture--attach-stamp  (my/capture--buffer-captured)))
       ((string-empty-p answer) nil)
       ((string-empty-p title)
        (my/capture--set-heading answer))
       (t
        (setq my/capture--attach-target (cons 'new answer)
              my/capture--attach-stamp  (my/capture--buffer-captured)))))))

;; ============================================================
;; SOURCE LINK: kept only on request
;; ============================================================
;; The template always writes a SOURCE property, so the origin is
;; visible in the capture buffer while writing.  Whether it is kept is
;; decided at C-c C-c, with "no" as the answer to RET: most captures are
;; thoughts that merely happened to occur while some note was open, and
;; a link to that note is noise in captures.org and, after promotion, in
;; the note.  A capture started from a buffer that visits no file has
;; nothing to link to: since 2026-11-26 it gets no SOURCE at all, and so
;; no question.

(defcustom my/capture-source-link-default nil
  "Non-nil makes RET at the source-link question keep the link.
nil (the default) makes RET, and any key other than y or n, drop it."
  :type 'boolean
  :group 'my/capture)

(defun my/capture--source-real-p (source)
  "Return non-nil when SOURCE links to an actual file or Denote note.
Until 2026-11-26 the template fell back to the literal \"Untitled\"
when the origin buffer visited no file, a link to nowhere; captures
still open from before then can carry one."
  (and source
       (string-match-p "\\[\\[\\(?:denote\\|file\\):" source)))

(defun my/capture--source-description (source)
  "Return the description part of bracket link SOURCE, or SOURCE itself."
  (if (string-match "\\[\\[[^]]+\\]\\[\\([^]]+\\)\\]\\]" source)
      (match-string 1 source)
    source))

(defun my/capture--read-keep-source (source)
  "Ask whether the link SOURCE should be kept; return non-nil for yes.
`read-key' rather than `y-or-n-p': the latter has no default answer,
and the point of the question is that RET skips the link."
  (let* ((default my/capture-source-link-default)
         (key (read-key
               (format "Keep source link to «%s»? %s "
                       (my/capture--source-description source)
                       (if default "(Y/n)" "(y/N)")))))
    (cond
     ((memq key '(?y ?Y)) t)
     ((memq key '(?n ?N)) nil)
     (t default))))

(defun my/capture--ask-source ()
  "Drop the SOURCE property of the capture being finalised unless kept.
Runs from `org-capture-prepare-finalize-hook', before
`my/capture--ask-target', and stays silent in the same three cases:
an abort, a template other than the Ideas one, and a refile.

The question is asked with point where the writer left it.  Until
2026-11-26 it was asked from inside `save-excursion' on the heading, so
the cursor stood there while Emacs waited: it read as an invitation to
type the capture's title, and the first letter typed answered the
question instead (found by the owner's test of 2026-11-26)."
  (when (and (not (bound-and-true-p org-note-abort))
             (not (bound-and-true-p org-capture-is-refiling))
             (equal (org-capture-get :key) my/capture-key))
    (let ((source (save-excursion
                    (goto-char (point-min))
                    (and (org-at-heading-p)
                         (org-entry-get (point) "SOURCE")))))
      (when source
        (if (and (my/capture--source-real-p source)
                 (my/capture--read-keep-source source))
            ;; Kept: a link to a heading that had no CUSTOM_ID is made
            ;; now, not when the capture opened, so that a dropped link
            ;; leaves the source note untouched.
            (let ((linked (my/capture--link-heading source)))
              (unless (equal linked source)
                (save-excursion
                  (goto-char (point-min))
                  (org-entry-put (point) "SOURCE" linked))))
          (save-excursion
            (goto-char (point-min))
            (org-entry-delete (point) "SOURCE")))))))

(defun my/capture--body-end (marker)
  "Return where the text of the heading at MARKER itself ends.
Before its first subheading when it has one, else the end of its
subtree.  A fragment filed under the heading goes here: text after a
subheading belongs to that subheading, which is where it landed until
2026-11-26."
  (save-excursion
    (goto-char marker)
    (min (save-excursion (org-end-of-subtree t t) (point))
         (save-excursion (outline-next-heading) (point)))))

(defun my/capture--subtree-last-source (marker)
  "Return the last source recorded under the heading at MARKER, or nil.

Its own text only, up to `my/capture--body-end', since that is where
the next fragment goes.  The last \"Source:\" line there when there is
one, since that labels the text a fragment would follow; otherwise the
heading's own SOURCE property, which labels its first paragraph."
  (save-excursion
    (goto-char marker)
    (let ((end (my/capture--body-end marker))
          (property (org-entry-get (point) "SOURCE"))
          last)
      (while (re-search-forward "^Source:[ \t]+\\(.+\\)$" end t)
        (setq last (string-trim (match-string-no-properties 1))))
      (or last property))))

(defun my/capture--entry-body ()
  "Return the body of the capture entry at point, drawer removed, trimmed."
  (let* ((element (org-element-at-point))
         (beg     (org-element-property :contents-begin element))
         (end     (org-element-property :contents-end element)))
    (if (and beg end)
        (string-trim (my/--strip-properties-drawer
                      (buffer-substring-no-properties beg end)))
      "")))

(defun my/capture--entry-source (&optional previous-source)
  "Return the source line value of the capture entry at point, or nil.
Nil too when PREVIOUS-SOURCE names the same origin (see
`my/capture--source-key'): the text then continues what is there."
  (let ((raw (org-entry-get (point) "SOURCE")))
    (unless (and raw previous-source
                 (equal (my/capture--source-key raw)
                        (my/capture--source-key previous-source)))
      (my/capture--source-value raw (org-entry-get (point) "CAPTURED")))))

(defun my/capture--fragment-from-entry (&optional previous-source)
  "Return the untitled capture entry at point as a body fragment.
Nil when it has no text: a source line on its own says where nothing
came from.  Point must be on the capture heading.

A source line, when there is one, directly followed by the text, with
no blank line between them (since 2026-11-26; the caller puts one
above the source line instead, so a new origin stands out).

PREVIOUS-SOURCE is the source already labelling the end of the
destination's own text; the same origin gives no source line, and the
text reads as a continuation of what is already there."
  (let ((source (my/capture--entry-source previous-source))
        (body   (my/capture--entry-body)))
    (unless (string-empty-p body)
      (if source
          (concat "Source: " source "\n" body)
        body))))

(defun my/capture--subheading-from-entry (level title)
  "Return the titled capture entry at point as a heading of LEVEL.
TITLE is its headline.  The source line follows the headline, then the
text, with no blank line between them; a heading of its own always
names its origin, since it starts a thread.  Point must be on the
capture heading."
  (let ((source (my/capture--entry-source))
        (body   (my/capture--entry-body)))
    (concat (make-string level ?*) " " title
            (when source (concat "\nSource: " source))
            (unless (string-empty-p body) (concat "\n" body)))))

(defun my/capture--insert-after-last-line (text blank)
  "Insert TEXT on a new line after the last non-blank line before point.
With BLANK, one blank line goes between them -- unless that last line
is a headline or the end of a drawer, that is a heading with no text
under it (asked by the owner 2026-11-26: `** New thread' directly over
`*** Test 2').  The whitespace before point is skipped, so whatever
follows keeps its separation, and a heading directly below gets a blank
line above it; a file left without a final newline gets one."
  (skip-chars-backward " \t\n")
  (end-of-line)
  (let ((after-heading (save-excursion
                         (beginning-of-line)
                         (or (org-at-heading-p)
                             (looking-at-p "[ \t]*:END:[ \t]*$")))))
    (insert (if (and blank (not after-heading)) "\n\n" "\n") text))
  ;; Text now ending right above a heading -- written under a heading
  ;; that had none -- gets the blank line text has above a heading.
  (when (save-excursion (forward-line 1) (org-at-heading-p))
    (insert "\n"))
  (when (eobp) (insert "\n")))

(defun my/capture--attach-last-entry ()
  "Move the entry just filed by org-capture to `my/capture--attach-target'.
Runs from `org-capture-after-finalize-hook'.

The target is the name of an existing heading, or (new . NAME) for a
new heading.  What is moved depends on whether the capture was given a
title on its `**' line (since 2026-11-26):

  untitled, existing heading   its text into that heading's own text,
                               before any subheading
  titled, existing heading     its text into the subheading of that
                               title if the heading has one, else a
                               subheading `*** title', the last one
  titled, new heading          `** NAME' under Ideas holding the
                               subheading `*** title'

Nothing is deleted until the destination has been located and the
replacement text built, so every way this can fail leaves the capture
where org-capture put it."
  (let ((target my/capture--attach-target)
        (stamp  my/capture--attach-stamp)
        (buffer (my/capture--captures-buffer)))
    (setq my/capture--attach-target nil
          my/capture--attach-stamp nil)
    (when (and target buffer)
      (with-current-buffer buffer
        (org-with-wide-buffer
         (let* ((bounds (my/capture--ideas-bounds))
                (entry  (and bounds (my/capture--last-entry-position bounds))))
           (cond
            ((null entry)
             (message "Capture left in place: no entry found under `%s'"
                      my/capture-ideas-heading))
            (t
             (goto-char entry)
             (cond
              ((not (equal (org-entry-get (point) "CAPTURED") stamp))
               (message "Capture left in place: the last entry is not the one just written"))
              (t
               (let* ((title       (string-trim (or (org-get-heading t t t t) "")))
                      (new-name    (and (consp target) (cdr target)))
                      (destination (unless new-name
                                     (my/capture--find-child (car bounds) target)))
                      (level       (if destination
                                       (save-excursion
                                         (goto-char destination)
                                         (1+ (org-outline-level)))
                                     3))
                      ;; A subheading of that title already there takes
                      ;; the text, as a `**' does (asked by the owner
                      ;; 2026-11-26: no second `*** T1').
                      (child       (and destination
                                        (not (string-empty-p title))
                                        (my/capture--find-child destination title)))
                      (into        (if (string-empty-p title) destination child))
                      (text        (if into
                                       (my/capture--fragment-from-entry
                                        (my/capture--subtree-last-source into))
                                     (my/capture--subheading-from-entry level title)))
                      (entry-end   (save-excursion (org-end-of-subtree t t) (point))))
                 (cond
                  ((null text)
                   (delete-region entry entry-end)
                   (save-buffer)
                   (message "Empty capture discarded"))
                  ((and (not new-name) (null destination))
                   (message "Capture left in place: heading \"%s\" disappeared" target))
                  (new-name
                   ;; Where the entry was: the end of Ideas.
                   (delete-region entry entry-end)
                   (goto-char entry)
                   ;; No blank line: the new heading has no text.
                   (insert "** " new-name "\n" text "\n")
                   (unless (eobp) (insert "\n"))
                   (save-buffer)
                   (message "✓ Filed as \"%s\" under the new heading \"%s\"" title new-name))
                  (t
                   ;; DESTINATION is a marker, so it stays valid across
                   ;; the deletion below however the two regions are
                   ;; ordered in the file.
                   (delete-region entry entry-end)
                   (if into
                       (progn
                         ;; The end of the heading's own text: before its
                         ;; first subheading, if it has one.  Directly
                         ;; below the last line, so a list item typed as
                         ;; a capture continues the list it was filed
                         ;; into (C-u C-u C-c C-c renumbers it); a blank
                         ;; line above a source line, so that a new
                         ;; origin stands out.
                         (goto-char (my/capture--body-end into))
                         (my/capture--insert-after-last-line
                          text (string-prefix-p "Source:" text)))
                     ;; A titled capture is a subheading, after the
                     ;; heading's other subheadings.
                     (goto-char destination)
                     (goto-char (save-excursion (org-end-of-subtree t t) (point)))
                     (my/capture--insert-after-last-line text t))
                   (save-buffer)
                   (set-marker destination nil)
                   (when child (set-marker child nil))
                   (if child
                       (message "✓ Filed under \"%s\" › \"%s\"" target title)
                     (message "✓ Filed under \"%s\"" target)))))))))))))))

;; The three hooks of a capture's end are added by `my/capture-mode'
;; (ON AND OFF, at the end): the link question at depth -10, so that by
;; the time a destination is chosen the entry already has, or lacks,
;; its SOURCE.

(defun my/capture-idea ()
  "Directly invoke Ideas capture (`my/capture-key') — no menu shown.
Opens capture buffer to the RIGHT of the current window.
Records SOURCE link to the originating note automatically."
  (interactive)
  ;; Turned off, the template is gone; say so rather than let Org report
  ;; a missing template key (outside review of 2026-11-26, B6).
  (unless my/capture-mode
    (user-error "Ideas capture is off: turn 306-capture on in C-c n , m"))
  (my/capture--ensure-captures-file)
  (my/org-capture-beside my/capture-key))

;; ============================================================
;; HELPERS: Note lookup across silos
;; ============================================================

(defun my/--note-get-title (file)
  "Return #+title from FILE, or nil."
  (with-temp-buffer
    (insert-file-contents file nil 0 4096)
    (goto-char (point-min))
    (when (re-search-forward "^#\\+title:[ \t]+\\(.+\\)$" nil t)
      (string-trim (match-string 1)))))

(defun my/--all-note-silos ()
  "Return the directories of the enabled silos that exist.
From the registry of 000-core.el, or the three historical silos without
it."
  (seq-filter #'file-directory-p
              (if (fboundp 'my/silo-dirs)
                  (my/silo-dirs)
                (delq nil
                      (mapcar (lambda (var)
                                (when (and (boundp var) (symbol-value var))
                                  (expand-file-name (symbol-value var))))
                              '(my-notes-journal my-notes-pks my-notes-docu))))))

(defun my/--find-notes-by-title-global (title)
  "Return a list of .org files whose #+title matches TITLE across all silos.
Comparison is case-insensitive and ignores surrounding whitespace."
  (let ((wanted (downcase (string-trim title)))
        matches)
    (dolist (dir (my/--all-note-silos))
      ;; Dot folders left out: a copy in .snapshots made every note a
      ;; duplicate of itself, and promoting refused.
      (dolist (file (my/notes-files dir "\\.org\\'" t))
        (let ((file-title (my/--note-get-title file)))
          (when (and file-title
                     (string= (downcase (string-trim file-title)) wanted))
            (push file matches)))))
    (nreverse matches)))

(defun my/--note-last-source (file)
  "Return the last source line value found in FILE, or nil."
  (with-temp-buffer
    (insert-file-contents file)
    (goto-char (point-min))
    (let (last-source)
      (while (re-search-forward "^Source:[ \t]+\\(.+\\)$" nil t)
        (setq last-source (string-trim (match-string 1))))
      last-source)))

;; ============================================================
;; HELPERS: Building and inserting the promoted fragment
;; ============================================================

(defun my/--note-fragment (segments &optional last-source)
  "Return the text to insert into a note for SEGMENTS.

SEGMENTS is an ordered list of (SOURCE-VALUE . TEXT) as produced by
`my/capture--split-into-segments'.  A source line is emitted before a
segment only when its origin differs from the one emitted before it,
so a run of material from the same place is labelled once.  LAST-SOURCE
is the value of the last source line already present in the target
note, and takes part in that comparison, which stops a note from
repeating a label it already ends with.

Order is the capture order; nothing is reordered or merged.

A source line is followed directly by its text and preceded by a blank
line, as in captures.org (since 2026-11-26; until then a blank line
stood on both sides)."
  (let ((blocks nil)
        (previous (my/capture--source-key last-source)))
    (dolist (segment segments)
      (let* ((source (car segment))
             ;; Blank lines only at the start: indentation of the
             ;; first line (a nested list item) is kept.
             (text   (string-trim (or (cdr segment) "") "\n+" "[ \t\n]+"))
             (key    (my/capture--source-key source)))
        (unless (string-empty-p (string-trim text))
          (when (and key (not (equal key previous)))
            (setq text (concat (format "Source: %s" source) "\n" text)
                  previous key))
          (push text blocks))))
    (if blocks
        (concat (string-join (nreverse blocks) "\n\n") "\n")
      "")))

(defun my/--append-to-note (file segments)
  "Append SEGMENTS to FILE, suppressing a source label the note already ends with.
Headings that stay at the end of a note (`my/note-closing-headings')
stay below them."
  (let ((fragment (my/--note-fragment segments (my/--note-last-source file))))
    (unless (string-empty-p fragment)
      (with-current-buffer (find-file-noselect file)
        (goto-char (my/note-entry-position))
        (unless (bolp)
          (insert "\n"))
        (unless (looking-back "\n\n" nil)
          (insert "\n"))
        (insert fragment)
        (unless (eobp)
          (insert "\n"))
        (save-buffer)))))

(defun my/--move-note-to-silo (file target-dir)
  "Move FILE to TARGET-DIR and return the new absolute path.
If FILE is visited by a buffer, update that buffer too."
  (let* ((target-dir (file-name-as-directory (expand-file-name target-dir)))
         (old-path   (expand-file-name file))
         (new-path   (expand-file-name (file-name-nondirectory old-path) target-dir))
         (buf        (find-buffer-visiting old-path)))
    (unless (file-equal-p (file-name-directory old-path) target-dir)
      ;; Never over a file: `rename-file' with OK-IF-ALREADY-EXISTS 1
      ;; asked Emacs's general question and then replaced the other note
      ;; for good, no trash (outside audits of 2026-10-24).  Refused
      ;; before anything moves, as 205-notes.el refuses a move.
      (when (file-exists-p new-path)
        (user-error "Not moved: %s exists already in %s"
                    (file-name-nondirectory new-path) target-dir))
      (my/notes-ensure-directory-of new-path)
      (rename-file old-path new-path)
      (when (buffer-live-p buf)
        (with-current-buffer buf
          (set-visited-file-name new-path t t))))
    new-path))

(defun my/--insert-note-body-at-top (segments)
  "Insert SEGMENTS into the current Denote note, after the front matter.
Leaves exactly one blank line between the front matter and the
inserted fragment."
  (save-excursion
    (goto-char (point-min))
    ;; Skip optional blank lines at the very top.
    ;; NOTE: every whitespace-skipping loop below MUST be guarded with
    ;; (not (eobp)).  At end of buffer `looking-at-p' still matches
    ;; \"^[[:space:]]*$\" (an empty line) while `forward-line' can no
    ;; longer move point, so an unguarded loop spins forever.  A fresh
    ;; Denote note contains nothing after the front matter, which is
    ;; exactly the case that used to freeze note creation.
    (while (and (not (eobp)) (looking-at-p "^[[:space:]]*$"))
      (forward-line 1))
    ;; Move across every consecutive front matter line: #+title:,
    ;; #+date:, #+filetags:, #+identifier:, etc.
    (while (and (not (eobp)) (looking-at-p "^#\\+[[:alnum:]_-]+:"))
      (forward-line 1))
    ;; Normalise: delete all blank lines directly after the front
    ;; matter, then insert exactly one separator line ourselves.
    (let ((blank-beg (point)))
      (while (and (not (eobp)) (looking-at-p "^[[:space:]]*$"))
        (forward-line 1))
      (delete-region blank-beg (point)))
    (insert "\n")
    (insert (my/--note-fragment segments))))

;; ============================================================
;; HELPERS: Reading the capture heading
;; ============================================================

(defun my/--strip-properties-drawer (text)
  "Return TEXT with a leading :PROPERTIES: drawer removed and trimmed."
  (with-temp-buffer
    (insert text)
    (goto-char (point-min))
    (when (looking-at-p ":PROPERTIES:")
      (let ((drawer-beg (point)))
        (when (re-search-forward "^:END:[ \t]*\n?" nil t)
          (delete-region drawer-beg (point)))))
    (string-trim (buffer-string))))

(defun my/--capture-promote-target-point ()
  "Return buffer position of heading that should be promoted.
If point is on a subheading, ask whether to use current heading or parent.
Top-level capture headings are used directly."
  (save-excursion
    (org-back-to-heading t)
    (let ((current-point (point))
          (current-level (org-outline-level)))
      (if (<= current-level 2)
          current-point
        (let ((choice
               (completing-read
                "Promote: "
                '("current heading" "parent heading")
                nil t nil nil "parent heading")))
          (cond
           ((string= choice "current heading")
            current-point)
           ((save-excursion
              (org-up-heading-safe)
              (point)))
           (t current-point)))))))

(defun my/capture--in-captures-file-p ()
  "Return non-nil when the current buffer visits `my-journal-captures'.
An indirect buffer counts as the file of its base buffer."
  (let ((file (buffer-file-name (buffer-base-buffer))))
    (and file
         (bound-and-true-p my-journal-captures)
         (file-exists-p my-journal-captures)
         (file-equal-p file my-journal-captures))))

(defun my/capture--promote-guard (pos)
  "Stop the promotion of the heading at POS unless it is one capture.

In the captures file a top-level heading is not a capture but the
container of captures (`Ideas').  Promoting it carried every capture
into one note and deleted them all from the file, point on `* Ideas'
or on the blank lines below it being enough (found 2026-11-26).  It is
refused, before any question.

Outside the captures file the command keeps working, since a heading
of any note can become a note of its own; but it deletes the heading
there, which nothing announced, so it asks first."
  (let ((title (save-excursion
                 (goto-char pos)
                 (or (org-get-heading t t t t) ""))))
    (if (my/capture--in-captures-file-p)
        (when (= (save-excursion (goto-char pos) (org-outline-level)) 1)
          (user-error "Not promoted: \"%s\" holds the captures; put point in one of them"
                      title))
      (unless (y-or-n-p
               (format "Not the captures file: turn \"%s\" into a note and delete it here? "
                       title))
        (user-error "Not promoted")))))

(defun my/capture--split-into-segments (body heading-source heading-captured)
  "Split BODY into an ordered list of (SOURCE-VALUE . TEXT).

A capture heading can hold material from several origins: the entry it
was created with, plus every fragment later filed under it, each
introduced by its own source line.  This turns that back into ordered
pairs.

The heading's own SOURCE and CAPTURED properties describe the text
before the first source line in BODY, which is what an entry captured
the old way consists of entirely.  Nothing therefore needs migrating:
an entry with no source lines in its body comes back as one segment."
  (let ((segments nil)
        (current (my/capture--source-value heading-source heading-captured))
        (chunk nil))
    (dolist (line (split-string (or body "") "\n"))
      (if (string-match my/capture-source-line-regexp line)
          (progn
            (push (cons current (string-join (nreverse chunk) "\n")) segments)
            (setq chunk nil
                  current (string-trim (match-string 1 line))))
        (push line chunk)))
    (push (cons current (string-join (nreverse chunk) "\n")) segments)
    (seq-remove (lambda (segment)
                  (string-empty-p (string-trim (or (cdr segment) ""))))
                (nreverse segments))))

(defun my/--capture-heading-data-at (pos)
  "Return plist with heading data for subtree at POS.
Result contains :title :segments :beg :end.
:segments is the ordered (SOURCE-VALUE . TEXT) list described in
`my/capture--split-into-segments'.
:beg and :end are markers so later buffer edits cannot invalidate them."
  (save-excursion
    (goto-char pos)
    (org-back-to-heading t)
    (let* ((title (org-get-heading t t t t))
           (source (org-entry-get (point) "SOURCE"))
           (captured (org-entry-get (point) "CAPTURED"))
           (beg (copy-marker (point)))
           (end (copy-marker
                 (save-excursion
                   (org-end-of-subtree t)
                   (forward-line 1)
                   (point))))
           (element (org-element-at-point))
           (contents-begin (org-element-property :contents-begin element))
           (contents-end   (org-element-property :contents-end element))
           (body
            (if (and contents-begin contents-end)
                (my/--strip-properties-drawer
                 (buffer-substring-no-properties contents-begin contents-end))
              "")))
      (list :title title
            :segments (my/capture--split-into-segments body source captured)
            :beg beg
            :end end))))

;; ============================================================
;; PROMOTE CAPTURE HEADING TO DENOTE NOTE (create or append)
;; ============================================================

(defun my/--capture-remove-heading (buffer beg end)
  "Delete region BEG..END (markers) in BUFFER and save it."
  (with-current-buffer buffer
    (delete-region beg end)
    (save-buffer))
  ;; Detach markers so they no longer slow down buffer editing.
  (set-marker beg nil)
  (set-marker end nil))

(defun my/capture-promote-to-note ()
  "Promote capture heading to a Denote note.

Behavior:
- In the captures file, refuse a top-level heading: it holds the
  captures and is not one.  Outside it, ask before going on, since the
  heading is deleted there (`my/capture--promote-guard').
- Ask for title, tags, and preferred silo.
- Search all silos for an existing note with the same #+title.
- If none exists, create a new note in the chosen silo.
- If exactly one exists in the same silo, append to it.
- If exactly one exists in another silo, ask whether to move it to the
  chosen silo before appending.
- If multiple notes with the same title exist, abort with a warning.

Only the capture body is copied; the PROPERTIES drawer is stripped.

A capture heading may hold material from several origins, gathered
there by `C-c C-c' over successive captures.  Each is carried across
with its own source line, in capture order, and a source line is
emitted only when the origin changes -- including against the line the
target note already ends with, so a note is never given a label it just
had."
  (interactive)
  (unless (eq major-mode 'org-mode)
    (user-error "Not in org-mode"))
  (save-excursion
    (condition-case nil
        (org-back-to-heading t)
      (error (user-error "Not inside an org heading"))))
  (let* ((target-pos    (my/--capture-promote-target-point))
         (_             (my/capture--promote-guard target-pos))
         (target-data   (my/--capture-heading-data-at target-pos))
         (heading-title (plist-get target-data :title))
         (title         (read-string "Note title: " heading-title))
         (keywords      (my/notes-read-keywords))
         ;; The prompt of a new note (205-notes.el): every enabled silo
         ;; of `my/silos', the notes silo first.  Until 2026-11-26 the
         ;; three historical silos, by one key each, whatever silos
         ;; were set up (outside review of 2026-11-26, B7).
         (target-dir    (my/notes-read-silo-dir "Save in: "))
         (silo          (file-name-nondirectory
                         (directory-file-name target-dir)))
         (segments      (plist-get target-data :segments))
         (captures-buf  (current-buffer))
         (heading-beg   (plist-get target-data :beg))
         (heading-end   (plist-get target-data :end))
         ;; The same title anywhere first; otherwise a close one,
         ;; offered by 206-similar-names.el when loaded (since
         ;; 2026-11-27): y appends there as to a note of the same title.
         (matches       (or (my/--find-notes-by-title-global title)
                            (when-let* ((close (and (fboundp 'my/similar-names-ask-note)
                                                    (my/similar-names-ask-note
                                                     title "Append to it instead?"))))
                              (list close)))))
    (cond
     ((> (length matches) 1)
      (user-error
       "Found %d notes with title \"%s\". Resolve duplicates first."
       (length matches) title))

     ((= (length matches) 1)
      (let* ((existing-file (car matches))
             (existing-dir  (file-name-directory existing-file))
             (same-silo
              (file-equal-p
               (file-name-as-directory (expand-file-name existing-dir))
               (file-name-as-directory (expand-file-name target-dir))))
             (final-file
              (if same-silo
                  existing-file
                (if (y-or-n-p
                     (format
                      "Note exists in %s, not %s. Move it to %s and append? "
                      (abbreviate-file-name existing-dir)
                      silo
                      silo))
                    (my/--move-note-to-silo existing-file target-dir)
                  existing-file))))
        (my/--append-to-note final-file segments)
        (my/--capture-remove-heading captures-buf heading-beg heading-end)
        (message "✓ Appended to existing note: \"%s\"" title)))

     (t
      ;; `denote-directory' is a defcustom (special variable), so a
      ;; dynamic let-binding redirects note creation into the silo.
      ;; The new note is the file `denote' returns.  Until 2026-12-12
      ;; this read `denote-last-path', which only `denote-org-capture'
      ;; sets: after a note made that way, the body went into that older
      ;; note if it was still open; otherwise into the current buffer,
      ;; right only because `denote' leaves the new note current.
      (let ((file (let ((denote-directory target-dir))
                    (denote title keywords))))
        (with-current-buffer (or (and (stringp file) (find-buffer-visiting file))
                                 (current-buffer))
          (my/--insert-note-body-at-top segments)
          (save-buffer)))
      (my/--capture-remove-heading captures-buf heading-beg heading-end)
      (message "✓ Note created: \"%s\" → %s/" title silo)))))

;; ============================================================
;; ON AND OFF
;; ============================================================
;; `my/capture-mode' is this module's switch (module contract, rule 12;
;; since 2026-10-22 -- asked after turning the module off left its
;; templates until a restart).  On: the Ideas template, C-c c, the
;; Capture column of the Create menu (C-c n c), the right-hand window and
;; the questions at C-c C-c, and the captures file when the journal
;; folder exists.  Off: none of them; the commands remain for M-x and
;; the captures file stays as it is.  Customize saves the position in
;; this machine's settings (M-x customize-option RET my/capture-mode).
;;
;; The Capture column is inserted before the Quit column, coordinate
;; (0 1): the Create column is (0 0).  This module loads before
;; 212-transient.el, hence the wait for it.

(defconst my/capture--menu-entries
  '((insert my/notes-create-menu (0 1)
            ["Capture"
             ("i" "Ideas capture"   my/capture-idea)
             ("c" "Capture menu"    org-capture)
             ("m" "Promote to note" my/capture-promote-to-note)]))
  "Menu entries of this module, for `my/transient-entries'.")

(defconst my/capture--keys
  '(("C-c c" . org-capture))
  "Global keys of this module, for `my/module-keys'.")

(define-minor-mode my/capture-mode
  "Org capture as a module, switched on and off.
On: the Ideas template, C-c c, the Capture column of C-c n c, the
capture window to the right and the questions when a capture is
finished.  Off: none of them; the commands remain for M-x.  Customize
saves the position in this machine's settings."
  :global t
  :init-value t
  :group 'my/capture
  (if my/capture-mode
      (progn
        (my/capture--ensure-captures-file t)
        (my/capture--register-template)
        (add-hook 'org-capture-mode-hook #'my/capture--show-right)
        (add-hook 'org-capture-prepare-finalize-hook #'my/capture--ask-target)
        (add-hook 'org-capture-prepare-finalize-hook #'my/capture--ask-source -10)
        (add-hook 'org-capture-after-finalize-hook #'my/capture--attach-last-entry))
    (my/capture--register-template)
    (remove-hook 'org-capture-mode-hook #'my/capture--show-right)
    (remove-hook 'org-capture-prepare-finalize-hook #'my/capture--ask-target)
    (remove-hook 'org-capture-prepare-finalize-hook #'my/capture--ask-source)
    (remove-hook 'org-capture-after-finalize-hook #'my/capture--attach-last-entry))
  (my/module-keys my/capture-mode my/capture--keys)
  (with-eval-after-load '212-transient
    (when (fboundp 'my/transient-entries)
      (my/transient-entries my/capture-mode my/capture--menu-entries))))

(my/capture-mode (if my/capture-mode 1 -1))

(provide '306-capture)
;;; 306-capture.el ends here
