;;; 206-similar-names.el --- Warn before a name close to an existing one -*- lexical-binding: t; -*-

;; MyPKS-Requires:
;; MyPKS-Optional: yes
;; MyPKS-Switch: my/similar-names-mode
;; Docs: ~/.emacs.d/function_helper.org::#similar-names

;;; Commentary:
;; Before a new heading or note is made under a name, the commands that
;; make one can ask this module whether something of a close name
;; exists already, and offer it instead: "Do poprawy w Grafanii" when
;; "Do poprawy w Grafanie" is there, "Pytania życiowe, ważne" when
;; "Ważne pytania życiowe" is.  A typo, a missing Polish letter, an
;; ending, or words in another order; not the same subject in other
;; words, which takes comparing meanings rather than letters.
;;
;; Two measures, both Emacs's own or plain counting, no package:
;;
;;   letters  `string-distance' (Levenshtein: how many letters to
;;            insert, delete or change), divided by the length of the
;;            longer name, case ignored.  Similar at or below
;;            `my/similar-names-max-difference' (0.2: one letter in
;;            five).
;;   words    every word of three letters or more of the shorter name
;;            appears in the longer one, the shorter having at least
;;            two such words.  Catches a changed order, where letters
;;            differ a lot.
;;
;; The measures were tried on the owner's capture headings on
;; 2026-11-27 (changelog, Session 2026-11-27c): a shared beginning such
;; as "Do poprawy w ..." is not enough for either.
;;
;; Callers call `my/similar-names-ask' (names in hand) or
;; `my/similar-names-ask-note' (note titles of the silos) behind
;; `fboundp', so without this module, or with `my/similar-names-mode'
;; off, nothing is asked and nothing else changes.  Since 2026-11-27:
;; 306-capture (headings and promotion), 205-notes (a new note),
;; 333-denote-hubs (a new hub), 419-philosophy-notes,
;; 428-writing-projects.

;;; Code:

(defgroup my/similar-names nil
  "Warnings before a name close to an existing one is used."
  :tag "Similar names"
  :group 'mypks-notes)

(defcustom my/similar-names-max-difference 0.2
  "Largest share of letters two names may differ by and be similar.
The Levenshtein distance between them, case ignored, divided by the
length of the longer.  0.2 lets one letter in five differ: a typo in a
short name, a word ending in a longer one.  0 turns this measure off."
  :type 'number
  :group 'my/similar-names)

(defcustom my/similar-names-by-words t
  "Non-nil: names holding the same words in another order are similar.
Every word of three letters or more of the shorter name must appear in
the longer, and the shorter must have at least two such words."
  :type 'boolean
  :group 'my/similar-names)

(define-minor-mode my/similar-names-mode
  "Ask before a name close to an existing one is used.
Off: `my/similar-names-find' finds nothing and `my/similar-names-ask' asks
nothing, so the commands calling them work as without this module."
  :global t
  :init-value t
  :group 'my/similar-names)

(defun my/similar-names--words (name)
  "Return the words of NAME of three letters or more, in lower case."
  (seq-filter (lambda (word) (>= (length word) 3))
              (split-string (downcase name) "[^[:alnum:]]+" t)))

(defun my/similar-names--normalize (name)
  "Return NAME in lower case, every run of non-letters one space.
So \"Kant: krytyka\" and the \"kant-krytyka\" of a Denote file name
compare as the same words (since 2026-11-27h)."
  (string-trim (replace-regexp-in-string "[^[:alnum:]]+" " " (downcase name))))

(defun my/similar-names--difference (a b)
  "Return the share of letters A and B differ by, case and punctuation ignored."
  (let ((a (my/similar-names--normalize a))
        (b (my/similar-names--normalize b)))
    (/ (float (string-distance a b))
       (max 1 (length a) (length b)))))

(defun my/similar-names--same-words-p (a b)
  "Non-nil when the shorter of A and B has all its words in the other."
  (let* ((wa (my/similar-names--words a))
         (wb (my/similar-names--words b))
         (short (if (<= (length wa) (length wb)) wa wb))
         (long (if (eq short wa) wb wa)))
    (and (>= (length short) 2)
         (seq-every-p (lambda (word) (member word long)) short))))

(defun my/similar-names-find (name candidates)
  "Return the CANDIDATES similar to NAME, the closest first.
NAME itself, compared exactly, is never returned.  Nil when
`my/similar-names-mode' is off."
  (when my/similar-names-mode
    (let (found)
      (dolist (candidate candidates)
        (unless (equal candidate name)
          (let ((difference (my/similar-names--difference name candidate)))
            (when (or (and (> my/similar-names-max-difference 0)
                           (<= difference my/similar-names-max-difference))
                      (and my/similar-names-by-words
                           (my/similar-names--same-words-p name candidate)))
              (push (cons candidate difference) found)))))
      (mapcar #'car (sort found (lambda (x y) (< (cdr x) (cdr y))))))))

(defun my/similar-names-ask (name candidates &optional what)
  "Offer the candidate closest to NAME instead of NAME; return it, or nil.
CANDIDATES are the names already in use, WHAT what they are, for the
question (\"heading\" by default).  One question, y or n, about the
closest only; nil when none is similar, when the answer is n, or when
`my/similar-names-mode' is off."
  (when-let* ((closest (car (my/similar-names-find name candidates))))
    (when (y-or-n-p (format "A %s close to \"%s\" exists: \"%s\".  Use it instead? "
                            (or what "heading") name closest))
      closest)))

;; ============================================================
;; NOTES
;; ============================================================
;; The commands that make a note ask whether a note of a close title
;; exists (since 2026-11-27).  Titles come from the file names --
;; Denote keeps the title there -- so no note is opened to compare: a
;; silo of a thousand notes is a thousand file names.  The journal silo
;; is left out: its titles are dates.

(defvar my-notes-journal)
(declare-function my/silo-dirs "000-core" (&optional predicate include-disabled))
(declare-function my/notes-files "000-core" (dir regexp &optional recursive))
(declare-function denote-retrieve-filename-title "denote" (file))
(declare-function denote-retrieve-title-or-filename "denote" (file type))
(declare-function denote-filetype-heuristics "denote" (file))

(defun my/similar-names-note-dirs ()
  "Return the silo folders whose notes are compared: all but the journal."
  (seq-remove (lambda (dir)
                (and (bound-and-true-p my-notes-journal)
                     (file-directory-p dir)
                     (file-directory-p my-notes-journal)
                     (file-equal-p dir my-notes-journal)))
              (seq-filter #'identity (my/silo-dirs))))

(defun my/similar-names--note-titles (dirs)
  "Return a hash of title -> file for the Denote notes in DIRS.
The title from the file name, its hyphens as spaces; the first file of
a title wins."
  (let ((titles (make-hash-table :test #'equal)))
    (dolist (dir dirs titles)
      (dolist (file (my/notes-files dir "\\`[0-9]\\{8\\}T[0-9]\\{6\\}.*\\.\\(org\\|md\\|txt\\)\\'"))
        (when-let* ((slug (ignore-errors (denote-retrieve-filename-title file)))
                    (title (string-trim (replace-regexp-in-string "-" " " slug))))
          (unless (or (string-empty-p title) (gethash title titles))
            (puthash title file titles)))))))

(defun my/similar-names--display-title (file)
  "Return FILE's title as written in it, for a question."
  (or (ignore-errors
        (denote-retrieve-title-or-filename file (denote-filetype-heuristics file)))
      (file-name-base file)))

(defun my/similar-names-ask-note (title &optional question dirs)
  "Offer an existing note whose title is close to TITLE; return its file.
QUESTION ends the y/n question, \"Open it instead?\" by default.  DIRS,
the folders compared, default to `my/similar-names-note-dirs'.  A note
of the same title counts as close.  Nil when none is close, on n, for
an empty TITLE, without Denote, or with `my/similar-names-mode' off."
  (when (and my/similar-names-mode
             (fboundp 'denote-retrieve-filename-title)
             (not (string-empty-p (string-trim (or title "")))))
    (let* ((titles (my/similar-names--note-titles
                    (or dirs (my/similar-names-note-dirs))))
           (closest (car (my/similar-names-find title (hash-table-keys titles)))))
      (when closest
        (let ((file (gethash closest titles)))
          (when (y-or-n-p
                 (format "A note close to \"%s\" exists: \"%s\" (%s).  %s "
                         title (my/similar-names--display-title file)
                         (file-name-nondirectory
                          (directory-file-name (file-name-directory file)))
                         (or question "Open it instead?")))
            file))))))

;; Run the switch once at load, as every module with a switch does: a
;; minor mode whose variable starts at t is not on until its function
;; has run -- it is not in `global-minor-modes', so switching it off and
;; on again left it listed once more than at load (weekly switch test,
;; 2026-11-27).  The saved position is respected.
(my/similar-names-mode (if my/similar-names-mode 1 -1))

(provide '206-similar-names)
;;; 206-similar-names.el ends here
