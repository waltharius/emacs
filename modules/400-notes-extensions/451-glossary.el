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
;;   C-c i       look up a term, or add it (also C-c n c g)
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
;; A TERM AT RANDOM.  `my/glossary-random' (C-c n f R) shows an entry not
;; chosen by the reader, to be recalled or written about: n in the
;; window draws the next one, i opens an Ideas capture linked to the
;; entry shown (306-capture.el, when loaded).
;;
;; ADDING.  The same key adds what is not there.  Text typed that is
;; no term -- with Vertico, M-RET submits it when some candidates still
;; match -- is first compared with the terms and aliases by
;; 206-similar-names.el, when loaded: a typo or a missing Polish letter
;; offers the existing term instead.  Otherwise the aliases and tags are
;; asked for in the minibuffer and a capture opens beside the text, as
;; the Ideas capture does (`my/org-capture-beside', 000-core.el), the
;; heading written, point where the definition goes, the header line
;; reminding `my/glossary-definition-hint'.  C-c C-c files it at the end
;; of the glossary and gives the window back; C-c C-k drops it.  With no
;; glossary yet, the first term makes one in the documentation silo,
;; titled `my/glossary-new-title'.
;;
;; With C-u, a new sense of a term: the prompt offers only the
;; glossary's terms and accepts nothing else, then the sense is named
;; ("u Marksa"), and the capture is a subheading of the term, filed at
;; the end of its subtree.  Until 2026-12-12e the C-u prompt was the
;; lookup's own, and a sense's name typed into it made a new term.
;;
;; The template is bound around the one call, not registered in
;; `org-capture-templates': it makes sense only with a term chosen
;; here, and would be a dead entry of the C-c c menu.  Org keeps what it
;; needs of the template in the capture buffer, so the binding may end
;; before C-c C-c.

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
(declare-function org-capture-get "org-capture" (prop &optional local))
(declare-function my/similar-names-ask "206-similar-names" (name candidates &optional what))
(declare-function my/capture-idea "306-capture" ())

;; `denote-directory' is bound with `let' when the first glossary is
;; made; declared here so that the binding is dynamic (test-declarations).
(defvar denote-directory)
(defvar org-capture-templates)

;; ============================================================
;; OPTIONS
;; ============================================================

(defgroup my/glossary nil
  "Glossary of terms, looked up without leaving the text."
  :tag "Glossary"
  :group 'mypks-notes)

(defcustom my/glossary-keyword "słownik"
  "Denote keyword that marks a note as the glossary.
Matched against the keywords of the file name, as Denote writes them:
it keeps Polish letters, so \"słownik\" and \"slownik\" are two
keywords.  Every Org note that carries it is read; a new one, made by
the first term added, is made in the documentation silo with it.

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

(defcustom my/glossary-new-title "Słownik pojęć"
  "Title of the glossary note made by the first term added.
Only when no note carries `my/glossary-keyword' yet."
  :type 'string
  :group 'my/glossary)

(defcustom my/glossary-definition-hint "Moimi słowami"
  "Reminder shown in the header line of the capture of a term or a sense.
Where the definition is written; nothing of it goes into the note."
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
    (define-key map (kbd "n") #'my/glossary-random)
    (define-key map (kbd "i") #'my/glossary-idea)
    map)
  "Keys of the window showing a glossary entry.")

(define-minor-mode my/glossary-view-mode
  "Read-only view of a glossary entry.
q closes it, e makes it editable, n shows another at random, i captures
an idea about it.  Turned on by `my/glossary-show' in the buffer it makes."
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
      (my/glossary--set-header entry "q close · e edit · n next · i idea")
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
;; A TERM AT RANDOM
;; ============================================================

(defvar my/glossary--drawn nil
  "Entries drawn in this session, as (FILE . TITLE).
Left out of the next draw, so that a small glossary does not show the
same few terms again and again; emptied when every entry has been drawn.")

(defun my/glossary--identity (entry)
  "Return what identifies ENTRY from one reading of the notes to the next."
  (cons (plist-get entry :file) (plist-get entry :title)))

(defun my/glossary--draw (entries)
  "Return a random one of ENTRIES that has not been drawn yet.
When all have been, start again, but not with the one drawn last."
  (let* ((fresh (lambda ()
                  (seq-remove (lambda (entry)
                                (member (my/glossary--identity entry) my/glossary--drawn))
                              entries)))
         (left (or (funcall fresh)
                   (progn
                     (setq my/glossary--drawn (seq-take my/glossary--drawn 1))
                     (funcall fresh))
                   entries))
         (entry (seq-random-elt left)))
    (push (my/glossary--identity entry) my/glossary--drawn)
    entry))

(defun my/glossary-random ()
  "Show a random term of the glossary, or a random concept note.
In its window n shows the next one, i captures an idea about it, q
closes it."
  (interactive)
  (let ((entries (my/glossary-entries))
        ;; Asked for from the window itself, the next one is shown there
        ;; with point in it, whatever the option says.
        (my/glossary-select-window
         (or my/glossary-select-window
             (equal (buffer-name (window-buffer)) my/glossary--buffer-name))))
    (unless entries
      (user-error "The glossary has no term yet: add one with C-c i first"))
    (my/glossary-show (my/glossary--draw entries))))

(defun my/glossary-idea ()
  "Capture an idea about the entry shown, linked to it.
The Ideas capture of 306-capture.el, started from the entry's place in
its note: the buffer shown here visits no file, so a capture from it
would carry no link."
  (interactive)
  (unless (fboundp 'my/capture-idea)
    (user-error "Ideas capture is not available (306-capture.el)"))
  (unless my/glossary--entry
    (user-error "No glossary entry is shown here"))
  (let ((start (point-min)))
    (with-current-buffer (buffer-base-buffer)
      (org-with-wide-buffer
       (goto-char start)
       (my/capture-idea)))))

;; ============================================================
;; THE PROMPT
;; ============================================================

(defvar my/glossary-history nil
  "Terms looked up before, for the prompt's history.")

(defun my/glossary--read (entries initial &optional prompt require-match)
  "Read a term among ENTRIES, starting from INITIAL.
PROMPT replaces \"Term: \"; with REQUIRE-MATCH only a candidate is
accepted.  Return the entry chosen, or the text typed when it is none
\(with REQUIRE-MATCH, only an empty answer)."
  (let* ((table (my/glossary-candidates entries))
         (candidates (let (list)
                       (maphash (lambda (text _) (push text list)) table)
                       (nreverse list)))
         (completion-ignore-case t)
         (answer (completing-read (or prompt "Term: ")
                                  (my/glossary--completion-table table candidates)
                                  nil require-match initial 'my/glossary-history)))
    (or (gethash answer table)
        (my/glossary-find-exact answer entries)
        (string-trim answer))))

;; ============================================================
;; ADDING A TERM OR A SENSE
;; ============================================================

(defconst my/glossary--capture-key "G"
  "Key of the capture template, bound only around `my/glossary--capture'.")

(defvar my/glossary--capture-place nil
  "Where the next capture goes: (FILE . POSITION), POSITION nil for the end.
Set by `my/glossary--capture' just before Org reads it.")

(defun my/glossary--capture-target ()
  "Move to where `my/glossary--capture-place' says, for org-capture.
At the end of the file, a final newline is added when missing, so that
point is not on the last heading: Org would file the new term as its
child."
  (pcase-let ((`(,file . ,pos) my/glossary--capture-place))
    (set-buffer (find-file-noselect file))
    (widen)
    (if pos
        (goto-char pos)
      (goto-char (point-max))
      (unless (bolp) (insert "\n")))))

(defun my/glossary--capture (file pos template)
  "Capture TEMPLATE into FILE, under the heading at POS or at the end.
Beside the selected window, through `my/org-capture-beside'."
  (require 'org-capture)
  (setq my/glossary--capture-place (cons file pos))
  (let ((org-capture-templates
         `((,my/glossary--capture-key "Glossary" entry
            (function my/glossary--capture-target)
            ,template
            :my/glossary t))))
    (my/org-capture-beside my/glossary--capture-key)))

(defun my/glossary--capture-hint ()
  "Show `my/glossary-definition-hint' in the header line of a glossary capture.
Runs from `org-capture-mode-hook' while `my/glossary-mode' is on; other
captures are left alone."
  (when (and (fboundp 'org-capture-get)
             (org-capture-get :my/glossary)
             (not (string-empty-p my/glossary-definition-hint)))
    (setq-local header-line-format
                (concat (string-replace "%" "%%" my/glossary-definition-hint)
                        " -- "
                        (if (stringp header-line-format) header-line-format "")))))

(defun my/glossary--new-file ()
  "Make the glossary note in the documentation silo and return its file.
Titled `my/glossary-new-title', with `my/glossary-keyword' and the
silo's own keyword when it has one.  Made through Denote, the windows
kept as they were."
  (unless (require 'denote nil t)
    (user-error "Denote is not available: the glossary cannot be made"))
  (let* ((silo (and (fboundp 'my/silo-by-role) (my/silo-by-role 'docs)))
         (silo-keyword (and silo (my/silo-get silo :keyword)))
         (denote-directory (my/silo-dir-by-role 'docs))
         (keywords (delete-dups (delq nil (list silo-keyword my/glossary-keyword)))))
    (make-directory denote-directory t)
    (let ((file (save-window-excursion
                  (denote my/glossary-new-title keywords))))
      ;; Saved here: Denote leaves a new note unsaved unless
      ;; `denote-save-buffers' says otherwise.  The file is what `denote'
      ;; returns; `denote-last-path' is set only by `denote-org-capture'.
      (with-current-buffer (find-file-noselect file)
        (save-buffer))
      (message "Glossary made: %s" (abbreviate-file-name file))
      file)))

(defun my/glossary--names (entries)
  "Return the titles and aliases of ENTRIES."
  (mapcan (lambda (entry)
            (cons (plist-get entry :title) (copy-sequence (plist-get entry :aliases))))
          entries))

(defun my/glossary--entry-named (name entries)
  "Return the first of ENTRIES whose title or an alias is NAME."
  (seq-find (lambda (entry)
              (member name (cons (plist-get entry :title) (plist-get entry :aliases))))
            entries))

(defun my/glossary--tag (text)
  "Return TEXT as an Org tag: blanks and other characters Org refuses become _."
  (replace-regexp-in-string "[^[:alnum:]_@#%]+" "_" (string-trim text)))

(defun my/glossary--read-tags (entries)
  "Read tags for a new term, offering those ENTRIES already use."
  (let ((used (delete-dups (mapcan (lambda (e) (copy-sequence (plist-get e :tags)))
                                   entries))))
    (seq-remove #'string-empty-p
                (mapcar #'my/glossary--tag
                        (completing-read-multiple
                         "Tags, comma-separated (RET for none): " used)))))

(defun my/glossary-term-template (term aliases tags)
  "Return the capture template of a new TERM with ALIASES and TAGS.
Every text goes in literally (`my/org-capture-literal'): a `%' in a
term must not start an Org escape.  No drawer when there are no
aliases; point goes where the definition is written."
  (concat "* " (my/org-capture-literal term)
          (when tags
            (concat " :" (my/org-capture-literal (string-join tags ":")) ":"))
          "\n"
          (when aliases
            (concat ":PROPERTIES:\n:ALIASES: "
                    (my/org-capture-literal (string-join aliases "; "))
                    "\n:END:\n"))
          "%?"))

(defun my/glossary-add (text entries)
  "Add TEXT as a new term of the glossary; ENTRIES are those there now.
A term or alias of a close name is offered first (206-similar-names.el,
when loaded); taken, it is shown instead.  Otherwise the aliases and
tags are asked for and a capture opens beside the text."
  (let* ((similar (and (fboundp 'my/similar-names-ask)
                       (my/similar-names-ask text (my/glossary--names entries) "term")))
         (existing (and similar (my/glossary--entry-named similar entries))))
    (if existing
        (my/glossary-show existing)
      (let* ((term (concat (upcase (substring text 0 1)) (substring text 1)))
             (aliases (my/glossary-split-aliases
                       (read-string (format "New term \"%s\" -- aliases, separated by ; (RET for none): "
                                            term))))
             (tags (my/glossary--read-tags entries))
             (file (or (car (my/glossary-files)) (my/glossary--new-file))))
        (my/glossary--capture file nil (my/glossary-term-template term aliases tags))))))

(defun my/glossary-add-sense (entry)
  "Capture a new sense of the glossary term ENTRY, as a subheading of it.
The sense's heading (an author, a context) is asked for first."
  (unless (eq (plist-get entry :source) 'glossary)
    (user-error "A sense is added to a term of the glossary; \"%s\" is a note"
                (plist-get entry :title)))
  (let ((sense (string-trim
                (read-string (format "New sense of \"%s\" (author, context): "
                                     (plist-get entry :title))))))
    (when (string-empty-p sense)
      (user-error "No sense named: nothing added"))
    (my/glossary--capture (plist-get entry :file) (plist-get entry :pos)
                          (concat "* " (my/org-capture-literal sense) "\n%?"))))

;; ============================================================
;; THE COMMAND
;; ============================================================

(defun my/glossary--initial (at-point)
  "Return the starting input for AT-POINT, a value of `my/glossary--text-at-point'.
A selected text whole, a word shortened by `my/glossary-trim-word'."
  (when at-point
    (if (cdr at-point)
        (car at-point)
      (my/glossary-trim-word (car at-point)))))

(defun my/glossary-lookup (&optional sense)
  "Look up a term in the glossary and the concept notes, or add one.
Starts from the selected text or the word at point (shortened by
`my/glossary-trim-letters' letters); when it is exactly a term or an
alias of one entry, that entry is taken with no prompt.  The candidates
are grouped by source: the glossary, the concept notes.

An entry chosen is shown on the right.  Text that is no entry becomes a
new term (`my/glossary-add').

With prefix argument SENSE, a new sense is added to a term instead
\(`my/glossary-add-sense'): only the glossary's terms are offered, one
of them must be chosen, and then the sense is named.  Nothing typed
there ever becomes a new term."
  (interactive "P")
  (let* ((entries (my/glossary-entries))
         (pool (if sense
                   (seq-filter (lambda (e) (eq (plist-get e :source) 'glossary))
                               entries)
                 entries))
         (at-point (my/glossary--text-at-point)))
    (when (and sense (null pool))
      (user-error "The glossary has no term yet: add one with C-c i first"))
    (let ((choice (or (and at-point (my/glossary-find-exact (car at-point) pool))
                      (my/glossary--read pool (my/glossary--initial at-point)
                                         (and sense "Add a sense to term: ")
                                         sense))))
      (deactivate-mark)
      (cond
       ((and sense (stringp choice))
        (user-error "No term chosen: nothing added"))
       (sense (my/glossary-add-sense choice))
       ((stringp choice)
        (unless (string-empty-p choice)
          (my/glossary-add choice entries)))
       (t (my/glossary-show choice))))))

;; ============================================================
;; ON AND OFF
;; ============================================================
;; `my/glossary-mode' is this module's switch (module contract, rule
;; 12).  On: C-c i, the Create menu's g, the Find menu's R, and the hint
;; in the header line of a glossary capture.  Off: none of them, and an entry still shown
;; is closed; the commands remain for M-x and the glossary note stays as
;; it is.  The entry is appended after L of the Create column, a key of
;; 212-transient.el itself, so it does not depend on another optional
;; module.
;;
;; In the Create menu, not Find (until 2026-12-14g it was C-c n f p):
;; the command adds terms and senses as much as it looks them up, and
;; the owner looks for it among the things that make or change a note.
;; The label says both.  C-u for a new sense is typed inside the menu,
;; C-c n c C-u g: typed before C-c n it would reach the menu, not the
;; entry.

(defconst my/glossary--menu-entries
  '((append my/notes-create-menu "L" ("g" "Glossary (add / look up)" my/glossary-lookup))
    (insert my/notes-find-menu "q" ("R" "Random glossary term" my/glossary-random)))
  "Menu entries of this module, for `my/transient-entries'.")

(defconst my/glossary--keys
  '(("C-c i" . my/glossary-lookup))
  "Global keys of this module, for `my/module-keys'.")

(define-minor-mode my/glossary-mode
  "The glossary as a module, switched on and off.
On: C-c i, g in the Create menu (C-c n c), R in the Find menu (C-c n f),
and the hint in the header line of a glossary capture.  Off: none of
them, and an entry still shown is closed; the commands remain for M-x.
Customize saves the position in this machine's settings."
  :global t
  :init-value t
  :group 'my/glossary
  (if my/glossary-mode
      (add-hook 'org-capture-mode-hook #'my/glossary--capture-hint)
    (remove-hook 'org-capture-mode-hook #'my/glossary--capture-hint)
    (my/glossary-close))
  (my/module-keys my/glossary-mode my/glossary--keys)
  (with-eval-after-load '212-transient
    (when (fboundp 'my/transient-entries)
      (my/transient-entries my/glossary-mode my/glossary--menu-entries))))

(my/glossary-mode (if my/glossary-mode 1 -1))

(provide '451-glossary)
;;; 451-glossary.el ends here
