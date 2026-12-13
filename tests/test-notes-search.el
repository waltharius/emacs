;;; test-notes-search.el --- ERT tests for 341-notes-search -*- lexical-binding: t; -*-

;; Tests: 341-notes-search

;;; Commentary:
;; Everything in 341-notes-search.el that is a pure function: the
;; tokeniser, the date grammar, the glob list it produces, the
;; translation of a query into consult input, and the regexps the
;; file-name selectors build.
;;
;;   emacs -Q --batch --eval '(package-initialize)' -l ert \
;;     -l tests/test-notes-search.el -f ert-run-tests-batch-and-exit
;;
;; or all tests at once: hooks/check-all.  The module is loaded by
;; tests/helper.el, in a sandbox.
;;
;; No processes, no minibuffer: `my/notes-grep' and
;; `my/notes-find-by-name' are covered only by the menu test at the end.
;; `my/notes-link-from-search' (2026-12-06f) is tested with notes in a
;; temporary folder, the search itself answered by advice on
;; `my/notes-search--pick-location' (TESTING.org, rule 13): what is
;; tested is what is done with the line chosen.

;;; Code:

(require 'ert)
(require 'seq)
(require 'cl-lib)

(load (expand-file-name "helper" (file-name-directory (or load-file-name buffer-file-name)))
      nil t)
(my/test-load-modules "204-denote" "212-transient" "341-notes-search")
;; Consult, for the tests of where the search looks.  The workflow
;; installs it (tests/ci-packages.el); without it, locally, they skip.
(require 'consult nil t)

;; ============================================================
;; TOKENISER
;; ============================================================

(ert-deftest my/ns-test-tokenize-words ()
  "Bare words come back one token each."
  (should (equal (my/notes-search--tokenize "kot pies")
                 '((word . "kot") (word . "pies")))))

(ert-deftest my/ns-test-tokenize-phrase ()
  "A quoted group stays one token, and loses its quotes."
  (should (equal (my/notes-search--tokenize "\"wspolnie z innymi\" kot")
                 '((phrase . "wspolnie z innymi") (word . "kot")))))

(ert-deftest my/ns-test-tokenize-unterminated-quote ()
  "A quote with no closing quote runs to the end instead of signalling."
  (should (equal (my/notes-search--tokenize "\"kot pies")
                 '((phrase . "kot pies")))))

(ert-deftest my/ns-test-tokenize-empty-phrase ()
  "An empty pair of quotes contributes nothing."
  (should (equal (my/notes-search--tokenize "\"\" kot") '((word . "kot")))))

;; ============================================================
;; DATE GRAMMAR
;; ============================================================

(ert-deftest my/ns-test-parse-point-bare-year ()
  "A bare year means January at the start of a range and December at its end."
  (should (= (my/notes-search--parse-point "2014" 'start) 201401))
  (should (= (my/notes-search--parse-point "2014" 'end) 201412)))

(ert-deftest my/ns-test-parse-point-month-forms ()
  "YYYY-MM and YYYYMM are the same date."
  (should (= (my/notes-search--parse-point "2014-05" 'start) 201405))
  (should (= (my/notes-search--parse-point "201405" 'end) 201405)))

(ert-deftest my/ns-test-parse-point-rejects-nonsense ()
  "A month outside 1-12, or anything that is not a date, is an error."
  (should-error (my/notes-search--parse-point "2014-13" 'start))
  (should-error (my/notes-search--parse-point "wczoraj" 'start)))

(ert-deftest my/ns-test-parse-range-forms ()
  "Every accepted range spelling, including the two exclusive ones."
  (should (equal (my/notes-search--parse-range "2014") '(201401 . 201412)))
  (should (equal (my/notes-search--parse-range "2012-01..2015-05")
                 '(201201 . 201505)))
  (should (equal (my/notes-search--parse-range "<2015") '(nil . 201412)))
  (should (equal (my/notes-search--parse-range "<=2015") '(nil . 201512)))
  (should (equal (my/notes-search--parse-range ">=2012-03") '(201203 . nil)))
  (should (equal (my/notes-search--parse-range ">2012") '(201301 . nil))))

(ert-deftest my/ns-test-merge-range-intersects ()
  "Two directives narrow each other rather than replacing."
  (should (equal (my/notes-search--merge-range '(201201 . 201512)
                                               '(201301 . 201412))
                 '(201301 . 201412)))
  (should (equal (my/notes-search--merge-range nil '(201301 . nil))
                 '(201301 . nil))))

;; ============================================================
;; GLOBS
;; ============================================================

(ert-deftest my/ns-test-globs-whole-years ()
  "A range of whole years costs one glob per year."
  (should (equal (my/notes-search--date-globs '(201201 . 201412))
                 '("2012*" "2013*" "2014*"))))

(ert-deftest my/ns-test-globs-partial-years ()
  "A partial year is expanded month by month, the whole ones are not."
  (should (equal (my/notes-search--date-globs '(201211 . 201402))
                 '("201211*" "201212*" "2013*" "201401*" "201402*"))))

(ert-deftest my/ns-test-globs-single-month ()
  "One month, one glob."
  (should (equal (my/notes-search--date-globs '(201405 . 201405))
                 '("201405*"))))

(ert-deftest my/ns-test-globs-open-lower-bound ()
  "An open lower bound starts at `my/notes-search-earliest-year'."
  (let ((my/notes-search-earliest-year 2013))
    (should (equal (my/notes-search--date-globs '(nil . 201412))
                   '("2013*" "2014*")))))

(ert-deftest my/ns-test-globs-refuse-absurd-range ()
  "A range wide enough to be a typo is refused rather than run."
  (let ((my/notes-search-earliest-year 1000)
        (my/notes-search-max-globs 10))
    (should-error (my/notes-search--date-globs '(nil . 201412)))))

(ert-deftest my/ns-test-globs-reject-inverted-range ()
  "A range whose end precedes its start is an error, not an empty result."
  (should-error (my/notes-search--date-globs '(201501 . 201201))))

(ert-deftest my/ns-test-globs-nil-range ()
  "No date directive means no file filter at all."
  (should (null (my/notes-search--date-globs nil))))

;; ============================================================
;; QUERY TRANSLATION
;; ============================================================

(ert-deftest my/ns-test-parse-plain-words ()
  "Unquoted words are passed through untouched, so regexps still work."
  (let ((parsed (my/notes-search-parse "kot.*pies dom")))
    (should (equal (plist-get parsed :pattern) "kot.*pies dom"))
    (should (null (plist-get parsed :range)))))

(ert-deftest my/ns-test-parse-phrase-is-literal ()
  "A phrase keeps its spaces as one pattern and loses its regexp meaning."
  (should (equal (plist-get (my/notes-search-parse "\"a.b c\"") :pattern)
                 "a\\.b\\ c")))

(ert-deftest my/ns-test-parse-date-is-removed-from-pattern ()
  "A date directive filters files; it is not a word to search for."
  (let ((parsed (my/notes-search-parse "kot date:2012..2015")))
    (should (equal (plist-get parsed :pattern) "kot"))
    (should (equal (plist-get parsed :range) '(201201 . 201512)))))

(ert-deftest my/ns-test-parse-from-to-pair ()
  "`from:' and `to:' are the two halves of a range."
  (should (equal (plist-get (my/notes-search-parse "from:2012 to:2015-05") :range)
                 '(201201 . 201505))))

(ert-deftest my/ns-test-parse-date-only ()
  "A query that is nothing but a date leaves the pattern empty."
  (let ((parsed (my/notes-search-parse "date:2014")))
    (should (null (plist-get parsed :pattern)))
    (should (equal (plist-get parsed :range) '(201401 . 201412)))))

(ert-deftest my/ns-test-parse-protects-leading-dash ()
  "A term starting with a dash is escaped, or consult would read it as a flag."
  (should (equal (plist-get (my/notes-search-parse "-kot") :pattern) "\\-kot")))

;; ============================================================
;; BACK END ARGUMENTS
;; ============================================================

(ert-deftest my/ns-test-file-args-ripgrep ()
  "Ripgrep gets one -g per glob, and the dot-directory exclusion last."
  (should (equal (my/notes-search--file-args '("2012*" "2013*") t)
                 '("-g" "2012*" "-g" "2013*" "-g" "!.*"))))

(ert-deftest my/ns-test-file-args-grep ()
  "Grep gets --include per glob, plus the dot-directory exclusion."
  (should (equal (my/notes-search--file-args '("2012*") nil)
                 '("--include=2012*" "--exclude-dir=.?*"))))

(ert-deftest my/ns-test-file-args-without-globs ()
  "With no date filter, only the exclusion is added."
  (should (equal (my/notes-search--file-args nil t) '("-g" "!.*")))
  (should (equal (my/notes-search--file-args nil nil) '("--exclude-dir=.?*"))))

(ert-deftest my/ns-test-grep-fallback-finds-from-the-start-directory ()
  "The grep arguments, run as consult runs them -- recursively on `.' --
find a note and leave a dot folder out.  Until 2026-10-28
`--exclude-dir=.*' excluded `.' itself, so the fallback (no ripgrep, or
`my/notes-search-prefer-ripgrep' nil) found nothing."
  (skip-unless (executable-find "grep"))
  (let* ((root (file-name-as-directory (make-temp-file "mypks-grep-" t)))
         (default-directory root))
    (unwind-protect
        (progn
          (make-directory (expand-file-name ".snapshots/2026" root) t)
          (with-temp-file (expand-file-name "20260101T000000--kot__pks.org" root)
            (insert "kot w notatce\n"))
          (with-temp-file (expand-file-name ".snapshots/2026/kot.org" root)
            (insert "kot w migawce\n"))
          (with-temp-buffer
            (let ((status (apply #'call-process "grep" nil t nil
                                 (append (list "-r" "-n" "--null" "-e" "kot")
                                         (my/notes-search--file-args nil nil)
                                         (list ".")))))
              (should (eq status 0))
              (should (string-match-p "kot w notatce" (buffer-string)))
              (should-not (string-match-p "migawce" (buffer-string))))))
      (delete-directory root t))))

;; ============================================================
;; WHERE THE SEARCH LOOKS: SILOS (g) OR THE WHOLE FOLDER (G)
;; ============================================================

(defmacro my/ns-test--with-silo-tree (&rest body)
  "Run BODY in a notes root with three silo folders and an inbox.
The silo docu is switched off.  `calls' collects (PATHS PATTERN ARGS
DEFAULT-DIRECTORY) of each consult call, consult replaced."
  (declare (indent 0))
  `(let* ((root (file-name-as-directory (make-temp-file "mypks-grep-" t)))
          (my-notes-dir root)
          (my/silos '((journal :directory "journal/" :role journal)
                      (pks :directory "pks/" :role notes)
                      (docu :directory "docu/" :role docs :disabled t)))
          (my/notes-search-prefer-ripgrep t)
          (calls nil))
     (dolist (dir '("journal" "pks" "docu" "inbox"))
       (make-directory (expand-file-name dir root) t))
     (cl-letf (((symbol-function 'my/notes-search--use-ripgrep-p) (lambda () t))
               ((symbol-function 'consult-grep) #'ignore)
               ((symbol-function 'consult-ripgrep)
                (lambda (paths pattern)
                  (push (list paths pattern consult-ripgrep-args default-directory)
                        calls))))
       (unwind-protect
           (progn ,@body)
         (delete-directory root t)))))

(ert-deftest my/ns-test-grep-silos-only ()
  "g searches the silos switched on, from the notes root; the date filter
and the dot-folder exclusion stay."
  (skip-unless (featurep 'consult))
  (my/ns-test--with-silo-tree
    (my/notes-grep "kant date:2014")
    (pcase-let ((`(,paths ,pattern ,args ,dir) (car calls)))
      (should (equal (sort (mapcar #'file-name-nondirectory
                                   (mapcar #'directory-file-name paths))
                           #'string<)
                     '("journal" "pks")))
      (should (equal pattern "kant"))
      (should (member "2014*" args))
      (should (member "!.*" args))
      (should (equal dir root)))))

(ert-deftest my/ns-test-grep-full-whole-folder ()
  "G searches the whole notes folder, inbox and switched-off silos with it,
with the same query language."
  (skip-unless (featurep 'consult))
  (my/ns-test--with-silo-tree
    (my/notes-grep-full "\"imperatyw kategoryczny\" from:2020-03")
    (pcase-let ((`(,paths ,pattern ,args ,_dir) (car calls)))
      (should (equal paths root))
      (should (equal pattern "imperatyw\\ kategoryczny"))
      (should (member "202003*" args))
      (should (member "!.*" args)))))

(ert-deftest my/ns-test-grep-silos-missing-folders ()
  "A silo whose folder is missing is left out; none at all is an error."
  (skip-unless (featurep 'consult))
  (my/ns-test--with-silo-tree
    (delete-directory (expand-file-name "pks" root))
    (my/notes-grep "kant")
    (should (equal (mapcar #'directory-file-name (car (car calls)))
                   (list (directory-file-name (expand-file-name "journal" root)))))
    (delete-directory (expand-file-name "journal" root))
    (should-error (my/notes-grep "kant") :type 'user-error)))

(ert-deftest my/ns-test-grep-menu-keys ()
  "Find menu: g the silos, then G the whole folder, then n."
  (skip-unless (fboundp 'my/notes-find-menu))
  (let ((keys (my/transient--layout-keys 'my/notes-find-menu)))
    (should (< (seq-position keys "g") (seq-position keys "G")
               (seq-position keys "n")))))

;; ============================================================
;; FILE-NAME SELECTORS
;; ============================================================

(ert-deftest my/ns-test-name-regexp-title ()
  "A title selector is anchored on the title separator and stops at keywords."
  (let ((regexps (my/notes-search--name-regexps "title:kant")))
    (should (= (length regexps) 1))
    (should (string-match-p (car regexps)
                            "20140101T000000--kant-i-krytyka__filozofia.org"))
    (should-not (string-match-p (car regexps)
                                "20140101T000000--krytyka__kant.org"))))

(ert-deftest my/ns-test-name-regexp-tag ()
  "A tag selector matches a whole keyword, in any position."
  (let ((regexps (my/notes-search--name-regexps "tag:praca")))
    (should (string-match-p (car regexps)
                            "20140101T000000--tytul__praca.org"))
    (should (string-match-p (car regexps)
                            "20140101T000000--tytul__bhp_praca_emacs.org"))
    (should-not (string-match-p (car regexps)
                                "20140101T000000--tytul__pracownia.org"))))

(ert-deftest my/ns-test-name-regexps-are-anded ()
  "Two selectors produce two regexps, both of which have to match."
  (should (= (length (my/notes-search--name-regexps "title:kant tag:filozofia"))
             2)))

(ert-deftest my/ns-test-name-regexp-bare-term ()
  "A term with no selector matches anywhere in the file name."
  (let ((regexps (my/notes-search--name-regexps "krytyka")))
    (should (string-match-p (car regexps)
                            "20140101T000000--kant-i-krytyka__x.org"))))

;; ============================================================
;; MENU
;; ============================================================

(defun my/ns-test--suffix-command (menu key)
  "Return the command KEY runs in MENU.
The shape of a suffix depends on the version of transient: (CLASS LEVEL
PLIST) in the one built into Emacs 29, (CLASS . PLIST) in transient
0.13, a vector in others.  The value after :command, wherever it is.
\(Until 2026-10-20 only the first shape was read, and the test failed
with transient 0.13 on the owner's machine.)"
  (cadr (memq :command (flatten-tree (append (transient-get-suffix menu key) nil)))))

(ert-deftest my/ns-test-menu-entries-present ()
  "The Find menu carries the new commands after the module loads.
Skipped until 2026-10-20 -- the sandbox did not load the menus -- and
wrong all along: it read the third element of the suffix as the
command.  Found when the skip was made to count (hooks/check-all)."
  (skip-unless (fboundp 'my/notes-find-menu))
  (should (eq (my/ns-test--suffix-command 'my/notes-find-menu "g") 'my/notes-grep))
  (should (transient-get-suffix 'my/notes-find-menu "n")))

(ert-deftest my/ns-test-insert-menu-link-from-search ()
  "Insert → l s runs the link from a search, after l h."
  (skip-unless (fboundp 'my/notes-insert-menu))
  (should (eq (my/ns-test--suffix-command 'my/notes-insert-menu "ls")
              'my/notes-link-from-search))
  (let ((keys (my/transient--layout-keys 'my/notes-insert-menu)))
    (should (< (seq-position keys "lh") (seq-position keys "ls")))))

;; ============================================================
;; LINK FROM A SEARCH  (2026-12-06f)
;; ============================================================

(defvar my/ns-test--chosen nil
  "What the stubbed search chooses: (FILE . TEXT ON THE LINE), or nil.")

(defun my/ns-test--pick (&rest _)
  "Stand in for the search: open the file of `my/ns-test--chosen' as
consult does and return a marker at its line, or nil."
  (when my/ns-test--chosen
    (with-current-buffer (find-file-noselect (car my/ns-test--chosen))
      (goto-char (point-min))
      (search-forward (cdr my/ns-test--chosen))
      (copy-marker (line-beginning-position)))))

(defmacro my/ns-test-with-notes (&rest body)
  "Run BODY with `source' and `target', two Org notes in a fresh folder.
The target has a line above its first heading and one under \"Kant\"."
  (declare (indent 0))
  `(let* ((dir (file-name-as-directory (make-temp-file "my-ns-notes" t)))
          (denote-directory dir)
          (source (expand-file-name "20260101T100000--zrodlo__test.org" dir))
          (target (expand-file-name "20260102T100000--cel__test.org" dir)))
     (with-temp-file source
       (insert "#+title: Zrodlo\n#+identifier: 20260101T100000\n\nZobacz \n"))
     (with-temp-file target
       (insert "#+title: Cel\n#+identifier: 20260102T100000\n\nWstep przed naglowkiem.\n\n* Kant\nImperatyw kategoryczny.\n"))
     (advice-add 'my/notes-search--pick-location :override #'my/ns-test--pick)
     (unwind-protect
         (progn ,@body)
       (advice-remove 'my/notes-search--pick-location #'my/ns-test--pick)
       (dolist (file (list source target))
         (when-let* ((buffer (get-file-buffer file)))
           (with-current-buffer buffer (set-buffer-modified-p nil))
           (kill-buffer buffer)))
       (delete-directory dir t))))

(defun my/ns-test--link-in (source)
  "Run the command in SOURCE at the end of its text; return that text."
  (with-current-buffer (find-file-noselect source)
    (goto-char (point-max))
    (my/notes-link-from-search "kategoryczny")
    (buffer-string)))

(defun my/ns-test--file-text (file)
  "Return the text of FILE on disk."
  (with-temp-buffer (insert-file-contents file) (buffer-string)))

(ert-deftest my/ns-test-link-from-search-heading ()
  "A line under a heading: a link to the heading by its CUSTOM_ID, written
into the target note and saved; the note, not open before, is closed."
  (my/ns-test-with-notes
    (setq my/ns-test--chosen (cons target "Imperatyw"))
    (let ((text (my/ns-test--link-in source)))
      (should (string-match "\\[\\[denote:20260102T100000::#\\(h:[^]]+\\)\\]\\[Cel::Kant\\]\\]" text))
      (should (string-search (concat ":CUSTOM_ID: " (match-string 1 text))
                             (my/ns-test--file-text target)))
      (should-not (get-file-buffer target)))))

(ert-deftest my/ns-test-link-from-search-above-heading ()
  "A line above the first heading: a link to the note, nothing written
into it."
  (my/ns-test-with-notes
    (setq my/ns-test--chosen (cons target "Wstep"))
    (let ((text (my/ns-test--link-in source)))
      (should (string-search "[[denote:20260102T100000][Cel]]" text))
      (should-not (string-search "CUSTOM_ID" (my/ns-test--file-text target))))))

(ert-deftest my/ns-test-link-from-search-nothing-chosen ()
  "No line chosen: an error saying so, and the note is left as it was."
  (my/ns-test-with-notes
    (setq my/ns-test--chosen nil)
    (with-current-buffer (find-file-noselect source)
      (let ((before (buffer-string)))
        (goto-char (point-max))
        (should-error (my/notes-link-from-search "nic") :type 'user-error)
        (should (equal before (buffer-string)))))))

(ert-deftest my/ns-test-link-from-search-region ()
  "A selected region becomes the description and gives way to the link."
  (my/ns-test-with-notes
    (setq my/ns-test--chosen (cons target "Imperatyw"))
    (with-current-buffer (find-file-noselect source)
      (goto-char (point-min))
      (search-forward "Zobacz")
      (set-mark (match-beginning 0))
      (activate-mark)
      (let ((transient-mark-mode t))
        (my/notes-link-from-search "kategoryczny"))
      (should (string-match-p "\\[\\[denote:20260102T100000::#h:[^]]+\\]\\[Zobacz\\]\\]"
                              (buffer-string)))
      (should-not (string-search "\nZobacz " (buffer-string))))))

(ert-deftest my/ns-test-pick-location-nothing-chosen ()
  "When the search returns without moving point, nothing was chosen."
  (with-temp-buffer
    (insert "abc")
    (advice-add 'my/notes-grep :override #'ignore '((name . my/ns-test--no-jump)))
    (unwind-protect
        (should-not (my/notes-search--pick-location "x"))
      (advice-remove 'my/notes-grep 'my/ns-test--no-jump))))

(provide 'test-notes-search)
;;; test-notes-search.el ends here
