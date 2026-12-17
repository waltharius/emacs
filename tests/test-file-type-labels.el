;;; test-file-type-labels.el --- ERT tests for 646-file-type-labels -*- lexical-binding: t; -*-

;; Tests: 646-file-type-labels

;;; Commentary:

;; 646-file-type-labels.el puts the type of each file (ORG, MD, PDF ...)
;; after the date in Denote's prompts for a note, by setting the
;; affixation function of `denote-file-prompt-extra-metadata' to one
;; that calls Denote's.  These tests check: the label (capitals, padded
;; to four, encryption suffix dropped, the face of a note type or of any
;; other file); the lines Denote's prompt gets (Denote's date kept, the
;; label after it, the keywords kept); the switch, which puts Denote's
;; own function back and leaves the rest of the metadata (the sorting of
;; 204-denote.el) alone; the sequence prompts of denote-sequence.
;;
;;   emacs -Q --batch --eval '(package-initialize)' -l ert \
;;     -l tests/test-file-type-labels.el -f ert-run-tests-batch-and-exit
;;
;; or all tests at once: hooks/check-all.

;;; Code:

(require 'ert)
(require 'denote)

(load (expand-file-name "helper" (file-name-directory (or load-file-name buffer-file-name)))
      nil t)
(my/test-load-modules "646-file-type-labels")

(ert-deftest my/ftl-test-label ()
  "Capitals, four wide, without .gpg; a note's face or another's."
  (let ((org (my/file-type-labels-label "/n/pks/20260527T100000--a__x.org"))
        (pdf (my/file-type-labels-label "/n/pks/20260527T100000--a__x.pdf"))
        (gpg (my/file-type-labels-label "/n/pks/20260527T100000--a__x.org.gpg"))
        (md (my/file-type-labels-label "/n/pks/20260527T100000--a__x.md"))
        (bare (my/file-type-labels-label "/n/pks/README")))
    (should (equal (substring-no-properties org) "ORG "))
    (should (equal (substring-no-properties pdf) "PDF "))
    (should (equal (substring-no-properties gpg) "ORG "))
    (should (equal (substring-no-properties md) "MD  "))
    (should (equal (substring-no-properties bare) "    "))
    (should (eq (get-text-property 0 'face org) 'my/file-type-labels-note))
    (should (eq (get-text-property 0 'face gpg) 'my/file-type-labels-note))
    (should (eq (get-text-property 0 'face pdf) 'my/file-type-labels-other))))

(ert-deftest my/ftl-test-prompt-lines ()
  "The prompt's lines: Denote's date, then the label, then the title;
the keywords as Denote gives them."
  (let* ((files '("docu/20260527T100000--pqc__en_it.org"
                  "docu/20260527T100000--pqc__en_it.pdf"))
         (affixate (alist-get 'affixation-function denote-file-prompt-extra-metadata))
         (ours (funcall affixate files))
         (denotes (denote-file-prompt-affixate files)))
    (should (eq affixate 'my/file-type-labels-affixate))
    (should (equal (mapcar #'substring-no-properties (mapcar #'cadr ours))
                   (list (concat (substring-no-properties (cadr (nth 0 denotes))) "ORG  ")
                         (concat (substring-no-properties (cadr (nth 1 denotes))) "PDF  "))))
    (should (string-prefix-p "2026-05-27" (substring-no-properties (cadr (car ours)))))
    (should (equal (mapcar #'car ours) files))
    (should (equal (mapcar #'caddr ours) (mapcar #'caddr denotes)))))

(ert-deftest my/ftl-test-switch ()
  "Off: Denote's own function, the sorting set elsewhere kept.  On: ours."
  (let ((sort (alist-get 'display-sort-function denote-file-prompt-extra-metadata)))
    (unwind-protect
        (progn
          (my/file-type-labels-mode -1)
          (should (eq (alist-get 'affixation-function denote-file-prompt-extra-metadata)
                      'denote-file-prompt-affixate))
          (should (eq (alist-get 'display-sort-function denote-file-prompt-extra-metadata) sort))
          (my/file-type-labels-mode 1)
          (should (eq (alist-get 'affixation-function denote-file-prompt-extra-metadata)
                      'my/file-type-labels-affixate))
          (should (eq (alist-get 'display-sort-function denote-file-prompt-extra-metadata) sort)))
      (my/file-type-labels-mode 1))))

(ert-deftest my/ftl-test-sequence-prompt ()
  "denote-sequence loaded after the module: its prompt gets the labels."
  (skip-unless (locate-library "denote-sequence"))
  (require 'denote-sequence)
  (should (eq (alist-get 'affixation-function denote-sequence-file-prompt-extra-metadata)
              'my/file-type-labels-sequence-affixate))
  (let ((line (car (my/file-type-labels-sequence-affixate
                    '("pks/20260527T100000==1a--kant__x.org")))))
    (should (string-match-p "ORG  \\'" (substring-no-properties (cadr line))))))

(provide 'test-file-type-labels)
;;; test-file-type-labels.el ends here
