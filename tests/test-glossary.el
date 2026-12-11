;;; test-glossary.el --- ERT tests for the glossary of 451-glossary -*- lexical-binding: t; -*-

;; Tests: 451-glossary

;;; Commentary:

;; 451-glossary.el reads the terms of the glossary note (keyword
;; `slownik') and the concept notes (keyword `pojęcie'), offers them in
;; one prompt grouped by source, and shows the one chosen in a side
;; window.  These tests write a small glossary and two concept notes in
;; a temporary notes folder and check: what is read from them (titles,
;; aliases, tags, the first sentence of the definition), the
;; candidates (unique, grouped, annotated), the word at point and its
;; shortening, an exact term or alias shown with no prompt, the window
;; (narrowed to the entry, read only, the source in its header, closed
;; with its buffer), editing through it, and the switch with its key and
;; menu entry.  The prompt is answered by replacing `completing-read'
;; (TESTING.org, rule 13).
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
(my/test-load-modules "212-transient" "451-glossary")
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
                     "docu/20260101T100000--slownik-pojec__docu_slownik.org" notes))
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

(ert-deftest my/gl-test-command-not-found ()
  "A term that is not there opens nothing and says so."
  (my/gl-test--with-notes
    (save-window-excursion
      (let (said)
        (cl-letf (((symbol-function 'completing-read) (lambda (&rest _) "habitus"))
                  ((symbol-function 'message)
                   (lambda (format &rest args) (setq said (apply #'format format args)))))
          (my/gl-test--at-word "" (my/glossary-lookup)))
        (should (equal said "Not in the glossary: habitus"))
        (should-not (my/gl-test--window))))))

(ert-deftest my/gl-test-command-no-glossary ()
  "Without a glossary and without concept notes the command says why."
  (let* ((notes (file-name-as-directory (make-temp-file "mypks-glossary-" t)))
         (my-notes-dir notes)
         (denote-directory notes))
    (unwind-protect
        (should-error (my/glossary-lookup) :type 'user-error)
      (delete-directory notes t))))

;; ============================================================
;; SWITCH, KEY AND MENU
;; ============================================================

(defun my/gl-test--suffix-command (menu key)
  "Return the command KEY runs in MENU, whatever the shape of the suffix
in the transient version installed (see test-notes-search.el)."
  (cadr (memq :command (flatten-tree (append (transient-get-suffix menu key) nil)))))

(ert-deftest my/gl-test-menu-and-key ()
  "C-c i and p after b in the Find menu run the lookup."
  (skip-unless (fboundp 'my/notes-find-menu))
  (should (eq (global-key-binding (kbd "C-c i")) 'my/glossary-lookup))
  (should (eq (my/gl-test--suffix-command 'my/notes-find-menu "p") 'my/glossary-lookup))
  (let ((keys (my/transient--layout-keys 'my/notes-find-menu)))
    (should (< (seq-position keys "b") (seq-position keys "p")))))

(ert-deftest my/gl-test-switch ()
  "Off: no key, no menu entry, an entry shown is closed.  On: both back."
  (skip-unless (fboundp 'my/notes-find-menu))
  (my/gl-test--with-notes
    (save-window-excursion
      (unwind-protect
          (progn
            (my/glossary-show (my/gl-test--entry "Alienacja" 'glossary))
            (my/glossary-mode -1)
            (should-not (get-buffer my/glossary--buffer-name))
            (should-not (eq (global-key-binding (kbd "C-c i")) 'my/glossary-lookup))
            (should-not (ignore-errors (transient-get-suffix 'my/notes-find-menu "p")))
            (my/glossary-mode 1)
            (should (eq (global-key-binding (kbd "C-c i")) 'my/glossary-lookup))
            (should (eq (my/gl-test--suffix-command 'my/notes-find-menu "p")
                        'my/glossary-lookup)))
        (my/glossary-mode 1)))))

(provide 'test-glossary)
;;; test-glossary.el ends here
