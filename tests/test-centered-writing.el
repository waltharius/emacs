;;; test-centered-writing.el --- ERT tests for writing mode on by itself -*- lexical-binding: t; -*-

;; Tests: 313-centered-writing

;;; Commentary:

;; 313-centered-writing.el turns writing mode on by itself in the notes
;; of the silos named in `my/writing-auto-silos' (the journal by
;; default).  These tests open notes of a temporary notes folder and
;; check: on in the journal, off in another silo, on everywhere with t,
;; nowhere with nil, never in a buffer without a file, and that turning
;; the mode on while the note has no window yet does not recentre
;; another buffer's window.
;;
;;   emacs -Q --batch --eval '(package-initialize)' -l ert \
;;     -l tests/test-centered-writing.el -f ert-run-tests-batch-and-exit
;;
;; or all tests at once: hooks/check-all.

;;; Code:

(require 'ert)

(load (expand-file-name "helper" (file-name-directory (or load-file-name buffer-file-name)))
      nil t)
(my/test-load-modules "313-centered-writing")

(defmacro my/cw-test--with-notes (&rest body)
  "Run BODY with `journal' and `pks', a note of each silo, in a fresh root."
  (declare (indent 0))
  `(let* ((root (file-name-as-directory (make-temp-file "mypks-writing-" t)))
          (my-notes-dir root)
          (my/silos '((journal :directory "journal/" :role journal)
                      (pks :directory "pks/" :role notes)))
          (journal (expand-file-name "journal/20261212T080000--dzien__journal.org" root))
          (pks (expand-file-name "pks/20261212T090000--mysl.org" root)))
     (dolist (file (list journal pks))
       (make-directory (file-name-directory file) t)
       (with-temp-file file (insert "#+title: x\n\nTekst.\n")))
     (unwind-protect
         (progn ,@body)
       (dolist (file (list journal pks))
         (when-let* ((buffer (get-file-buffer file)))
           (kill-buffer buffer)))
       (delete-directory root t))))

(defun my/cw-test--on-p (file)
  "Open FILE, return whether writing mode is on in it."
  (with-current-buffer (find-file-noselect file)
    (prog1 my/centered-writing-mode
      (kill-buffer))))

(ert-deftest my/cw-test-journal-by-default ()
  "With the default, a journal note opens in writing mode, a pks note not."
  (my/cw-test--with-notes
    (let ((my/writing-auto-silos '(journal)))
      (should (my/cw-test--on-p journal))
      (should-not (my/cw-test--on-p pks)))))

(ert-deftest my/cw-test-every-silo-and-none ()
  "t: every silo's notes; nil: none."
  (my/cw-test--with-notes
    (let ((my/writing-auto-silos t))
      (should (my/cw-test--on-p journal))
      (should (my/cw-test--on-p pks)))
    (let ((my/writing-auto-silos nil))
      (should-not (my/cw-test--on-p journal))
      (should-not (my/cw-test--on-p pks)))))

(ert-deftest my/cw-test-no-file-no-mode ()
  "A buffer without a file never gets the mode, nor a file outside a silo."
  (let ((my/writing-auto-silos t))
    (with-temp-buffer
      (org-mode)
      (should-not my/centered-writing-mode))
    (should-not (my/writing-auto-p (expand-file-name "x.org" temporary-file-directory)))))

(ert-deftest my/cw-test-enable-without-window ()
  "Turned on in a buffer no window shows, the mode is on and the window
on screen keeps its start: no recentring of another buffer."
  (with-temp-buffer
    (insert (make-string 2000 ?\n))
    (let ((shown (current-buffer)))
      (switch-to-buffer shown)
      (goto-char (point-max))
      (set-window-start (selected-window) 100)
      (let ((start (window-start)))
        (with-temp-buffer
          (insert "tekst\n")
          (my/enable-centered-writing)
          (should my/centered-writing-mode))
        (should (= (window-start) start))))))

(provide 'test-centered-writing)
;;; test-centered-writing.el ends here
