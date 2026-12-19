;;; test-reports.el --- ERT tests for the reports and problems of 000-core -*- lexical-binding: t; -*-

;; Tests: 000-core

;;; Commentary:

;; 000-core.el shows every report in one buffer, *MyPKS report*, newest
;; first (`my/notes-report').  A report that only informs does not wait
;; for a key: the window opens beside the selected one.  REFUSED and
;; FAILED reports are problems, marked in the mode line until marked
;; read with C-c C-c, or cleared by the module that raised them
;; (`my/report-problem', `my/report-problem-clear').
;;
;; A frame is stood in for (`my/report--frame-p'), and `display-buffer'
;; records instead of showing: in batch there is no frame to show in.
;;
;;   emacs -Q --batch --eval '(package-initialize)' -l ert \
;;     -l tests/test-reports.el -f ert-run-tests-batch-and-exit

;;; Code:

(require 'ert)
(require 'cl-lib)

(load (expand-file-name "helper" (file-name-directory (or load-file-name buffer-file-name)))
      nil t)
(my/test-load-modules)

(defmacro my/report-test--with (&rest body)
  "Run BODY with no reports kept, a frame stood in for, nothing shown.
`shown' counts the windows opened; `asked' the questions asked."
  (declare (indent 0))
  `(let ((my/report--entries nil)
         (my/report--problems nil)
         (my/report-history 50)
         (shown 0)
         (asked 0))
     (cl-letf (((symbol-function 'my/report--frame-p) (lambda () t))
               ((symbol-function 'display-buffer) (lambda (&rest _) (cl-incf shown) nil))
               ((symbol-function 'redisplay) #'ignore)
               ((symbol-function 'read-multiple-choice)
                (lambda (_prompt choices &rest _) (cl-incf asked) (car choices))))
       (unwind-protect
           (progn ,@body)
         (when (get-buffer my/notes-report-buffer)
           (kill-buffer my/notes-report-buffer))))))

(defun my/report-test--text ()
  "The text of the report buffer."
  (with-current-buffer my/notes-report-buffer (buffer-string)))

(defun my/report-test--mark ()
  "The mode-line mark, as text, or nil."
  (eval (cadr my/report-mode-line) t))

(ert-deftest my/report-test-informing-report-does-not-wait ()
  "Without CHOICES nothing is asked: the window is shown, ?o returned."
  (my/report-test--with
    (should (eq (my/notes-report 'done "Saved" '("line")) ?o))
    (should (= asked 0))
    (should (= shown 1))
    (should-not my/report--problems)
    (should-not (my/report-test--mark))))

(ert-deftest my/report-test-reports-accumulate-newest-first ()
  "A second report does not erase the first; the newest comes first."
  (my/report-test--with
    (my/notes-report 'done "First" '("one"))
    (my/notes-report 'failed "Second" '("two"))
    (let ((text (my/report-test--text)))
      (should (string-match-p "FAILED  Second" text))
      (should (string-match-p "DONE  First" text))
      (should (< (string-search "Second" text) (string-search "First" text))))))

(ert-deftest my/report-test-history-is-limited ()
  "Only `my/report-history' reports are kept."
  (my/report-test--with
    (let ((my/report-history 3))
      (dotimes (i 5) (my/notes-report 'done (format "Report %d" i) nil))
      (should (= (length my/report--entries) 3))
      (should (string-match-p "Report 4" (my/report-test--text)))
      (should-not (string-match-p "Report 1" (my/report-test--text))))))

(ert-deftest my/report-test-problem-marked-until-read ()
  "REFUSED and FAILED stay in the mode line until C-c C-c; the reports
stay in the buffer, the read ones said so."
  (my/report-test--with
    (my/notes-report 'failed "Push failed" '("why"))
    (my/notes-report 'refused "Not moved" '("why"))
    (should (= (length my/report--problems) 2))
    (should (string-match-p "MyPKS: 2!" (my/report-test--mark)))
    (should (string-match-p "2 problem(s) not read" (my/report-test--text)))
    (my/report-mark-read)
    (should-not my/report--problems)
    (should-not (my/report-test--mark))
    (should (string-match-p "Push failed   [-0-9: ]+, read" (my/report-test--text)))))

(ert-deftest my/report-test-only-two-keys-mark-read ()
  "C-c C-c marks the problems read; no letter typed by accident does."
  (should (eq (lookup-key my/report-mode-map (kbd "C-c C-c")) #'my/report-mark-read))
  (dolist (key '("o" "y" "n" "RET" "SPC"))
    (should-not (eq (lookup-key my/report-mode-map (kbd key)) #'my/report-mark-read))))

(ert-deftest my/report-test-question-waits-and-is-no-problem ()
  "With CHOICES the report asks and returns the answer; answering it is
reading it, so no problem is left."
  (my/report-test--with
    (should (eq (my/notes-report 'refused "Move?" '("why")
                                 '((?y "yes" "Do it") (?n "no" "Leave it")))
                ?y))
    (should (= asked 1))
    (should-not my/report--problems)))

(ert-deftest my/report-test-problem-by-key ()
  "A problem raised under a key is shown once while open, and goes from
the mode line when its module clears it."
  (my/report-test--with
    (my/report-problem '(git here) 'failed "Not pushed" '("why"))
    (my/report-problem '(git here) 'failed "Not pushed" '("why"))
    (should (= (length my/report--entries) 1))
    (should (= shown 1))
    (should (equal my/report--problems '((git here))))
    (my/report-problem-clear '(git here))
    (should-not my/report--problems)
    ;; Cleared, it is shown again when it comes back.
    (my/report-problem '(git here) 'failed "Not pushed" '("why"))
    (should (= (length my/report--entries) 2))))

(ert-deftest my/report-test-without-frame-goes-to-messages ()
  "No frame: the report is kept, said in *Messages*, a question answers nil."
  (my/report-test--with
    (cl-letf (((symbol-function 'my/report--frame-p) (lambda () nil)))
      (let ((said nil))
        (cl-letf (((symbol-function 'message)
                   (lambda (f &rest a) (setq said (apply #'format f a)))))
          (should (null (my/notes-report 'failed "Push failed" '("why")
                                         '((?y "yes" "Do it"))))))
        (should (string-match-p "MyPKS FAILED: Push failed" said))
        (should (= (length my/report--entries) 1))))))

(defvar my/mode-line-front-segments)

(ert-deftest my/report-test-mark-at-front-of-mode-line ()
  "When 101-ui.el is loaded the mark joins the front of the mode line,
never cut off.  101-ui itself needs packages the sandbox may lack, so
its `provide' is what is run: it starts what waits for 101-ui."
  (let ((my/mode-line-front-segments nil)
        (features (remq '101-ui features)))
    (provide '101-ui)
    (should (memq 'my/report-mode-line my/mode-line-front-segments))))

(provide 'test-reports)
;;; test-reports.el ends here
