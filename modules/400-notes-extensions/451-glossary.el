;;; 451-glossary.el --- Glossary of terms, looked up without leaving the text -*- lexical-binding: t; -*-

;; MyPKS-Requires:
;; MyPKS-Optional: yes
;; MyPKS-Switch: my/glossary-mode
;; Docs: ~/.emacs.d/function_helper.org::#glossary

;;; Commentary:
;; A glossary of terms -- philosophy, economics, sociology -- kept in
;; one Org note, looked up from any buffer without leaving the text
;; being written.
;;
;;   C-c i       look up a term (also C-c n f p)
;;
;; WHAT THE GLOSSARY IS.  An ordinary Denote note in the documentation
;; silo, recognised by the Denote keyword `my/glossary-keyword'
;; ("slownik"), not by a path stored anywhere: the title can change and
;; the module still finds it, and several notes with the keyword are
;; read together (a glossary split by discipline needs no change here).
;; The same rule as card decks in 443-drill.el and hub membership in
;; 333-denote-hubs.el: what can be derived from file names is not
;; stored.
;;
;; ONE TERM, ONE TOP-LEVEL HEADING:
;;
;;   * Alienacja                                  :filozofia:socjologia:
;;   :PROPERTIES:
;;   :ALIASES:  wyobcowanie; Entfremdung; alienation
;;   :END:
;;   Working definition in one's own words.
;;
;;   ** u Marksa
;;   [cite:@key] ...
;;
;; Tags are disciplines, ALIASES (separated by semicolons, so that a
;; synonym of several words stays one) are synonyms and names in other
;; languages, the first paragraph is the definition, subheadings are the
;; senses of different authors.  The module reads nothing but this
;; structure: level-1 headings, the ALIASES property, the keyword.  No
;; label text is ever matched, so the labels below can be changed to any
;; language without breaking an existing glossary.
;;
;; CONCEPT NOTES TOO.  419-philosophy-notes.el makes concept notes in
;; the pks silo (keyword "pojęcie"), one concept per note.  The lookup
;; offers them beside the glossary's terms, in a group of their own, so
;; a concept is found wherever it was written down.  The glossary is a
;; quick reference (what others mean by the term); a concept note is
;; one's own thinking about it.  `my/glossary-concept-keywords' empty
;; leaves the notes out.
;;
;; FINDING A TERM WHOSE NAME IS NOT KNOWN EXACTLY.  The candidates are
;; read with plain `completing-read', so whatever completion style is
;; set applies (Orderless here: parts in any order).  Each candidate is
;; the term with its aliases, "Alienacja (wyobcowanie, Entfremdung)",
;; so a synonym finds it; its annotation is the tags and the first
;; sentence of the definition, which Orderless searches with `&'
;; (`&praca').  Groups (`group-function' of the completion metadata,
;; shown by Vertico and by the default completion buffer) say which
;; candidates come from the glossary and which from notes.
;;
;; The word at point is the starting input, shortened by
;; `my/glossary-trim-letters' letters when it is long enough: Polish
;; inflects, and "alienacji" under the cursor must still find
;; "Alienacja".  A word, or a selected text, that is exactly a term or
;; an alias of one entry opens it at once, with no prompt.
;;
;; SHOWING A TERM.  In a side window on the right, as an indirect buffer
;; narrowed to the one entry (a concept note: the whole note), read
;; only.  An indirect buffer shares the text of the note but not its
;; narrowing, point or folding, so the note itself is untouched if it is
;; open elsewhere.  The header line names the source: "Słownik --
;; Alienacja" or "Notatka (pks) -- Alienacja".  In that window q closes
;; it and e makes it editable; an edit is an edit of the note, saved
;; with C-x C-s (an indirect buffer saves through its base buffer).
;;
;; Adding a term that is not there comes in a later version: for now
;; the lookup says it is missing.

;;; Code:

(require 'org)
(require 'seq)
(require 'subr-x)

(declare-function denote-directory-files "denote"
                  (&optional files-matching-regexp omit-current text-only
                             exclude-regexp has-identifier))
(declare-function denote-extract-keywords-from-path "denote" (path))
(declare-function denote-retrieve-filename-title "denote" (file))
(declare-function denote-retrieve-title-or-filename "denote" (file type))
(declare-function denote-filetype-heuristics "denote" (file))
(declare-function org-fold-show-subtree "org-fold" ())

;; ============================================================
;; OPTIONS
;; ============================================================

(defgroup my/glossary nil
  "Glossary of terms, looked up without leaving the text."
  :tag "Glossary"
  :group 'mypks-notes)

(defcustom my/glossary-keyword "slownik"
  "Denote keyword that marks a note as the glossary.
Matched against the keywords of the file name.  Every Org note that
carries it is read; the documentation silo is where a new one is made.

Changing it does not rename anything: a glossary carrying the old
keyword is no longer found until its keywords are changed too
\(C-c n d k on the glossary note)."
  :type 'string
  :group 'my/glossary)

(defcustom my/glossary-concept-keywords '("pojęcie" "pojecie")
  "Denote keywords of concept notes offered beside the glossary's terms.
A note carrying any of them appears in its own group of the lookup.
419-philosophy-notes.el gives its concept notes \"pojęcie\"; the form
without the Polish letter is listed for notes renamed by hand.  An
empty list leaves notes out: the lookup shows the glossary only."
  :type '(repeat string)
  :group 'my/glossary)

(defcustom my/glossary-window-width 0.4
  "Width of the side window showing a term.
A number below 1 is a fraction of the frame's width, 1 or more a
number of columns."
  :type 'number
  :group 'my/glossary)

(defcustom my/glossary-select-window t
  "Non-nil: the side window is selected when a term is shown.
Selected, it scrolls with SPC and closes with q, point returning to
the text.  Nil: point stays in the text, and the window is closed
with \\[my/glossary-close] or with C-x 0 in it."
  :type 'boolean
  :group 'my/glossary)

(defcustom my/glossary-trim-letters 2
  "Letters dropped from the end of the word at point before a lookup.
Polish inflects: \"alienacji\" under the cursor does not contain
\"alienacja\", but its first letters do.  Applied to words of at least
this many letters plus three; 0 keeps the word whole.  A selected text
is never shortened."
  :type 'natnum
  :group 'my/glossary)

(defcustom my/glossary-label-glossary "Słownik"
  "Label of the glossary: its group in the lookup, its window's header."
  :type 'string
  :group 'my/glossary)

(defcustom my/glossary-label-notes "Notatki pojęć"
  "Label of the group of concept notes in the lookup."
  :type 'string
  :group 'my/glossary)

(defcustom my/glossary-label-note "Notatka"
  "Label of one concept note in its window's header.
Followed by the note's silo in parentheses: \"Notatka (pks)\"."
  :type 'string
  :group 'my/glossary)

;; ============================================================
;; READING THE GLOSSARY AND THE CONCEPT NOTES
;; ============================================================
;; An entry is a plist:
;;   :source   `glossary' or `note'
;;   :title    the term
;;   :aliases  list of strings
;;   :tags     list of strings (glossary only)
;;   :snippet  first sentence of the definition, or nil
;;   :file     the note
;;   :pos      position of the heading (glossary), nil (note)

(defun my/glossary--note-files ()
  "Return the text notes under `denote-directory', or nil without Denote."
  (when (and (require 'denote nil t)
             (fboundp 'denote-directory-files))
    (denote-directory-files nil nil :text-only)))

(defun my/glossary--files-with (keywords files)
  "Return those of FILES whose file name carries one of KEYWORDS."
  (when keywords
    (seq-filter (lambda (file)
                  (seq-intersection keywords
                                    (denote-extract-keywords-from-path file)))
                files)))

(defun my/glossary-files (&optional files)
  "Return the Org notes carrying `my/glossary-keyword'.
FILES, when given, is the list of notes to choose from; otherwise
every note under `denote-directory'."
  (seq-filter (lambda (file) (string-suffix-p ".org" file))
              (my/glossary--files-with (list my/glossary-keyword)
                                       (or files (my/glossary--note-files)))))

(defun my/glossary-split-aliases (value)
  "Return the aliases in VALUE, an ALIASES property, as a list.
Separated by semicolons; blanks around each are dropped, empty ones
too.  Nil for a nil VALUE."
  (when value
    (seq-remove #'string-empty-p
                (mapcar #'string-trim (split-string value ";")))))

(defun my/glossary--first-sentence (text)
  "Return the first sentence of TEXT on one line, or nil when it is empty.
At most 80 characters, cut with an ellipsis."
  (let* ((flat (string-trim (replace-regexp-in-string "[ \t\n]+" " " text)))
         (sentence (if (string-match "\\`\\(.+?[.!?]\\)\\(?: \\|\\'\\)" flat)
                       (match-string 1 flat)
                     flat)))
    (unless (string-empty-p sentence)
      (truncate-string-to-width sentence 80 nil nil "…"))))

(defun my/glossary--entry-definition ()
  "Return the text of the entry at point before its first subheading.
Point is on a heading; the property drawer and planning lines are
skipped.  Links are shown by their description."
  (save-excursion
    (let ((end (save-excursion (outline-next-heading) (point))))
      (org-end-of-meta-data t)
      (if (< (point) end)
          (org-link-display-format
           (buffer-substring-no-properties (point) end))
        ""))))

(defun my/glossary--buffer-entries (file)
  "Return the entries of the glossary FILE, in the order of the file.
Read from the buffer visiting FILE, opened when needed, so that unsaved
changes are included."
  (with-current-buffer (find-file-noselect file)
    (org-with-wide-buffer
     (goto-char (point-min))
     (let (entries)
       (while (re-search-forward "^\\* " nil t)
         (beginning-of-line)
         (push (list :source 'glossary
                     :title (org-link-display-format
                             (org-get-heading t t t t))
                     :aliases (my/glossary-split-aliases
                               (org-entry-get (point) "ALIASES"))
                     :tags (org-get-tags (point) t)
                     :snippet (my/glossary--first-sentence
                               (my/glossary--entry-definition))
                     :file file
                     :pos (point))
               entries)
         (end-of-line))
       (nreverse entries)))))

(defun my/glossary--note-snippet (file)
  "Return the first sentence of the text of the note FILE, or nil.
The front matter (#+ lines, a YAML block), headings, property drawers
and comments are skipped; the first line of prose is what is left.
The note is read from disk, not visited."
  (with-temp-buffer
    (insert-file-contents file)
    (goto-char (point-min))
    (when (looking-at "---[ \t]*$")       ; YAML front matter
      (forward-line 1)
      (when (re-search-forward "^---[ \t]*$" nil 'move)
        (forward-line 1)))
    (let (found)
      (while (and (not found) (not (eobp)))
        (let ((line (string-trim (buffer-substring-no-properties
                                  (line-beginning-position)
                                  (line-end-position)))))
          (cond
           ((string-match-p "\\`:PROPERTIES:" line)
            (re-search-forward "^[ \t]*:END:" nil 'move))
           ((or (string-empty-p line)
                (string-match-p "\\`\\(?:#\\|\\*+ \\|:\\)" line)))
           (t (setq found line))))
        (forward-line 1))
      (when found
        (my/glossary--first-sentence (org-link-display-format found))))))

(defun my/glossary--note-title (file)
  "Return the title of the note FILE as written in its front matter.
The file name holds it lower-cased and hyphenated (\"reifikacja\"), so
the front matter is read first, through Denote; the file name's title
is the fallback, then the file's base name."
  (or (and (fboundp 'denote-retrieve-title-or-filename)
           (fboundp 'denote-filetype-heuristics)
           (ignore-errors
             (let ((title (denote-retrieve-title-or-filename
                           file (denote-filetype-heuristics file))))
               (and (stringp title) (not (string-empty-p title)) title))))
      (denote-retrieve-filename-title file)
      (file-name-base file)))

(defun my/glossary--note-entries (files)
  "Return the entries of the concept notes among FILES, sorted by title."
  (sort (mapcar (lambda (file)
                  (list :source 'note
                        :title (my/glossary--note-title file)
                        :aliases nil
                        :tags nil
                        :snippet (my/glossary--note-snippet file)
                        :file file
                        :pos nil))
                (my/glossary--files-with my/glossary-concept-keywords files))
        (lambda (a b) (string-collate-lessp (plist-get a :title)
                                            (plist-get b :title)
                                            nil t))))

(defun my/glossary-entries ()
  "Return every entry: the glossary's terms, then the concept notes.
The terms are sorted by title across all glossary files."
  (let* ((files (my/glossary--note-files))
         (terms (sort (mapcan #'my/glossary--buffer-entries
                              (my/glossary-files files))
                      (lambda (a b) (string-collate-lessp (plist-get a :title)
                                                          (plist-get b :title)
                                                          nil t)))))
    (append terms (my/glossary--note-entries files))))

;; ============================================================
;; CANDIDATES
;; ============================================================

(defun my/glossary--display (entry)
  "Return the candidate text of ENTRY: the title, its aliases in parentheses."
  (let ((aliases (plist-get entry :aliases)))
    (if aliases
        (format "%s (%s)" (plist-get entry :title) (string-join aliases ", "))
      (plist-get entry :title))))

(defun my/glossary--group-label (entry)
  "Return the label of the group ENTRY belongs to."
  (if (eq (plist-get entry :source) 'glossary)
      my/glossary-label-glossary
    my/glossary-label-notes))

(defun my/glossary-candidates (entries)
  "Return a hash table from candidate text to entry, for ENTRIES.
Two entries of the same text -- a term of the glossary and a concept
note of the same name, say -- would be one candidate to
`completing-read'; the later one gets its group's label appended, and
a number after that if it is still taken."
  (let ((table (make-hash-table :test #'equal :size (length entries))))
    (dolist (entry entries table)
      (let* ((base (my/glossary--display entry))
             (text base)
             (n 1))
        (when (gethash text table)
          (setq text (format "%s — %s" base (my/glossary--group-label entry))))
        (while (gethash text table)
          (setq n (1+ n)
                text (format "%s — %s %d" base (my/glossary--group-label entry) n)))
        (puthash text entry table)))))

(defun my/glossary--annotation (table)
  "Return an annotation function for the candidates of TABLE.
The tags, then the first sentence of the definition."
  (lambda (candidate)
    (when-let* ((entry (gethash candidate table)))
      (let ((tags (plist-get entry :tags))
            (snippet (plist-get entry :snippet)))
        (when (or tags snippet)
          (concat "  "
                  (when tags
                    (propertize (concat ":" (string-join tags ":") ": ")
                                'face 'org-tag))
                  (when snippet
                    (propertize snippet 'face 'completions-annotations))))))))

(defun my/glossary--completion-table (table candidates)
  "Return a completion table of CANDIDATES (in order), grouped by TABLE."
  (lambda (string predicate action)
    (if (eq action 'metadata)
        `(metadata
          (category . my-glossary)
          (annotation-function . ,(my/glossary--annotation table))
          (group-function
           . ,(lambda (candidate transform)
                (if transform
                    candidate
                  (when-let* ((entry (gethash candidate table)))
                    (my/glossary--group-label entry)))))
          (display-sort-function . identity)
          (cycle-sort-function . identity))
      (complete-with-action action candidates string predicate))))

(defun my/glossary-find-exact (text entries)
  "Return the entry of ENTRIES whose title or an alias is TEXT, or nil.
Case is ignored.  Nil too when two entries match: the choice is then
left to the prompt."
  (let* ((key (downcase (string-trim text)))
         (found (seq-filter
                 (lambda (entry)
                   (member key (mapcar #'downcase
                                       (cons (plist-get entry :title)
                                             (plist-get entry :aliases)))))
                 entries)))
    (when (= (length found) 1)
      (car found))))

;; ============================================================
;; THE WORD TO LOOK UP
;; ============================================================

(defun my/glossary-trim-word (word)
  "Return WORD without `my/glossary-trim-letters' letters at its end.
Only when WORD has at least that many letters plus three; otherwise
WORD unchanged."
  (if (and (> my/glossary-trim-letters 0)
           (>= (length word) (+ my/glossary-trim-letters 3)))
      (substring word 0 (- (length word) my/glossary-trim-letters))
    word))

(defun my/glossary--text-at-point ()
  "Return (TEXT . SELECTED) for the lookup, or nil.
TEXT is the selected text when there is one, SELECTED then non-nil;
otherwise the word at point, SELECTED nil."
  (cond
   ((use-region-p)
    (let ((text (string-trim (buffer-substring-no-properties
                              (region-beginning) (region-end)))))
      (unless (string-empty-p text)
        (cons (replace-regexp-in-string "[ \t\n]+" " " text) t))))
   ((thing-at-point 'word t)
    (cons (thing-at-point 'word t) nil))))

;; ============================================================
;; SHOWING AN ENTRY
;; ============================================================

(defconst my/glossary--buffer-name "*Glossary*"
  "Name of the buffer showing an entry.")

(defvar my/glossary-view-mode-map
  (let ((map (make-sparse-keymap)))
    (define-key map (kbd "q") #'my/glossary-close)
    (define-key map (kbd "e") #'my/glossary-edit)
    map)
  "Keys of the window showing a glossary entry.")

(define-minor-mode my/glossary-view-mode
  "Read-only view of a glossary entry: q closes it, e makes it editable.
Turned on by `my/glossary-show' in the buffer it makes."
  :lighter " Gloss"
  :keymap my/glossary-view-mode-map
  (setq buffer-read-only my/glossary-view-mode))

(defun my/glossary--header (entry)
  "Return the header line naming the source of ENTRY and its title."
  (let ((source
         (if (eq (plist-get entry :source) 'glossary)
             my/glossary-label-glossary
           (let ((silo (and (fboundp 'my/silo-of)
                            (fboundp 'my/silo-folder-name)
                            (my/silo-of (plist-get entry :file)))))
             (if-let* ((folder (and silo (my/silo-folder-name silo))))
                 (format "%s (%s)" my/glossary-label-note folder)
               my/glossary-label-note)))))
    (concat " " (propertize (format "%s — %s" source (plist-get entry :title))
                            'face 'bold))))

(defun my/glossary--set-header (entry hint)
  "Show ENTRY's source and title in the header line, then HINT.
A `%' is doubled: the header line is a mode-line construct, where a
single one starts a %-construct (a term \"80% rule\" would lose text)."
  (setq header-line-format
        (string-replace "%" "%%"
                        (concat (my/glossary--header entry)
                                (propertize (concat "   " hint) 'face 'shadow)))))

(defvar-local my/glossary--entry nil
  "The entry shown in this buffer.")

(defun my/glossary--fill-buffer (entry)
  "Make the buffer showing ENTRY and return it.
An indirect buffer of ENTRY's note, cloned so it keeps the note's
mode, narrowed to the entry's subtree and unfolded; a concept note is
shown whole.  A buffer of an earlier entry is killed first."
  (when-let* ((old (get-buffer my/glossary--buffer-name)))
    (kill-buffer old))
  (let* ((base (find-file-noselect (plist-get entry :file)))
         (buffer (make-indirect-buffer base my/glossary--buffer-name t)))
    (with-current-buffer buffer
      (widen)
      (when-let* ((pos (plist-get entry :pos)))
        (goto-char pos)
        (when (derived-mode-p 'org-mode)
          (org-narrow-to-subtree)
          (if (fboundp 'org-fold-show-subtree)
              (org-fold-show-subtree)
            (with-no-warnings (org-show-subtree)))))
      (goto-char (point-min))
      (setq my/glossary--entry entry)
      (my/glossary--set-header entry "q close · e edit")
      (my/glossary-view-mode 1))
    buffer))

(defun my/glossary-show (entry)
  "Show ENTRY in a side window on the right.
The window is selected when `my/glossary-select-window' is non-nil."
  (let* ((buffer (my/glossary--fill-buffer entry))
         (window (display-buffer-in-side-window
                  buffer
                  `((side . right)
                    (slot . 0)
                    (window-width . ,my/glossary-window-width)
                    (preserve-size . (t . nil))
                    (window-parameters . ((no-delete-other-windows . t)))))))
    (when (and window my/glossary-select-window)
      (select-window window))
    window))

(defun my/glossary-close ()
  "Close the window showing a glossary entry, and its buffer.
Point returns to the window that was selected before."
  (interactive)
  (when-let* ((buffer (get-buffer my/glossary--buffer-name)))
    (dolist (window (get-buffer-window-list buffer nil t))
      (when (window-live-p window)
        (ignore-errors (delete-window window))))
    (kill-buffer buffer)))

(defun my/glossary-edit ()
  "Make the shown entry editable; C-x C-s saves it into its note."
  (interactive)
  (my/glossary-view-mode -1)
  (when my/glossary--entry
    (my/glossary--set-header my/glossary--entry
                             "editing · C-x C-s save · C-x 0 close")))

;; ============================================================
;; THE COMMAND
;; ============================================================

(defvar my/glossary-history nil
  "Terms looked up before, for the prompt's history.")

(defun my/glossary--read (entries initial)
  "Read a term among ENTRIES, starting from INITIAL.
Return the entry chosen, or the text typed when it is none."
  (let* ((table (my/glossary-candidates entries))
         (candidates (let (list)
                       (maphash (lambda (text _) (push text list)) table)
                       (nreverse list)))
         (completion-ignore-case t)
         (answer (completing-read "Term: "
                                  (my/glossary--completion-table table candidates)
                                  nil nil initial 'my/glossary-history)))
    (or (gethash answer table)
        (my/glossary-find-exact answer entries)
        (string-trim answer))))

(defun my/glossary--not-found (text)
  "Say that TEXT is not in the glossary."
  (unless (string-empty-p text)
    (message "Not in the glossary: %s" text)))

(defun my/glossary-lookup ()
  "Look up a term in the glossary and the concept notes, shown on the right.
Starts from the selected text or the word at point (shortened by
`my/glossary-trim-letters' letters); when it is exactly a term or an
alias of one entry, that entry is shown with no prompt.  The candidates
are grouped by source: the glossary, the concept notes."
  (interactive)
  (let ((entries (my/glossary-entries)))
    (unless entries
      (user-error "No glossary yet: no note carries the keyword `%s'"
                  my/glossary-keyword))
    (let* ((at-point (my/glossary--text-at-point))
           (exact (and at-point (my/glossary-find-exact (car at-point) entries)))
           (choice (or exact
                       (my/glossary--read
                        entries
                        (when at-point
                          (if (cdr at-point)
                              (car at-point)
                            (my/glossary-trim-word (car at-point))))))))
      (if (stringp choice)
          (my/glossary--not-found choice)
        (deactivate-mark)
        (my/glossary-show choice)))))

;; ============================================================
;; ON AND OFF
;; ============================================================
;; `my/glossary-mode' is this module's switch (module contract, rule
;; 12).  On: C-c i and the Find menu's p.  Off: neither, and an entry
;; still shown is closed; the commands remain for M-x and the glossary
;; note stays as it is.  The entry is appended after b of the Find
;; column, a key of 212-transient.el itself, so it does not depend on
;; another optional module.

(defconst my/glossary--menu-entries
  '((append my/notes-find-menu "b" ("p" "Glossary" my/glossary-lookup)))
  "Menu entries of this module, for `my/transient-entries'.")

(defconst my/glossary--keys
  '(("C-c i" . my/glossary-lookup))
  "Global keys of this module, for `my/module-keys'.")

(define-minor-mode my/glossary-mode
  "The glossary as a module, switched on and off.
On: C-c i and p in the Find menu (C-c n f).  Off: neither, and an
entry still shown is closed; the commands remain for M-x.  Customize
saves the position in this machine's settings."
  :global t
  :init-value t
  :group 'my/glossary
  (unless my/glossary-mode
    (my/glossary-close))
  (my/module-keys my/glossary-mode my/glossary--keys)
  (with-eval-after-load '212-transient
    (when (fboundp 'my/transient-entries)
      (my/transient-entries my/glossary-mode my/glossary--menu-entries))))

(my/glossary-mode (if my/glossary-mode 1 -1))

(provide '451-glossary)
;;; 451-glossary.el ends here
