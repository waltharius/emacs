;;; test-menu-search.el --- ERT tests for 253-menu-search -*- lexical-binding: t; -*-

;; Tests: 253-menu-search 212-transient

;;; Commentary:

;; Every module of init.el's list is loaded, so that the menus are the
;; real ones: the tests of the lines are the check that an entry a module
;; adds can be found.  They fail for a module whose command does not say
;; in the first line of its documentation what it does, and for a menu
;; no entry leads to.
;;
;;   emacs -Q --batch --eval '(package-initialize)' -l ert \
;;     -l tests/test-menu-search.el -f ert-run-tests-batch-and-exit
;;
;; or all tests at once: hooks/check-all.

;;; Code:

(require 'ert)
(require 'cl-lib)
(require 'seq)

(load (expand-file-name "weekly/lib" (file-name-directory (or load-file-name buffer-file-name)))
      nil t)
(my/weekly-start)
(my/modules-load (my/weekly-modules))

(defun my/ms-test--find (&rest words)
  "Return the commands whose line holds every one of WORDS, in any order."
  (let ((case-fold-search t))
    (delq nil
          (mapcar (lambda (line)
                    (and (seq-every-p (lambda (w) (string-match-p (regexp-quote w) (car line)))
                                      words)
                         (plist-get (cdr line) :command)))
                  (my/menu-search--lines 'my/notes-menu)))))

(defun my/ms-test--entry (command)
  "Return the entry of COMMAND."
  (seq-find (lambda (e) (eq (plist-get e :command) command))
            (my/menu-search--entries 'my/notes-menu)))

;; ============================================================
;; EVERY MODULE
;; ============================================================

(ert-deftest my/ms-test-every-module-loaded ()
  "The tests below speak of every module: none was left out."
  (should-not my/modules--skipped))

(ert-deftest my/ms-test-every-menu-reached ()
  "Every menu of this configuration is under the notes menu, as found.
A menu opened by a command other than itself is reached through the
property `my/menu-opens' of that command."
  (let ((reached (list 'my/notes-menu))
        (missing nil))
    (dolist (entry (my/menu-search--entries 'my/notes-menu))
      (push (plist-get entry :command) reached)
      (push (get (plist-get entry :command) 'my/menu-opens) reached))
    (mapatoms (lambda (s)
                (when (and (get s 'transient--layout)
                           (string-prefix-p "my/" (symbol-name s))
                           (not (memq s reached)))
                  (push s missing))))
    (should-not missing)))

(ert-deftest my/ms-test-every-entry-says-what-it-does ()
  "Every command of this configuration in a menu can be found by words.
The first line of its documentation has three words or more; a submenu
is exempt, its entries being found themselves."
  (let ((entries (my/menu-search--entries 'my/notes-menu))
        (mute nil))
    (should (> (length entries) 200))
    (dolist (entry entries)
      (let ((command (plist-get entry :command)))
        (when (and (string-prefix-p "my/" (symbol-name command))
                   (not (get command 'transient--layout))
                   (< (length (split-string (my/menu-search--doc command) "[^[:alnum:]]+" t))
                      3))
          (push command mute))
        ;; The name of a command as a label: there was none to show.
        (when (equal (plist-get entry :label) (symbol-name command))
          (push command mute))))
    (should-not mute)))

;; ============================================================
;; FINDING
;; ============================================================

(ert-deftest my/ms-test-move-between-silos ()
  "The example the module was made for: the label says \"Change silo\"."
  (should (memq 'my/denote-move-to-silo (my/ms-test--find "move" "silo")))
  (should (memq 'my/denote-move-to-silo (my/ms-test--find "silo" "note" "move")))
  (should (equal (plist-get (my/ms-test--entry 'my/denote-move-to-silo) :keys) '("d" "c"))))

(ert-deftest my/ms-test-line ()
  "A line gives the whole key, the menus, the column and the label."
  (let ((line (car (seq-find (lambda (l) (eq (plist-get (cdr l) :command)
                                             'my/link-titles-refresh-note))
                             (my/menu-search--lines 'my/notes-menu)))))
    (should (string-prefix-p "C-c n d t " line))
    (should (string-match-p "Document › Link titles: This note" line))))

(ert-deftest my/ms-test-lines-differ ()
  "No two lines are the same: the line chosen is what finds the entry."
  (let ((lines (mapcar #'car (my/menu-search--lines 'my/notes-menu))))
    (should (= (length lines) (length (delete-dups (copy-sequence lines)))))))

(ert-deftest my/ms-test-own-words ()
  "An entry is found by a word added in the settings."
  (should-not (my/ms-test--find "przenieś"))
  (let ((my/menu-search-keywords '((my/denote-move-to-silo . "przenieś relocate"))))
    (should (equal (my/ms-test--find "przenieś") '(my/denote-move-to-silo)))))

(ert-deftest my/ms-test-hidden-entry-not-offered ()
  "An entry its menu does not show now, by :if, is not offered."
  (let ((shown t))
    (cl-letf (((symbol-function 'my/transient-menu-entries)
               (lambda (_) (list (list :key "k" :label "Label" :command 'ignore
                                       :if (list (lambda () shown)))))))
      (should (= 1 (length (my/menu-search--entries 'my/notes-menu))))
      (setq shown nil)
      (should-not (my/menu-search--entries 'my/notes-menu)))))

;; ============================================================
;; RUNNING
;; ============================================================

(defun my/ms-test--run (command)
  "Choose the line of COMMAND in `my/menu-search'; return what was run."
  (let ((ran nil))
    (cl-letf (((symbol-function 'completing-read)
               (lambda (_prompt table &rest _)
                 (seq-find (lambda (line)
                             (string-search (my/menu-search--doc command) line))
                           (all-completions "" table))))
              ((symbol-function 'command-execute)
               (lambda (c &rest _) (push c ran))))
      (my/menu-search))
    ran))

(ert-deftest my/ms-test-chosen-entry-runs ()
  "The entry chosen is run, once."
  (should (equal (my/ms-test--run 'my/denote-move-to-silo) '(my/denote-move-to-silo))))

(ert-deftest my/ms-test-prepared-menu-is-opened ()
  "An entry of the PDF settings opens them: that command finds the note
the settings are for, and run alone the entry would not have it."
  (should (equal (my/ms-test--run 'my/pdf-settings-margin) '(my/pdf-settings))))

(ert-deftest my/ms-test-nothing-chosen ()
  "An empty answer runs nothing."
  (cl-letf (((symbol-function 'completing-read) (lambda (&rest _) ""))
            ((symbol-function 'command-execute) (lambda (&rest _) (error "Ran"))))
    (should-not (my/menu-search))))

;; ============================================================
;; ON AND OFF
;; ============================================================

(ert-deftest my/ms-test-switch-of-another-module ()
  "Entries of a module switched off are not offered; on again, they are."
  (unwind-protect
      (progn
        (my/tag-occurrences-mode -1)
        (should-not (my/ms-test--entry 'my/tag-occurrences)))
    (my/tag-occurrences-mode 1))
  (should (my/ms-test--entry 'my/tag-occurrences)))

(ert-deftest my/ms-test-switch ()
  "The module's own entry comes and goes with its switch."
  (should (equal (plist-get (my/ms-test--entry 'my/menu-search) :keys) '("/")))
  (unwind-protect
      (progn
        (my/menu-search-mode -1)
        (should-not (my/ms-test--entry 'my/menu-search)))
    (my/menu-search-mode 1)))

(provide 'test-menu-search)
;;; test-menu-search.el ends here
