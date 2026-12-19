;;; test-standard-pages.el --- ERT tests for 645-standard-pages -*- lexical-binding: t; -*-

;; Tests: 645-standard-pages

;;; Commentary:

;; 645-standard-pages.el counts the prose of a note -- words and
;; characters as the exported document shows them -- and the growth of
;; the note since its writing session began.  These tests check: what
;; is left out (front matter, drawers, comments, empty lines); markup
;; inside a line read as the export shows it (links, citations,
;; footnotes, Markdown links); the growth (begun by the first count,
;; net of deletions, over the whole note when narrowed, kept by a re-run
;; of the major mode, restarted by the command); the mode-line text of
;; the growth; the switch.
;;
;;   emacs -Q --batch --eval '(package-initialize)' -l ert \
;;     -l tests/test-standard-pages.el -f ert-run-tests-batch-and-exit
;;
;; or all tests at once: hooks/check-all.

;;; Code:

(require 'ert)
(require 'org)

(load (expand-file-name "helper" (file-name-directory (or load-file-name buffer-file-name)))
      nil t)
(my/test-load-modules "645-standard-pages")

(defmacro my/sp-test-with-org (text &rest body)
  "Run BODY in an Org buffer holding TEXT."
  (declare (indent 1))
  `(with-temp-buffer
     (org-mode)
     (insert ,text)
     ,@body))

(defconst my/sp-test-note
  (concat "#+title:      Opowiadanie o czymś\n"
          "#+date:       [2026-12-19 Sat 10:00]\n"
          "#+filetags:   :proza:\n"
          "#+identifier: 20261219T100000\n"
          "\n"
          ":PROPERTIES:\n"
          ":CUSTOM_ID: start\n"
          ":END:\n"
          "* Początek\n"
          "Raz dwa trzy.\n"
          "\n"
          "# komentarz który nie wejdzie\n"
          "Cztery pięć.\n")
  "A Denote note: front matter, a drawer, a heading, two paragraphs.")

(ert-deftest my/sp-test-prose-only ()
  "Front matter, drawers, comments and empty lines are not counted."
  (my/sp-test-with-org my/sp-test-note
    ;; Heading "Początek" (1) + "Raz dwa trzy" (3) + "Cztery pięć" (2).
    (should (= (my/standard-pages-words (point-min) (point-max)) 6))
    ;; Three lines of prose: their lengths and two breaks between them.
    (should (= (my/standard-pages-characters (point-min) (point-max))
               (+ (length "Początek") (length "Raz dwa trzy.")
                  (length "Cztery pięć.") 2)))))

(ert-deftest my/sp-test-markup ()
  "Links, citations and footnotes count as the export shows them."
  (my/sp-test-with-org
      (concat "Zob. [[denote:20261219T101530][Problem wielkiego bogactwa]] tu.\n"
              "Obraz [[file:rys.png]] i cytat [cite:@kowalski2020, s. 12] koniec[fn:1].\n"
              "Przypis[fn:: w środku tekstu] oraz [strona](https://example.org).\n")
    ;; Line 1: Zob. + 3 words of the description + tu = 5.
    ;; Line 2: Obraz link i cytat cite koniec = 6.
    ;; Line 3: Przypis w środku tekstu oraz strona = 6.
    (should (= (my/standard-pages-words (point-min) (point-max)) 17))
    (should (= (my/standard-pages-characters (point-min) (point-max))
               (+ (length "Zob. Problem wielkiego bogactwa tu.")
                  (length "Obraz link i cytat cite koniec.")
                  (length "Przypis w środku tekstu oraz strona.")
                  2)))))

(ert-deftest my/sp-test-markup-case ()
  "A replacement keeps its own case, whatever the case of the link."
  (should (equal (my/standard-pages--reading-text "A [[FILE:X.PNG]] B") "A link B")))

(ert-deftest my/sp-test-growth ()
  "Growth: begun by the first count, net of deletions."
  (my/sp-test-with-org my/sp-test-note
    (should (= (my/standard-pages-session-growth) 0))
    (should (equal (my/standard-pages-growth-string) ""))
    (goto-char (point-max))
    (insert "Sześć siedem osiem dziewięć.\n")
    (should (= (my/standard-pages-session-growth) 4))
    (should (equal (my/standard-pages-growth-string) " +4"))
    ;; Delete the first paragraph (three words): net growth +1.
    (goto-char (point-min))
    (search-forward "Raz dwa trzy.\n")
    (delete-region (match-beginning 0) (match-end 0))
    (should (= (my/standard-pages-session-growth) 1))
    ;; Delete more than was written: a minus.
    (search-forward "Cztery pięć.\n")
    (delete-region (match-beginning 0) (match-end 0))
    (should (equal (my/standard-pages-growth-string) " -1"))))

(ert-deftest my/sp-test-growth-narrowed ()
  "Growth counts the whole note even when only a part is visible."
  (my/sp-test-with-org my/sp-test-note
    (my/standard-pages-session-growth)
    (goto-char (point-max))
    (insert "Nowe słowo.\n")
    (goto-char (point-min))
    (search-forward "Raz")
    (narrow-to-region (line-beginning-position) (line-end-position))
    (should (= (my/standard-pages-words (point-min) (point-max)) 3))
    (should (= (my/standard-pages-session-growth) 2))))

(ert-deftest my/sp-test-growth-survives-mode ()
  "Re-running the major mode, as `revert-buffer' does, keeps the session."
  (my/sp-test-with-org my/sp-test-note
    (my/standard-pages-session-growth)
    (goto-char (point-max))
    (insert "Jedno dwa.\n")
    (org-mode)
    (should (= (my/standard-pages-session-growth) 2))))

(ert-deftest my/sp-test-restart ()
  "The command counts from the present length."
  (my/sp-test-with-org my/sp-test-note
    (my/standard-pages-session-growth)
    (goto-char (point-max))
    (insert "Jedno dwa.\n")
    (should (= (my/standard-pages-session-growth) 2))
    (let ((inhibit-message t))
      (my/standard-pages-session-restart))
    (should (= (my/standard-pages-session-growth) 0))
    (insert "Trzy.\n")
    (should (= (my/standard-pages-session-growth) 1))))

(ert-deftest my/sp-test-separate-buffers ()
  "Two notes have two sessions, with nothing started by hand."
  (my/sp-test-with-org my/sp-test-note
    (my/standard-pages-session-growth)
    (insert "Jedno.\n")
    (let ((first (current-buffer)))
      (my/sp-test-with-org "Inna notatka, dłuższa niż tamta.\n"
        (should (= (my/standard-pages-session-growth) 0))
        (insert "Dalej.\n")
        (should (= (my/standard-pages-session-growth) 1))
        (with-current-buffer first
          (should (= (my/standard-pages-session-growth) 1)))))))

(ert-deftest my/sp-test-cache-follows-edits ()
  "A cached count is replaced as soon as the text changes."
  (my/sp-test-with-org "Raz dwa.\n"
    (should (= (my/standard-pages-words (point-min) (point-max)) 2))
    (goto-char (point-max))
    (insert "Trzy.\n")
    (should (= (my/standard-pages-words (point-min) (point-max)) 3))))

(ert-deftest my/sp-test-switch ()
  "Off: the module does not count in the mode line; on again: it does."
  (my/sp-test-with-org "Raz dwa.\n"
    (unwind-protect
        (progn
          (my/standard-pages-mode -1)
          (should-not (my/standard-pages-active-p))
          (should-error (my/standard-pages-session-restart) :type 'user-error)
          (my/standard-pages-mode 1)
          (should (my/standard-pages-active-p)))
      (my/standard-pages-mode 1))))

(ert-deftest my/sp-test-not-in-other-modes ()
  "A buffer outside `my/standard-pages-modes' is not counted."
  (with-temp-buffer
    (emacs-lisp-mode)
    (should-not (my/standard-pages-active-p))))

(provide 'test-standard-pages)
;;; test-standard-pages.el ends here
