;;; test-transient.el --- ERT tests for adding and removing menu entries -*- lexical-binding: t; -*-

;; Tests: 212-transient

;;; Commentary:

;; 212-transient.el: modules put their entries into the shared menus and
;; take them out when switched off (`my/transient-entries').  Taking an
;; entry out first checks that the key still runs the module's command
;; (`my/transient--layout-command'), so that another module's entry on
;; the same key is left alone.
;;
;; Until 2026-10-22 that check read only the shape of the transient
;; built into Emacs 29, (LEVEL CLASS PLIST).  Transient 0.13, which
;; comes with Magit, gives (CLASS . PLIST): the command read as nil, and
;; a module switched off kept its entries.  Found by the weekly switch
;; test (tests/weekly/test-modules.el).
;;
;;   emacs -Q --batch --eval '(package-initialize)' -l ert \
;;     -l tests/test-transient.el -f ert-run-tests-batch-and-exit
;;
;; or all tests at once: hooks/check-all.

;;; Code:

(require 'ert)

(load (expand-file-name "helper" (file-name-directory (or load-file-name buffer-file-name)))
      nil t)
(my/test-load-modules "204-denote" "205-notes" "212-transient")

(ert-deftest my/transient-test-layout-command-every-shape ()
  "The command of an entry is read in every shape transient has used."
  (should (eq (my/transient--layout-command '(1 transient-suffix (:key "u" :command foo)))
              'foo))
  (should (eq (my/transient--layout-command '(transient-suffix :key "u" :command foo))
              'foo))
  (should (eq (my/transient--layout-command [transient-suffix (:key "u" :command foo)])
              'foo))
  (should-not (my/transient--layout-command '(transient-suffix :key "u")))
  (should-not (my/transient--layout-command nil)))

(ert-deftest my/transient-test-entry-removed-when-switched-off ()
  "An entry added by a module goes when the module is switched off,
with the transient installed here -- whichever version it is."
  (skip-unless (fboundp 'my/notes-insert-menu))
  (let ((entries '((append my/notes-insert-menu "lL"
                           ("Z" "Test entry" my/transient-test--command)))))
    (unwind-protect
        (progn
          (my/transient-entries t entries)
          (should (eq (my/transient--layout-command
                       (transient-get-suffix 'my/notes-insert-menu "Z"))
                      'my/transient-test--command))
          (my/transient-entries nil entries)
          (should-not (ignore-errors (transient-get-suffix 'my/notes-insert-menu "Z"))))
      (ignore-errors (transient-remove-suffix 'my/notes-insert-menu "Z")))))

(ert-deftest my/transient-test-other-modules-entry-kept ()
  "Switching a module off leaves another module's entry on the same key."
  (skip-unless (fboundp 'my/notes-insert-menu))
  (unwind-protect
      (progn
        (my/transient-entries t '((append my/notes-insert-menu "lL"
                                          ("Z" "Other" my/transient-test--other))))
        (my/transient-entries nil '((append my/notes-insert-menu "lL"
                                            ("Z" "Mine" my/transient-test--command))))
        (should (eq (my/transient--layout-command
                     (transient-get-suffix 'my/notes-insert-menu "Z"))
                    'my/transient-test--other)))
    (ignore-errors (transient-remove-suffix 'my/notes-insert-menu "Z"))))

;; Keys of two letters (2026-12-06): the Insert menu's links are "l"
;; and a second key, and a key that is the beginning of another would
;; stop transient from opening the menu at all.

(ert-deftest my/transient-test-insert-menu-link-keys ()
  "The Insert menu's links are \"ll\" and \"lL\"; \"l\" alone is no key."
  (skip-unless (fboundp 'my/notes-insert-menu))
  (should (eq (my/transient--layout-command (transient-get-suffix 'my/notes-insert-menu "ll"))
              'denote-link))
  (should (eq (my/transient--layout-command (transient-get-suffix 'my/notes-insert-menu "lL"))
              'my/denote-linked-note))
  (should-not (ignore-errors (transient-get-suffix 'my/notes-insert-menu "l"))))

(ert-deftest my/transient-test-key-clash ()
  "A key clashes with another when one is the beginning of the other."
  (skip-unless (fboundp 'my/notes-insert-menu))
  (should (equal (my/transient--key-clash 'my/notes-insert-menu "l") "ll"))
  (should (equal (my/transient--key-clash 'my/notes-insert-menu "lLx") "lL"))
  ;; The same key is `taken', not a clash; another second key is free.
  (should-not (my/transient--key-clash 'my/notes-insert-menu "ll"))
  (should-not (my/transient--key-clash 'my/notes-insert-menu "lx"))
  (should-not (my/transient--key-clash 'my/notes-insert-menu "x")))

(ert-deftest my/transient-test-clashing-entry-left-out ()
  "An entry on \"l\" is not added beside \"ll\": the menu would not open.
It is recorded, with the key it clashes with, and warned about."
  (skip-unless (fboundp 'my/notes-insert-menu))
  (let ((my/transient-skipped nil))
    (unwind-protect
        (progn
          (my/transient-append 'my/notes-insert-menu "lL"
                               '("l" "Clash" my/transient-test--command))
          (should-not (ignore-errors (transient-get-suffix 'my/notes-insert-menu "l")))
          (should (eq (my/transient--layout-command (transient-get-suffix 'my/notes-insert-menu "ll"))
                      'denote-link))
          (let ((record (car my/transient-skipped)))
            (should (eq (plist-get record :reason) 'clash))
            (should (equal (plist-get record :holder) "ll"))
            (should (string-match-p "beginning of the other"
                                    (my/transient--skip-line record)))))
      (ignore-errors (transient-remove-suffix 'my/notes-insert-menu "l")))))

(ert-deftest my/transient-test-end-of-column-stays-last ()
  "An entry appended at (0 0 -1) stays below links added after \"lL\" later.
That is how 333-denote-hubs.el keeps \"H\" last in the Link column,
whichever module loads first."
  (skip-unless (fboundp 'my/notes-insert-menu))
  (let ((my/transient-skipped nil))
    (unwind-protect
        (progn
          (my/transient-append 'my/notes-insert-menu '(0 0 -1)
                               '("Y" "Last" my/transient-test--other))
          (my/transient-append 'my/notes-insert-menu "lL"
                               '("lZ" "Link" my/transient-test--command))
          ;; "lh" of 204-denote.el may be in the column too; what
          ;; counts is that "Y" comes after the links and is the last
          ;; of the Link column, the Date column starting with "h".
          (let ((keys (my/transient--layout-keys 'my/notes-insert-menu)))
            (should (equal (seq-take keys 2) '("ll" "lL")))
            (should (< (seq-position keys "lZ") (seq-position keys "Y")))
            (should (equal (nth (1+ (seq-position keys "Y")) keys) "h")))
          (should-not my/transient-skipped))
      (ignore-errors (transient-remove-suffix 'my/notes-insert-menu "Y"))
      (ignore-errors (transient-remove-suffix 'my/notes-insert-menu "lZ")))))

;; ============================================================
;; READING A MENU
;; ============================================================

(ert-deftest my/transient-test-menu-entries-every-shape ()
  "The entries of a menu are read in every shape transient has used."
  (dolist (layout
           '(;; Built into Emacs 29: a list of groups, levels everywhere.
             ([1 transient-columns nil
                 ([1 transient-column (:description "File")
                     ((1 transient-suffix (:key "r" :description "Rename" :command foo))
                      (1 transient-suffix (:key "x" :description "Hidden" :command bar :if ignore)))])])
             ;; Transient 0.13.
             [2 nil
                ([transient-columns nil
                    ([transient-column (:description "File")
                       ((transient-suffix :key "r" :description "Rename" :command foo)
                        (transient-suffix :key "x" :description "Hidden" :command bar :if ignore))])])]))
    (let ((menu (make-symbol "menu")))
      (put menu 'transient--layout layout)
      (should (equal (my/transient-menu-entries menu)
                     '((:key "r" :label "Rename" :command foo :heading "File" :if nil)
                       (:key "x" :label "Hidden" :command bar :heading "File" :if (ignore))))))))

(ert-deftest my/transient-test-menu-entries-as-installed ()
  "The Document menu is read with the transient installed here."
  (let ((entry (seq-find (lambda (e) (eq (plist-get e :command) 'my/denote-move-to-silo))
                         (my/transient-menu-entries 'my/notes-doc-menu))))
    (should (equal (plist-get entry :key) "c"))
    (should (equal (plist-get entry :label) "Change silo"))
    (should (equal (plist-get entry :heading) "File"))))

;; ============================================================
;; COMMANDS RUN FROM A MENU
;; ============================================================

(ert-deftest my/transient-test-no-called-interactively-p ()
  "No command of the modules asks `called-interactively-p' whether it
was called as a command: run from a transient menu it answers nil, and
C-c n , g filled its buffer without showing it (2026-12-19).  An
argument set by the interactive spec says it reliably.  Only the
literal call is found; one inside an advice of another package's
function is listed here as known."
  (let ((known '("303-spelling.el"))
        (found nil))
    (dolist (file (directory-files-recursively (expand-file-name "modules" my/test-repo) "\\.el\\'"))
      (unless (member (file-name-nondirectory file) known)
        (with-temp-buffer
          (insert-file-contents file)
          (goto-char (point-min))
          (while (re-search-forward "^[^;\n]*(called-interactively-p " nil t)
            (push (format "%s:%d" (file-name-nondirectory file) (line-number-at-pos)) found)))))
    (should (null found))))

(provide 'test-transient)
;;; test-transient.el ends here
