;;; test-host-import.el --- ERT tests for settings taken from another machine, by group -*- lexical-binding: t; -*-

;; Tests: 000-core

;;; Commentary:

;; 000-core.el takes settings from another machine's custom.el in the
;; settings folder (`my/host-settings-import', C-c n , i), or from a
;; file exported on one (`my/host-settings-export', C-c n , e;
;; `my/host-settings-import-file', C-c n , I) -- only the groups chosen,
;; after showing what differs.  The settings folder is the sandbox's
;; (tests/helper.el): this machine is `test', the other one is written
;; by the tests.  Two options and their groups are defined here, so the
;; tests do not depend on a module's options.
;;   emacs -Q --batch --eval '(package-initialize)' -l ert \
;;     -l tests/test-host-import.el -f ert-run-tests-batch-and-exit

;;; Code:

(require 'ert)
(require 'cl-lib)

(load (expand-file-name "helper" (file-name-directory (or load-file-name buffer-file-name)))
      nil t)
(my/test-load-modules)

(defgroup my/hi-test-server nil "Test group." :tag "Test server" :group 'mypks)
(defgroup my/hi-test-looks nil "Test group." :tag "Test looks" :group 'mypks)
(defcustom my/hi-test-url nil "Test option." :type '(choice string (const nil))
  :group 'my/hi-test-server)
(defcustom my/hi-test-list nil "Test option." :type '(repeat string)
  :group 'my/hi-test-server)
(defcustom my/hi-test-font "Mono" "Test option." :type 'string
  :group 'my/hi-test-looks)
(defcustom my/hi-test-own nil "Test option." :type '(repeat string)
  :group 'my/hi-test-server)
(put 'my/hi-test-own 'mypks-per-machine t)

(defmacro my/hi-test--with (other-file-text &rest body)
  "Run BODY with the machine `laptop' holding OTHER-FILE-TEXT as its custom.el.
This machine's settings file starts empty, the test options at their
defaults.  `reports' holds the reports, `imported' the calls of
`my/host-settings-imported-functions'."
  (declare (indent 1))
  `(let* ((other (expand-file-name "laptop" my/hosts-directory))
          (reports nil)
          (imported nil)
          ;; Customize saves only with an init file: under emacs -Q it
          ;; sets "temporarily".
          (user-init-file (expand-file-name "init.el" user-emacs-directory))
          (my/host-settings-imported-functions
           (list (lambda (options source) (push (list options source) imported)))))
     (make-directory other t)
     (with-temp-file (expand-file-name "custom.el" other) (insert ,other-file-text))
     (with-temp-file custom-file (insert ""))
     (dolist (option '(my/hi-test-url my/hi-test-list my/hi-test-font my/hi-test-own))
       (put option 'saved-value nil)
       (put option 'theme-value nil)
       (custom-reevaluate-setting option))
     (unwind-protect
         (cl-letf (((symbol-function 'my/notes-report)
                    (lambda (kind title lines) (push (list kind title lines) reports))))
           ,@body)
       (delete-directory other t))))

(defconst my/hi-test--other
  "(custom-set-variables
 ;; custom-set-variables was added by Custom.
 '(my/hi-test-url \"https://git.example.lan\")
 '(my/hi-test-list '(\"a\" \"b\"))
 '(my/hi-test-font \"Big Serif\")
 '(my/hi-test-own '(\"forgotten-there\"))
 '(my/hi-test-not-here 42))
(custom-set-faces)
"
  "The other machine's settings file.")

(defun my/hi-test--saved ()
  "Return the options and values in this machine's settings file."
  (my/host--settings-entries custom-file))

(ert-deftest my/hi-test-reads-a-settings-file ()
  "The entries of `custom-set-variables' are read, not evaluated; other
forms and an unbalanced end are no error."
  (my/hi-test--with my/hi-test--other
    (let ((entries (my/host--settings-entries
                    (expand-file-name "laptop/custom.el" my/hosts-directory))))
      (should (equal (mapcar #'car entries)
                     '(my/hi-test-url my/hi-test-list my/hi-test-font my/hi-test-own
                                      my/hi-test-not-here)))
      (should (equal (cdr (assq 'my/hi-test-list entries)) ''("a" "b")))))
  (my/hi-test--with "(custom-set-variables '(my/hi-test-url \"x\"))\n(oops"
    (should (equal (my/host--settings-entries
                    (expand-file-name "laptop/custom.el" my/hosts-directory))
                   '((my/hi-test-url . "x"))))))

(ert-deftest my/hi-test-takes-only-the-chosen-group ()
  "Only the group chosen is set and saved; another group, an option
kept per machine and one unknown here stay as they are, and the report
says so; the modules are told what came."
  (my/hi-test--with my/hi-test--other
    (cl-letf (((symbol-function 'completing-read-multiple) (lambda (&rest _) '("Test server")))
              ((symbol-function 'y-or-n-p) (lambda (&rest _) t)))
      (should (equal (my/host-settings-import "laptop" t)
                     '(my/hi-test-url my/hi-test-list))))
    (should (equal my/hi-test-url "https://git.example.lan"))
    (should (equal my/hi-test-list '("a" "b")))
    (should (equal my/hi-test-font "Mono"))
    (should (null my/hi-test-own))
    (let ((saved (my/hi-test--saved)))
      (should (assq 'my/hi-test-url saved))
      (should-not (assq 'my/hi-test-font saved))
      (should-not (assq 'my/hi-test-own saved)))
    (should (equal imported '(((my/hi-test-url my/hi-test-list) "laptop"))))
    (pcase-let ((`(,kind ,title ,lines) (car reports)))
      (should (eq kind 'done))
      (should (string-match-p "laptop" title))
      (should (member "Left as they are here: 1 setting(s) of Test looks." lines))
      (should (member "  my/hi-test-own" lines))
      (should (member "  my/hi-test-not-here" lines)))))

(ert-deftest my/hi-test-nothing-without-a-yes ()
  "No group chosen, or no to the question: nothing set, nothing saved,
no module told."
  (dolist (answer '((nil . t) (("Test server") . nil)))
    (my/hi-test--with my/hi-test--other
      (cl-letf (((symbol-function 'completing-read-multiple) (lambda (&rest _) (car answer)))
                ((symbol-function 'y-or-n-p) (lambda (&rest _) (cdr answer))))
        (should (null (my/host-settings-import "laptop" t))))
      (should (null my/hi-test-url))
      (should (null (my/hi-test--saved)))
      (should (null imported)))))

(ert-deftest my/hi-test-same-values-nothing-differs ()
  "Settings equal already: a report saying so, no question."
  (my/hi-test--with "(custom-set-variables '(my/hi-test-font \"Mono\"))"
    (cl-letf (((symbol-function 'completing-read-multiple)
               (lambda (&rest _) (error "Asked although nothing differs"))))
      (should (null (my/host-settings-import "laptop" t))))
    (should (string-match-p "nothing differs" (nth 1 (car reports))))))

(ert-deftest my/hi-test-export-and-import-a-file ()
  "Exported: only the groups chosen, nothing kept per machine; the file
taken on another machine sets the same values."
  (my/hi-test--with ""
    (customize-save-variable 'my/hi-test-url "https://git.example.lan")
    (customize-save-variable 'my/hi-test-font "Big Serif")
    (customize-save-variable 'my/hi-test-own '("mine"))
    (let ((file (make-temp-file "mypks-export" nil ".el")))
      (unwind-protect
          (progn
            (my/host-settings-export file '("Test server"))
            (let ((entries (my/host--settings-entries file)))
              (should (equal (mapcar #'car entries) '(my/hi-test-url))))
            ;; Another machine: the value back to its default.
            (setq my/hi-test-url nil)
            (with-temp-file custom-file (insert ""))
            (should (equal (my/host--import (my/host--settings-entries file) file nil
                                            '("Test server"))
                           '(my/hi-test-url)))
            (should (equal my/hi-test-url "https://git.example.lan")))
        (delete-file file)))))

(provide 'test-host-import)
;;; test-host-import.el ends here
