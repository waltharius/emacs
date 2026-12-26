;;; test-glossary.el --- ERT tests for the glossary of 451-glossary -*- lexical-binding: t; -*-

;; Tests: 451-glossary

;;; Commentary:

;; 451-glossary.el reads the terms of the glossary note (keyword
;; `słownik') and the concept notes (keyword `pojęcie'), offers them in
;; one prompt grouped by source, shows the one chosen in a side window,
;; and adds a term or a sense through a capture.  These tests write a small glossary and two concept notes in
;; a temporary notes folder and check: what is read from them (titles,
;; aliases, tags, the first sentence of the definition), the
;; candidates (unique, grouped, annotated), the word at point and its
;; shortening, an exact term or alias shown with no prompt, the window
;; (narrowed to the entry, read only, the source in its header, closed
;; with its buffer), editing through it, and the switch with its key and
;; menu entry; a term drawn at random and the idea captured from it;
;; adding: a new term filed at the end with its aliases and
;; tags, after a last heading with no final newline too, a `%' kept
;; literally, the hint in the capture's header line, a close name
;; offered instead (206-similar-names.el), the first term making the
;; glossary note, a sense filed under its term (C-u: the glossary's
;; terms only, a match required, a term at point taken, nothing typed
;; ever a new term), a sense refused on a note.  The prompts are answered by replacing `completing-read',
;; `read-string' and the like (TESTING.org, rule 13); the capture is
;; Org's own, finished with `org-capture-finalize'.
;;
;;   emacs -Q --batch --eval '(package-initialize)' -l ert \
;;     -l tests/test-glossary.el -f ert-run-tests-batch-and-exit
;;
;; or all tests at once: hooks/check-all.

;;; Code:

(require 'ert)
(require 'cl-lib)

(load (expand-file-name "helper" (file-name-directory (or load-file-name buffer-file-name)))
      nil t)
(my/test-load-modules "206-similar-names" "212-transient" "451-glossary")
(require 'denote)

(defvar denote-directory)

(defconst my/gl-test-glossary
  "#+title:      Słownik pojęć
#+filetags:   :docu:slownik:

* Alienacja                                        :filozofia:socjologia:
:PROPERTIES:
:ALIASES:  wyobcowanie; Entfremdung
:END:
Utrata kontroli nad własną pracą.  Drugie zdanie.

** u Marksa
Praca wyobcowana.

* Wartość dodatkowa                                :ekonomia:
Nadwyżka [[https://example.org][wartości]] ponad koszt pracy

* Reifikacja
"
  "A glossary of three terms: aliases, tags, a link, an empty entry.")

(defmacro my/gl-test--with-notes (&rest body)
  "Run BODY in a fresh notes folder holding the glossary and two concept notes.
The glossary is in docu/, the notes in pks/; `glossary' names its file."
  (declare (indent 0))
  `(let* ((notes (file-name-as-directory (make-temp-file "mypks-glossary-" t)))
          (my-notes-dir notes)
          (denote-directory notes)
          (glossary (expand-file-name
                     "docu/20260101T100000--slownik-pojec__docu_słownik.org" notes))
          (inhibit-message t))
     (my/gl-test--write glossary my/gl-test-glossary)
     (my/gl-test--write
      (expand-file-name "pks/20260102T100000--alienacja__pojęcie.org" notes)
      "#+title:      Alienacja\n#+filetags:   :pojęcie:\n\n* Definicja (moimi słowami)\n:PROPERTIES:\n:CUSTOM_ID: h:1\n:END:\nStan, w którym człowiek traci kontrolę. Dalej.\n")
     (my/gl-test--write
      (expand-file-name "pks/20260103T100000--reifikacja__pojęcie.org" notes)
      "#+title:      Reifikacja\n\n# a comment\n")
     (unwind-protect
         (progn ,@body)
       (my/glossary-close)
       (dolist (b (buffer-list))
         (let ((f (buffer-file-name b)))
           (when (and f (string-prefix-p notes f))
             (with-current-buffer b (set-buffer-modified-p nil))
             (kill-buffer b))))
       (delete-directory notes t))))

(defun my/gl-test--write (file text)
  "Write TEXT to FILE; return FILE."
  (make-directory (file-name-directory file) t)
  (let ((coding-system-for-write 'utf-8))
    (with-temp-file file (insert text)))
  file)

(defun my/gl-test--entry (title source)
  "Return the entry titled TITLE from SOURCE (`glossary' or `note')."
  (seq-find (lambda (e) (and (equal (plist-get e :title) title)
                             (eq (plist-get e :source) source)))
            (my/glossary-entries)))

;; ============================================================
;; READING
;; ============================================================

(ert-deftest my/gl-test-entries ()
  "The glossary's terms come first, sorted, then the concept notes, with
what each carries: aliases, tags, the first sentence of the definition
(links by their description, nothing for an empty entry), and for a
note the first line of prose after its front matter and headings."
  (my/gl-test--with-notes
    (let ((entries (my/glossary-entries)))
      (should (equal (mapcar (lambda (e) (list (plist-get e :source) (plist-get e :title)))
                             entries)
                     '((glossary "Alienacja") (glossary "Reifikacja")
                       (glossary "Wartość dodatkowa")
                       (note "Alienacja") (note "Reifikacja"))))
      (let ((term (car entries)))
        (should (equal (plist-get term :aliases) '("wyobcowanie" "Entfremdung")))
        (should (equal (plist-get term :tags) '("filozofia" "socjologia")))
        (should (equal (plist-get term :snippet) "Utrata kontroli nad własną pracą."))
        (should (equal (plist-get term :file) glossary)))
      (should (equal (plist-get (nth 2 entries) :snippet)
                     "Nadwyżka wartości ponad koszt pracy"))
      (should-not (plist-get (nth 1 entries) :snippet))
      (should (equal (plist-get (nth 3 entries) :snippet)
                     "Stan, w którym człowiek traci kontrolę."))
      (should-not (plist-get (nth 4 entries) :snippet)))))

(ert-deftest my/gl-test-concept-notes-off ()
  "With no concept keywords only the glossary is read."
  (my/gl-test--with-notes
    (let ((my/glossary-concept-keywords nil))
      (should (seq-every-p (lambda (e) (eq (plist-get e :source) 'glossary))
                           (my/glossary-entries))))))

(ert-deftest my/gl-test-unsaved-changes-read ()
  "A term added in the glossary's buffer and not yet saved is offered."
  (my/gl-test--with-notes
    (with-current-buffer (find-file-noselect glossary)
      (goto-char (point-max))
      (insert "* Habitus\nSystem dyspozycji.\n"))
    (should (my/gl-test--entry "Habitus" 'glossary))))

(ert-deftest my/gl-test-split-aliases ()
  "Aliases are separated by semicolons; blanks and empty ones dropped."
  (should (equal (my/glossary-split-aliases " a ; fetyszyzm towarowy;; ")
                 '("a" "fetyszyzm towarowy")))
  (should-not (my/glossary-split-aliases nil)))

;; ============================================================
;; CANDIDATES
;; ============================================================

(ert-deftest my/gl-test-candidates ()
  "Every entry is a candidate of its own: a note of the same name as a
term gets its group's label.  The group function names the source, the
annotation shows the tags and the definition."
  (my/gl-test--with-notes
    (let* ((table (my/glossary-candidates (my/glossary-entries)))
           (candidates (hash-table-keys table))
           (metadata (funcall (my/glossary--completion-table table candidates)
                              "" nil 'metadata))
           (group (alist-get 'group-function (cdr metadata)))
           (annotate (alist-get 'annotation-function (cdr metadata))))
      (should (= (length candidates) 5))
      (should (member "Alienacja (wyobcowanie, Entfremdung)" candidates))
      (should (member "Reifikacja" candidates))
      (should (member "Reifikacja — Notatki pojęć" candidates))
      (should (equal (funcall group "Reifikacja" nil) "Słownik"))
      (should (equal (funcall group "Alienacja" nil) "Notatki pojęć"))
      (should (equal (funcall group "Alienacja" t) "Alienacja"))
      (let ((text (substring-no-properties
                   (funcall annotate "Alienacja (wyobcowanie, Entfremdung)"))))
        (should (string-match-p ":filozofia:socjologia:" text))
        (should (string-match-p "Utrata kontroli" text)))
      (should-not (funcall annotate "Reifikacja")))))

(ert-deftest my/gl-test-labels-changed ()
  "Changed labels change the groups; the entries read stay the same."
  (my/gl-test--with-notes
    (let* ((my/glossary-label-glossary "Glossary")
           (my/glossary-label-notes "Concept notes")
           (table (my/glossary-candidates (my/glossary-entries))))
      (should (= (hash-table-count table) 5))
      (should (gethash "Reifikacja — Concept notes" table))
      (should (equal (my/glossary--group-label (gethash "Reifikacja" table))
                     "Glossary")))))

(ert-deftest my/gl-test-find-exact ()
  "A title or an alias, case ignored, finds its entry; a name two entries
share finds none, so the prompt decides."
  (my/gl-test--with-notes
    (let ((entries (my/glossary-entries)))
      (should (equal (plist-get (my/glossary-find-exact "WYOBCOWANIE" entries) :title)
                     "Alienacja"))
      (should (equal (plist-get (my/glossary-find-exact " wartość dodatkowa " entries)
                                :title)
                     "Wartość dodatkowa"))
      (should-not (my/glossary-find-exact "alienacja" entries))
      (should-not (my/glossary-find-exact "habitus" entries)))))

(ert-deftest my/gl-test-trim-word ()
  "Long words lose their last letters; short ones and 0 keep them."
  (should (equal (my/glossary-trim-word "alienacji") "alienac"))
  (should (equal (my/glossary-trim-word "pracy") "pra"))
  (should (equal (my/glossary-trim-word "byt") "byt"))
  (let ((my/glossary-trim-letters 0))
    (should (equal (my/glossary-trim-word "alienacji") "alienacji"))))

;; ============================================================
;; SHOWING
;; ============================================================

(defun my/gl-test--window ()
  "Return the window showing the glossary's buffer, or nil."
  (get-buffer-window my/glossary--buffer-name))

(ert-deftest my/gl-test-show-term ()
  "A term is shown on the right, narrowed to its subtree, read only, the
glossary named in the header; the note itself is not narrowed.  q's
command closes the window and kills the buffer."
  (my/gl-test--with-notes
    (save-window-excursion
      (my/glossary-show (my/gl-test--entry "Alienacja" 'glossary))
      (let ((window (my/gl-test--window)))
        (should window)
        (should (eq (window-parameter window 'window-side) 'right))
        (should (eq (selected-window) window))
        (with-current-buffer my/glossary--buffer-name
          (should (string-match-p "u Marksa" (buffer-string)))
          (should-not (string-match-p "Wartość" (buffer-string)))
          (should buffer-read-only)
          (should (eq (key-binding "q") 'my/glossary-close))
          (should (string-match-p "Słownik — Alienacja"
                                  (substring-no-properties header-line-format))))
        (with-current-buffer (get-file-buffer glossary)
          (should (= (point-min) 1))
          (should (= (point-max) (1+ (buffer-size))))))
      (my/glossary-close)
      (should-not (my/gl-test--window))
      (should-not (get-buffer my/glossary--buffer-name)))))

(ert-deftest my/gl-test-show-note ()
  "A concept note is shown whole, its silo in the header."
  (my/gl-test--with-notes
    (save-window-excursion
      (let ((my/glossary-select-window nil)
            (origin (selected-window)))
        (my/glossary-show (my/gl-test--entry "Alienacja" 'note))
        (should (eq (selected-window) origin))
        (with-current-buffer my/glossary--buffer-name
          (should (string-match-p "Stan, w którym" (buffer-string)))
          (should (string-match-p "Notatka (pks) — Alienacja"
                                  (substring-no-properties header-line-format))))))))

(ert-deftest my/gl-test-header-percent ()
  "A `%' in a term is doubled, so the header shows it, not a %-construct.
Checked on the stored text: `format-mode-line' returns nothing in batch."
  (with-temp-buffer
    (my/glossary--set-header '(:source glossary :title "Zasada 80%") "q close")
    (should (string-match-p "Zasada 80%% "
                            (substring-no-properties header-line-format)))
    (should-not (string-match-p "[^%]%[^%]"
                                (substring-no-properties header-line-format)))))

(ert-deftest my/gl-test-edit ()
  "e makes the entry editable, and an edit goes into the glossary note."
  (my/gl-test--with-notes
    (save-window-excursion
      (my/glossary-show (my/gl-test--entry "Reifikacja" 'glossary))
      (with-current-buffer my/glossary--buffer-name
        (my/glossary-edit)
        (should-not buffer-read-only)
        (should-not my/glossary-view-mode)
        (goto-char (point-max))
        (insert "Uprzedmiotowienie stosunków.\n")
        (should (string-match-p "editing"
                                (substring-no-properties header-line-format))))
      (with-current-buffer (get-file-buffer glossary)
        (should (buffer-modified-p))
        (should (string-match-p "Uprzedmiotowienie" (buffer-string)))))))

;; ============================================================
;; THE COMMAND
;; ============================================================

(defmacro my/gl-test--at-word (text &rest body)
  "Run BODY in an Org buffer holding TEXT, point at its start."
  (declare (indent 1))
  `(with-temp-buffer
     (org-mode)
     (insert ,text)
     (goto-char (point-min))
     ,@body))

(ert-deftest my/gl-test-command-prompt-from-word ()
  "The word at point, shortened, starts the prompt; the term chosen is
shown."
  (my/gl-test--with-notes
    (save-window-excursion
      (let (initial)
        (cl-letf (((symbol-function 'completing-read)
                   (lambda (_prompt _table &optional _pred _req init &rest _)
                     (setq initial init)
                     "Wartość dodatkowa")))
          (my/gl-test--at-word "alienacji wyobcowanej"
            (my/glossary-lookup)))
        (should (equal initial "alienac"))
        (with-current-buffer my/glossary--buffer-name
          (should (string-match-p "Nadwyżka" (buffer-string))))))))

(ert-deftest my/gl-test-command-exact-no-prompt ()
  "An alias at point opens its term with no prompt."
  (my/gl-test--with-notes
    (save-window-excursion
      (cl-letf (((symbol-function 'completing-read)
                 (lambda (&rest _) (error "No prompt expected"))))
        (my/gl-test--at-word "Entfremdung, czyli"
          (my/glossary-lookup)))
      (with-current-buffer my/glossary--buffer-name
        (should (string-match-p "Utrata kontroli" (buffer-string)))))))

(ert-deftest my/gl-test-command-region ()
  "A selected text starts the prompt whole, not shortened."
  (my/gl-test--with-notes
    (save-window-excursion
      (let (initial (transient-mark-mode t))
        (cl-letf (((symbol-function 'completing-read)
                   (lambda (_prompt _table &optional _pred _req init &rest _)
                     (setq initial init)
                     "")))
          (my/gl-test--at-word "fetyszyzmu towarowego"
            (set-mark (point))
            (goto-char (point-max))
            (activate-mark)
            (my/glossary-lookup)))
        (should (equal initial "fetyszyzmu towarowego"))
        (should-not (my/gl-test--window))))))

(ert-deftest my/gl-test-command-empty-answer ()
  "An empty answer opens nothing and adds nothing."
  (my/gl-test--with-notes
    (save-window-excursion
      (cl-letf (((symbol-function 'completing-read) (lambda (&rest _) ""))
                ((symbol-function 'read-string)
                 (lambda (&rest _) (error "No question expected"))))
        (my/gl-test--at-word "" (my/glossary-lookup)))
      (should-not (my/gl-test--window)))))

;; ============================================================
;; ADDING
;; ============================================================

(defmacro my/gl-test--answering (answers &rest body)
  "Run BODY with the prompts answered from ANSWERS, a plist:
:term (completing-read), :aliases and :sense (read-string), :tags
(completing-read-multiple, a list), :similar (y-or-n-p)."
  (declare (indent 1))
  `(let ((answers ,answers))
     (cl-letf (((symbol-function 'completing-read)
                (lambda (&rest _) (plist-get answers :term)))
               ((symbol-function 'read-string)
                (lambda (prompt &rest _)
                  (if (string-match-p "sense" prompt)
                      (plist-get answers :sense)
                    (plist-get answers :aliases))))
               ((symbol-function 'completing-read-multiple)
                (lambda (&rest _) (plist-get answers :tags)))
               ((symbol-function 'y-or-n-p)
                (lambda (&rest _) (plist-get answers :similar))))
       ,@body)))

(defun my/gl-test--capture-buffer ()
  "Return the capture buffer open now, or nil.
Looked for, not taken as current: the command runs inside
`with-temp-buffer' here, which makes the old buffer current again."
  (seq-find (lambda (b) (buffer-local-value 'org-capture-mode b))
            (buffer-list)))

(defun my/gl-test--finish (text)
  "Type TEXT into the open capture buffer, and file it."
  (let ((buffer (my/gl-test--capture-buffer)))
    (should buffer)
    (with-current-buffer buffer
      (insert text)
      (org-capture-finalize))))

(defun my/gl-test--file-text (file)
  "Return the contents of FILE on disk."
  (with-temp-buffer
    (let ((coding-system-for-read 'utf-8))
      (insert-file-contents file))
    (buffer-string)))

(ert-deftest my/gl-test-add-term ()
  "Text that is no term becomes one: capitalised, its aliases in the
drawer, its tags on the heading, the definition typed in the capture,
filed at the end of the glossary and saved.  The capture's header line
starts with the hint.

A blank line before the new term is allowed: Org 9.7 and later put one
there when the entries before are separated by blank lines, as in this
glossary (`org-blank-before-new-entry', `auto'); Org 9.6 does not, and
neither does any version in a glossary written without them."
  (my/gl-test--with-notes
    (save-window-excursion
      (my/gl-test--answering '(:term "habitus" :aliases "habit; nawyk"
                               :tags ("socjologia" "Bourdieu teoria"))
        (my/gl-test--at-word "" (my/glossary-lookup))
        (should (string-prefix-p "Moimi słowami"
                                 (substring-no-properties
                                  (buffer-local-value 'header-line-format
                                                      (my/gl-test--capture-buffer)))))
        (my/gl-test--finish "System dyspozycji."))
      (let ((text (my/gl-test--file-text glossary)))
        (should (string-match-p
                 (concat "^\\* Reifikacja\n+\\* Habitus :socjologia:Bourdieu_teoria:\n"
                         ":PROPERTIES:\n:ALIASES: habit; nawyk\n:END:\nSystem dyspozycji\\.")
                 text)))
      (should (my/gl-test--entry "Habitus" 'glossary)))))

(ert-deftest my/gl-test-add-term-plain-and-percent ()
  "No aliases, no tags: no drawer.  A `%' in the term is kept as typed.
A glossary whose last heading has no final newline still gets the new
term at the top level, not under that heading."
  (my/gl-test--with-notes
    (with-current-buffer (find-file-noselect glossary)
      (goto-char (point-max))
      (delete-char -1)
      (save-buffer))
    (save-window-excursion
      (my/gl-test--answering '(:term "Zasada 80%" :aliases "" :tags nil)
        (my/gl-test--at-word "" (my/glossary-lookup))
        (my/gl-test--finish "Pareto."))
      (should (string-match-p "^\\* Reifikacja\n+\\* Zasada 80%\nPareto\\."
                              (my/gl-test--file-text glossary))))))

(ert-deftest my/gl-test-add-similar-offered ()
  "A name close to a term offers the term; taken, it is shown, nothing added."
  (skip-unless (bound-and-true-p my/similar-names-mode))
  (my/gl-test--with-notes
    (save-window-excursion
      (my/gl-test--answering '(:term "Reifkacja" :similar t)
        (my/gl-test--at-word "" (my/glossary-lookup)))
      (should (my/gl-test--window))
      (with-current-buffer my/glossary--buffer-name
        (should (string-match-p "Reifikacja" (buffer-string))))
      (should-not (string-match-p "Reifkacja" (my/gl-test--file-text glossary))))))

(ert-deftest my/gl-test-add-first-term-makes-glossary ()
  "With no glossary, the first term makes one in the documentation silo:
the title of `my/glossary-new-title', the silo's keyword and the
glossary's, the term in it."
  (let* ((notes (file-name-as-directory (make-temp-file "mypks-glossary-" t)))
         (my-notes-dir notes)
         (denote-directory notes)
         (inhibit-message t))
    (unwind-protect
        (save-window-excursion
          (my/gl-test--answering '(:term "habitus" :aliases "" :tags nil)
            (my/gl-test--at-word "" (my/glossary-lookup))
            (my/gl-test--finish "System dyspozycji."))
          (let ((files (my/glossary-files)))
            (should (= (length files) 1))
            (should (string-prefix-p (expand-file-name "docu/" notes) (car files)))
            (should (string-match-p "__docu_słownik\\.org\\'" (car files)))
            (let ((text (my/gl-test--file-text (car files))))
              (should (string-match-p "^#\\+title: +Słownik pojęć" text))
              (should (string-match-p "^\\* Habitus\nSystem dyspozycji\\." text)))))
      (dolist (b (buffer-list))
        (let ((f (buffer-file-name b)))
          (when (and f (string-prefix-p notes f))
            (with-current-buffer b (set-buffer-modified-p nil))
            (kill-buffer b))))
      (delete-directory notes t))))

(ert-deftest my/gl-test-add-sense ()
  "With C-u, the term chosen gets a sense: a subheading at the end of its
subtree, before the next term."
  (my/gl-test--with-notes
    (save-window-excursion
      (my/gl-test--answering '(:term "Alienacja (wyobcowanie, Entfremdung)"
                               :sense "u Hegla")
        (my/gl-test--at-word "" (my/glossary-lookup '(4)))
        (my/gl-test--finish "Duch wyobcowany od siebie."))
      (should (string-match-p
               "Praca wyobcowana\\.\n\\*\\* u Hegla\nDuch wyobcowany od siebie\\.\n+\\* Wartość dodatkowa"
               (my/gl-test--file-text glossary))))))

(ert-deftest my/gl-test-sense-prompt-terms-only ()
  "With C-u the prompt offers only the glossary's terms, requires a match,
and says what it is for; the concept notes are not among the candidates."
  (my/gl-test--with-notes
    (save-window-excursion
      (let (prompt candidates required)
        (cl-letf (((symbol-function 'completing-read)
                   (lambda (p table &optional _pred req &rest _)
                     (setq prompt p
                           required req
                           candidates (all-completions "" table))
                     "Reifikacja"))
                  ((symbol-function 'read-string) (lambda (&rest _) "u Lukácsa")))
          (my/gl-test--at-word "" (my/glossary-lookup '(4))))
        (should (equal prompt "Add a sense to term: "))
        (should required)
        (should (= (length candidates) 3))
        (should-not (seq-find (lambda (c) (string-match-p "Notatki" c)) candidates))
        (my/gl-test--finish "Uprzedmiotowienie.")
        (should (string-match-p "^\\* Reifikacja\n+\\*\\* u Lukácsa\nUprzedmiotowienie\\."
                                (my/gl-test--file-text glossary)))))))

(ert-deftest my/gl-test-sense-never-adds-term ()
  "With C-u, text that is no term adds nothing: no capture, no new term.
Until 2026-12-12e \"u Marksa\" typed there became a term of its own."
  (my/gl-test--with-notes
    (save-window-excursion
      (my/gl-test--answering '(:term "u Marksa" :sense "u Marksa")
        (should-error (my/gl-test--at-word "" (my/glossary-lookup '(4)))
                      :type 'user-error))
      (should-not (my/gl-test--capture-buffer))
      (should-not (string-match-p "u Marksa\n\\'" (my/gl-test--file-text glossary)))
      (should (equal (my/gl-test--file-text glossary) my/gl-test-glossary)))))

(ert-deftest my/gl-test-sense-term-at-point ()
  "With C-u and a term's alias at point, that term is taken with no prompt."
  (my/gl-test--with-notes
    (save-window-excursion
      (cl-letf (((symbol-function 'completing-read)
                 (lambda (&rest _) (error "No prompt expected")))
                ((symbol-function 'read-string) (lambda (&rest _) "u Hegla")))
        (my/gl-test--at-word "Entfremdung" (my/glossary-lookup '(4))))
      (my/gl-test--finish "Duch.")
      (should (string-match-p "Praca wyobcowana\\.\n+\\*\\* u Hegla\nDuch\\."
                              (my/gl-test--file-text glossary))))))

(ert-deftest my/gl-test-add-sense-refused ()
  "A sense is not added to a concept note, nor without a name; with no
term in the glossary, C-u says so."
  (my/gl-test--with-notes
    (save-window-excursion
      (should-error (my/glossary-add-sense (my/gl-test--entry "Alienacja" 'note))
                    :type 'user-error)
      (my/gl-test--answering '(:term "Reifikacja" :sense "  ")
        (should-error (my/gl-test--at-word "" (my/glossary-lookup '(4)))
                      :type 'user-error))
      (should-not (my/gl-test--capture-buffer))
      (let ((my/glossary-keyword "nothing-has-it"))
        (should-error (my/gl-test--at-word "" (my/glossary-lookup '(4)))
                      :type 'user-error)))))

;; ============================================================
;; A TERM AT RANDOM
;; ============================================================

(defun my/gl-test--shown ()
  "Return (SOURCE . TITLE) of the entry in the glossary's window."
  (with-current-buffer my/glossary--buffer-name
    (cons (plist-get my/glossary--entry :source) (plist-get my/glossary--entry :title))))

(ert-deftest my/gl-test-random-goes-round ()
  "Five entries drawn five times are five different ones, notes among
them; the sixth starts again, never with the one just shown."
  (my/gl-test--with-notes
    (save-window-excursion
      (dotimes (_ 5)
        (let ((my/glossary--drawn nil) seen)
          (dotimes (_ 5)
            (my/glossary-random)
            (push (my/gl-test--shown) seen))
          (should (= (length (seq-uniq seen)) 5))
          (should (seq-find (lambda (s) (eq (car s) 'note)) seen))
          (my/glossary-random)
          (should-not (equal (my/gl-test--shown) (car seen))))))))

(ert-deftest my/gl-test-random-single-entry ()
  "A glossary of one term shows it each time."
  (let ((my/glossary--drawn nil)
        (entry '(:source glossary :title "Jedyny" :file "/x.org")))
    (should (eq (my/glossary--draw (list entry)) entry))
    (should (eq (my/glossary--draw (list entry)) entry))))

(ert-deftest my/gl-test-random-empty ()
  "Without any term it says so."
  (cl-letf (((symbol-function 'my/glossary-entries) #'ignore))
    (should-error (my/glossary-random) :type 'user-error)))

(ert-deftest my/gl-test-random-next-from-the-window ()
  "n in the window shows another entry in the only glossary window, point
in it even when showing a term leaves point in the text; q goes back to
the text."
  (my/gl-test--with-notes
    (save-window-excursion
      (delete-other-windows)
      (let ((my/glossary-select-window nil)
            (my/glossary--drawn nil)
            (origin (selected-window)))
        (my/glossary-random)
        (should (eq (selected-window) origin))
        (let ((before (my/gl-test--shown)))
          (select-window (my/gl-test--window))
          (set-buffer (window-buffer))
          (should (eq (key-binding "n") 'my/glossary-random))
          (call-interactively (key-binding "n"))
          (should-not (equal (my/gl-test--shown) before)))
        (should (eq (selected-window) (my/gl-test--window)))
        (should (= (count-windows) 2))
        (my/glossary-close)
        (should (eq (selected-window) origin))))))

(ert-deftest my/gl-test-idea-linked-to-the-entry ()
  "i captures an idea whose link is to the term, by its CUSTOM_ID once
kept, or to the concept note; the entry stays shown."
  (my/test-load-modules "205-notes" "306-capture")
  (my/gl-test--with-notes
    (let ((my-journal-captures (expand-file-name "journal/captures.org" notes))
          (org-capture-templates nil))
      (my/capture--register-template)
      (dolist (case '(("Wartość dodatkowa" glossary
                       "denote:20260101T100000::#[^]]+\\]\\[Słownik pojęć::Wartość dodatkowa\\]")
                      ("Reifikacja" note
                       "denote:20260103T100000\\]\\[Reifikacja\\]")))
        (save-window-excursion
          (my/glossary-show (my/gl-test--entry (car case) (nth 1 case)))
          (should (eq (key-binding "i") 'my/glossary-idea))
          (cl-letf (((symbol-function 'my/capture--read-keep-source) #'always)
                    ((symbol-function 'my/capture--ask-target) #'ignore))
            (call-interactively (key-binding "i"))
            ;; As the command loop does after a command.
            (set-buffer (window-buffer))
            (should (bound-and-true-p org-capture-mode))
            (insert "Myśl.")
            (should (get-buffer my/glossary--buffer-name))
            (org-capture-finalize))
          (my/glossary-close))
        (with-temp-buffer
          (insert-file-contents my-journal-captures)
          (goto-char (point-max))
          (should (re-search-backward "^:SOURCE: +\\(.+\\)$" nil t))
          (should (string-match-p (nth 2 case) (match-string 1)))
          (should (search-forward "Myśl." nil t)))))))

(ert-deftest my/gl-test-idea-without-capture ()
  "Without 306-capture.el i says that there is no Ideas capture."
  (cl-letf (((symbol-function 'my/capture-idea) nil))
    (should-error (my/glossary-idea) :type 'user-error)))

;; ============================================================
;; SWITCH, KEY AND MENU
;; ============================================================

(defun my/gl-test--suffix-command (menu key)
  "Return the command KEY runs in MENU, whatever the shape of the suffix
in the transient version installed (see test-notes-search.el)."
  (cadr (memq :command (flatten-tree (append (transient-get-suffix menu key) nil)))))

(ert-deftest my/gl-test-menu-and-key ()
  "C-c i and g after L in the Create menu run the lookup; the Find
menu no longer has it (moved 2026-12-14g)."
  (skip-unless (fboundp 'my/notes-create-menu))
  (should (eq (global-key-binding (kbd "C-c i")) 'my/glossary-lookup))
  (should (eq (my/gl-test--suffix-command 'my/notes-create-menu "g") 'my/glossary-lookup))
  (let ((keys (my/transient--layout-keys 'my/notes-create-menu)))
    (should (< (seq-position keys "L") (seq-position keys "g"))))
  (should-not (ignore-errors (transient-get-suffix 'my/notes-find-menu "p"))))

(ert-deftest my/gl-test-switch ()
  "Off: no key, no menu entry, an entry shown is closed.  On: both back."
  (skip-unless (fboundp 'my/notes-create-menu))
  (my/gl-test--with-notes
    (save-window-excursion
      (unwind-protect
          (progn
            (my/glossary-show (my/gl-test--entry "Alienacja" 'glossary))
            (my/glossary-mode -1)
            (should-not (get-buffer my/glossary--buffer-name))
            (should-not (eq (global-key-binding (kbd "C-c i")) 'my/glossary-lookup))
            (should-not (ignore-errors (transient-get-suffix 'my/notes-create-menu "g")))
            (should-not (ignore-errors (transient-get-suffix 'my/notes-find-menu "R")))
            (my/glossary-mode 1)
            (should (eq (global-key-binding (kbd "C-c i")) 'my/glossary-lookup))
            (should (eq (my/gl-test--suffix-command 'my/notes-create-menu "g")
                        'my/glossary-lookup))
            (should (eq (my/gl-test--suffix-command 'my/notes-find-menu "R")
                        'my/glossary-random)))
        (my/glossary-mode 1)))))

(defvar my/gl-test--calls nil
  "Prefix arguments the lookup was called with, newest first.")

(defun my/gl-test--record-call (&rest _)
  "Stand in for the lookup: note the prefix argument it got."
  (interactive)
  (push current-prefix-arg my/gl-test--calls))

(ert-deftest my/gl-test-create-menu-keys ()
  "Typed through the Create menu: g runs the lookup without a prefix,
C-u g (C-u inside the menu) with one -- the new sense of a term.
205-notes is loaded for the other commands of the menu: transient
refuses to open a menu with an undefined command in it."
  (my/test-load-modules "205-notes")
  (skip-unless (fboundp 'my/notes-create-menu))
  (setq my/gl-test--calls nil)
  (let ((record #'my/gl-test--record-call))
    (advice-add 'my/glossary-lookup :override record)
    (unwind-protect
        (with-temp-buffer
          ;; Keys go to the buffer of the selected window.
          (switch-to-buffer (current-buffer))
          (let ((map (make-sparse-keymap)))
            (define-key map (kbd "C-c z") #'my/notes-create-menu)
            (use-local-map map)
            (execute-kbd-macro (kbd "C-c z g"))
            (execute-kbd-macro (kbd "C-c z C-u g"))))
      (advice-remove 'my/glossary-lookup record))
    (should (equal my/gl-test--calls '((4) nil)))))

(provide 'test-glossary)
;;; test-glossary.el ends here
