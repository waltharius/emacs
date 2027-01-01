;;; test-dashboards.el --- ERT tests for 821-dashboards -*- lexical-binding: t; -*-

;; Tests: 821-dashboards

;;; Commentary:

;; The day asked for and the notes found for it.  Notes are files in a
;; temporary folder and the clock stands at 1 January 2027, a year
;; without 29 February.  The commands are called as from the menu, with
;; the prompt answered by replacing `read-string'; the list they would
;; show is caught before any window is touched.
;;
;;   emacs -Q --batch --eval '(package-initialize)' -l ert \
;;     -l tests/test-dashboards.el -f ert-run-tests-batch-and-exit
;;
;; or all tests at once: hooks/check-all.

;;; Code:

(require 'ert)
(require 'cl-lib)

(load (expand-file-name "helper" (file-name-directory (or load-file-name buffer-file-name)))
      nil t)
(my/test-load-modules "821-dashboards")

(defmacro my/dashboards-test--on-new-year (&rest body)
  "Run BODY with today being 1 January 2027."
  (declare (indent 0))
  `(let ((decode (symbol-function 'decode-time))
         (now (encode-time (list 0 0 12 1 1 2027 nil -1 nil))))
     (cl-letf (((symbol-function 'current-time) (lambda () now))
               ((symbol-function 'decode-time)
                (lambda (&optional time &rest more)
                  (apply decode (or time now) more))))
       ,@body)))

(defun my/dashboards-test--run (command answer)
  "Call COMMAND from the keyboard with ANSWER typed at its prompt.
Return (TITLE DATE...), the dates in the order of the list."
  (let ((folder (make-temp-file "mypks-dash-" t))
        files shown)
    (unwind-protect
        (my/dashboards-test--on-new-year
          (dolist (note '(("20241210T080000" . "journal") ("20261210T080000" . "journal")
                          ("20251210T080000" . "pks") ("20251010T080000" . "pks")
                          ("20260101T080000" . "journal") ("20270101T080000" . "journal")
                          ("20260110T080000" . "pks") ("20240229T080000" . "journal")))
            (let ((file (expand-file-name (format "%s--x__%s.org" (car note) (cdr note))
                                          folder)))
              (write-region (format "#+title: x\n#+identifier: %s\n" (car note))
                            nil file nil 'silent)
              (push file files)))
          (cl-letf (((symbol-function 'my/dashboards--all-note-files) (lambda () files))
                    ((symbol-function 'read-string) (lambda (&rest _) answer))
                    ((symbol-function 'my/dashboards--open-first-and-show-nav)
                     (lambda (entries title)
                       (setq shown (cons title
                                         (mapcar (lambda (e)
                                                   (substring (plist-get e :identifier) 0 8))
                                                 entries))))))
            (call-interactively command)))
      (delete-directory folder t))
    shown))

(ert-deftest my/dashboards-test-another-month ()
  "A day typed with its month shows that day of earlier years."
  (let ((shown (my/dashboards-test--run #'my/dashboards-open-this-day-history "10.12")))
    (should (equal (cdr shown) '("20261210" "20251210" "20241210")))
    (should (string-suffix-p "10 December" (car shown))))
  (should (equal (cdr (my/dashboards-test--run
                       #'my/dashboards-open-this-day-history-journals "10.12"))
                 '("20261210" "20241210"))))

(ert-deftest my/dashboards-test-default-and-day-alone ()
  "RET alone is today; a day alone is of the current month."
  (let ((shown (my/dashboards-test--run #'my/dashboards-open-this-day-history "")))
    (should (equal (cdr shown) '("20260101")))
    (should (string-suffix-p "1 January" (car shown))))
  (should (equal (cdr (my/dashboards-test--run #'my/dashboards-open-this-day-history "10"))
                 '("20260110"))))

(ert-deftest my/dashboards-test-leap-day ()
  "29 February can be asked for in a year without one."
  (should (equal (cdr (my/dashboards-test--run #'my/dashboards-open-this-day-history "29.2"))
                 '("20240229"))))

(ert-deftest my/dashboards-test-every-month-takes-a-day ()
  "The other pair still takes a day alone and spans all months."
  (should (equal (cdr (my/dashboards-test--run
                       #'my/dashboards-open-same-day-every-month "10"))
                 '("20261210" "20260110" "20251210" "20251010" "20241210"))))

(ert-deftest my/dashboards-test-parse ()
  "Each way of typing a day and a month; what is not one is refused."
  (my/dashboards-test--on-new-year
    (dolist (input '("10.12" "10.12." "10. 12" "10/12" "10 12" " 10.12 " "12-10"))
      (should (equal (cons input (my/dashboards--parse-day-and-month input))
                     (list input 10 12))))
    (should (equal (my/dashboards--parse-day-and-month "7") '(7 1)))
    (dolist (input '("32" "0" "10.13" "13-10" "10.0" "31.4" "30.2" "abc" "10.12.2024"))
      (should-error (my/dashboards--parse-day-and-month input) :type 'user-error))))

(provide 'test-dashboards)
;;; test-dashboards.el ends here
