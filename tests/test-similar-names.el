;;; test-similar-names.el --- ERT tests for 206-similar-names -*- lexical-binding: t; -*-

;; Tests: 206-similar-names

;;; Commentary:

;; The two measures on the owner's capture headings of 2026-11-27 (the
;; table of changelog Session 2026-11-27c), the question, and the
;; switch.  Run:
;;   emacs -Q --batch -l ert -l tests/test-similar-names.el \
;;     -f ert-run-tests-batch-and-exit

;;; Code:

(require 'ert)
(require 'cl-lib)
(load (expand-file-name "helper.el" (file-name-directory
                                    (or load-file-name buffer-file-name)))
      nil t)
(my/test-load-modules "206-similar-names")

(defconst my/similar-names-test--headings
  '("Do poprawy w moim systemie notowania Emacs" "Do poprawy w Grafanie"
    "Do poprawy w NixOS repo" "Ważne pytania życiowe" "Sceny"
    "Do poprawy w lokalnym LLM")
  "Capture headings of the owner, 2026-11-27.")

(ert-deftest my/similar-names-test-found ()
  "A typo, case, missing Polish letters, an ending, another order."
  (dolist (pair '(("Do poprawy w Grafanii" . "Do poprawy w Grafanie")
                  ("do poprawy w grafanie" . "Do poprawy w Grafanie")
                  ("Wazne pytania zyciowe" . "Ważne pytania życiowe")
                  ("Do poprawy w lokalnym LLMie" . "Do poprawy w lokalnym LLM")
                  ("Pytania życiowe, ważne" . "Ważne pytania życiowe")
                  ("Seny" . "Sceny")))
    (should (equal (car (my/similar-names-find (car pair) my/similar-names-test--headings))
                   (cdr pair)))))

(ert-deftest my/similar-names-test-not-found ()
  "A shared beginning, other words, a new subject: nothing."
  (dolist (name '("Do poprawy w Ghostty" "Pytania o życie" "Foo" "Projekt bloga"))
    (should-not (my/similar-names-find name my/similar-names-test--headings))))

(ert-deftest my/similar-names-test-exact-and-order ()
  "The name itself is not returned; the closest comes first."
  (should-not (my/similar-names-find "Sceny" '("Sceny")))
  ;; Two letters in ten, then one.
  (should (equal (my/similar-names-find "Abcdefghij" '("Abcdefghxy" "Abcdefghik"))
                 '("Abcdefghik" "Abcdefghxy"))))

(ert-deftest my/similar-names-test-ask ()
  "y returns the closest, n nil, one question; none when nothing is close."
  (let ((asked 0))
    (cl-letf (((symbol-function 'y-or-n-p) (lambda (&rest _) (cl-incf asked) t)))
      (should (equal (my/similar-names-ask "Sceny." '("Sceny" "Inne")) "Sceny"))
      (should-not (my/similar-names-ask "Zupełnie nowe" '("Sceny"))))
    (should (= asked 1))
    (cl-letf (((symbol-function 'y-or-n-p) (lambda (&rest _) nil)))
      (should-not (my/similar-names-ask "Sceny." '("Sceny"))))))

(ert-deftest my/similar-names-test-at-load ()
  "Loaded, the switch is on as a mode is, not only as a variable: listed
in `global-minor-modes' once, and again after off and on (the weekly
switch test failed on this, 2026-11-27).  Named to run before the
tests that switch the mode, as ERT runs them in name order."
  (should (memq 'my/similar-names-mode global-minor-modes))
  (my/similar-names-mode -1)
  (should-not (memq 'my/similar-names-mode global-minor-modes))
  (my/similar-names-mode 1)
  (should (= (seq-count (lambda (m) (eq m 'my/similar-names-mode)) global-minor-modes) 1)))

(ert-deftest my/similar-names-test-off ()
  "Off: nothing found, nothing asked; the options turn single measures off."
  (unwind-protect
      (progn
        (my/similar-names-mode -1)
        (cl-letf (((symbol-function 'y-or-n-p) (lambda (&rest _) (error "Asked"))))
          (should-not (my/similar-names-find "Seny" '("Sceny")))
          (should-not (my/similar-names-ask "Seny" '("Sceny")))))
    (my/similar-names-mode 1))
  (let ((my/similar-names-max-difference 0))
    (should-not (my/similar-names-find "Seny" '("Sceny")))
    (should (my/similar-names-find "Pytania życiowe, ważne" '("Ważne pytania życiowe"))))
  (let ((my/similar-names-by-words nil))
    (should-not (my/similar-names-find "Pytania życiowe, ważne" '("Ważne pytania życiowe")))))

(provide 'test-similar-names)
;;; test-similar-names.el ends here
