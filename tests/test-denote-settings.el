;;; test-denote-settings.el --- ERT tests for the settings of 204-denote -*- lexical-binding: t; -*-

;; Tests: 204-denote

;;; Commentary:

;; 204-denote sets Denote and Org up.  Tested is what the rest relies
;; on: Denote's folder is the notes folder; an `elisp:' link in a note
;; asks before it runs (a note from elsewhere could carry one);
;; electric indentation is off in Org, by a named function on the hook.
;;
;; Since 2026-12-06c it also has `my/denote-link-to-heading' (C-c n i
;; l h): denote-org's command, then the note it opened is saved when it
;; had no unsaved change and closed when it was not open before.  The
;; two prompts of denote-org are answered by advice, not `cl-letf'
;; (TESTING.org, rule 13).
;;
;; Since 2026-12-14e a link to a heading of the same note is Org's
;; internal [[#CUSTOM_ID][Heading]], not a denote: link to the note
;; itself; since 2026-12-14f it has its own key, l i
;; (`my/denote-link-to-heading-here'), and a capture buffer counts as
;; the note its entry goes into.
;;
;;   emacs -Q --batch --eval '(package-initialize)' -l ert \
;;     -l tests/test-denote-settings.el -f ert-run-tests-batch-and-exit
;;
;; or all tests at once: hooks/check-all.

;;; Code:

(require 'ert)
(require 'cl-lib)
(require 'org)

(load (expand-file-name "helper" (file-name-directory (or load-file-name buffer-file-name)))
      nil t)
(my/test-load-modules "204-denote")

(ert-deftest my/ds-test-denote-folder-is-the-notes-folder ()
  "Denote's folder is the notes folder."
  (skip-unless (locate-library "denote"))
  (require 'denote)
  (should (equal (file-name-as-directory (expand-file-name denote-directory))
                 (file-name-as-directory (expand-file-name my-notes-dir)))))

(ert-deftest my/ds-test-elisp-link-asks-first ()
  "Following an elisp: link asks first; answered no, nothing runs."
  (should (eq org-link-elisp-confirm-function #'y-or-n-p))
  (defvar my/ds-test--ran)
  (let ((my/ds-test--ran nil) (asked nil))
    (cl-letf (((symbol-function 'y-or-n-p) (lambda (&rest _) (setq asked t) nil)))
      (with-temp-buffer
        (org-mode)
        (insert "[[elisp:(setq my/ds-test--ran t)][kliknij]]")
        (goto-char 3)
        (ignore-errors (org-open-at-point))))
    (should asked)
    (should-not my/ds-test--ran)))

(ert-deftest my/ds-test-no-electric-indent-in-org ()
  "In Org, electric indentation is off, by a named function on the hook."
  (should (memq #'my/org-no-electric-indent org-mode-hook))
  (with-temp-buffer
    (org-mode)
    (should-not electric-indent-mode)
    (should-not electric-indent-chars)))

;; Note prompts newest note first (2026-12-06e): by the identifier at
;; the start of the name, not by the time the file was last written.

(ert-deftest my/ds-test-note-prompt-newest-first ()
  "Denote's note prompt sorts by the name, so by creation, newest first.
An old journal entry written yesterday stays below a note of last week,
whatever silo either is in."
  (should (eq (alist-get 'display-sort-function denote-file-prompt-extra-metadata)
              #'my/denote-sort-newest-first))
  (should (equal (my/denote-sort-newest-first
                  (list "journal/20211206T090000--pogrzeb__journal.org"
                        "pks/20261203T101500--kant__filozofia.org"
                        "README.org"
                        "journal/20261130T080000--2026-11-30__journal.org"))
                 '("pks/20261203T101500--kant__filozofia.org"
                   "journal/20261130T080000--2026-11-30__journal.org"
                   "journal/20211206T090000--pogrzeb__journal.org"
                   "README.org"))))

(ert-deftest my/ds-test-note-prompt-order-reaches-completion ()
  "The order is the one the completion table hands to Vertico, ignoring
the time the files were last written."
  (let* ((dir (file-name-as-directory (make-temp-file "my-ds-sort" t)))
         (old (expand-file-name "20211206T090000--stary__journal.org" dir))
         (new (expand-file-name "20261203T101500--nowy__pks.org" dir)))
    (unwind-protect
        (progn
          (with-temp-file new (insert "#+title: Nowy\n"))
          (with-temp-file old (insert "#+title: Stary\n"))
          ;; The old note is the one written last.
          (set-file-times new (encode-time '(0 0 10 1 12 2026 nil nil t)))
          (set-file-times old (encode-time '(0 0 10 5 12 2026 nil nil t)))
          (let* ((table (apply #'denote-get-completion-table
                               (list (file-name-nondirectory old) (file-name-nondirectory new))
                               denote-file-prompt-extra-metadata))
                 (sorter (completion-metadata-get (completion-metadata "" table nil)
                                                  'display-sort-function))
                 (default-directory dir))
            (should (equal (funcall sorter (list (file-name-nondirectory old)
                                                 (file-name-nondirectory new)))
                           (list (file-name-nondirectory new)
                                 (file-name-nondirectory old))))))
      (delete-directory dir t))))

(defvar my/ds-test--answers nil
  "The note and the heading the prompts of denote-org answer, in turn.")

(defun my/ds-test--answer (&rest _)
  "Answer a prompt of denote-org with the next of `my/ds-test--answers'."
  (pop my/ds-test--answers))

(defmacro my/ds-test-with-notes (&rest body)
  "Run BODY with a source and a target note in a fresh folder.
`source' and `target' are bound to their file names; the target note
has one heading, \"Kant\", without properties.  Every buffer of the
two files is killed afterwards."
  (declare (indent 0))
  `(let* ((dir (file-name-as-directory (make-temp-file "my-ds-notes" t)))
          (denote-directory dir)
          (source (expand-file-name "20260101T100000--zrodlo__test.org" dir))
          (target (expand-file-name "20260102T100000--cel__test.org" dir)))
     (with-temp-file source
       (insert "#+title: Zrodlo\n#+identifier: 20260101T100000\n\n"))
     (with-temp-file target
       (insert "#+title: Cel\n#+identifier: 20260102T100000\n\n* Kant\nTekst.\n"))
     (advice-add 'denote-file-prompt :override #'my/ds-test--answer)
     (advice-add 'denote-org-outline-prompt :override #'my/ds-test--answer)
     (unwind-protect
         (progn ,@body)
       (advice-remove 'denote-file-prompt #'my/ds-test--answer)
       (advice-remove 'denote-org-outline-prompt #'my/ds-test--answer)
       (dolist (file (list source target))
         (when-let* ((buffer (get-file-buffer file)))
           (with-current-buffer buffer (set-buffer-modified-p nil))
           (kill-buffer buffer)))
       (delete-directory dir t))))

(defun my/ds-test--link-from (source target)
  "Run `my/denote-link-to-heading' in SOURCE, choosing \"Kant\" of TARGET.
Return the text the source buffer holds afterwards."
  (setq my/ds-test--answers (list target "5\t* Kant"))
  (with-current-buffer (find-file-noselect source)
    (goto-char (point-max))
    (my/denote-link-to-heading)
    (buffer-string)))

(defun my/ds-test--file-text (file)
  "Return the text of FILE on disk."
  (with-temp-buffer (insert-file-contents file) (buffer-string)))

(ert-deftest my/ds-test-heading-link-target-saved-and-closed ()
  "The link names the heading's CUSTOM_ID; the target note, not open
before, has that CUSTOM_ID on disk and no buffer left."
  (skip-unless (locate-library "denote-org"))
  (require 'denote-org)
  (my/ds-test-with-notes
    (let* ((text (my/ds-test--link-from source target))
           (on-disk (my/ds-test--file-text target)))
      (should (string-match "\\[\\[denote:20260102T100000::#\\(h:[^]]+\\)\\]\\[Cel::Kant\\]\\]" text))
      (should (string-search (concat ":CUSTOM_ID: " (match-string 1 text)) on-disk))
      (should-not (get-file-buffer target)))))

(ert-deftest my/ds-test-heading-link-open-target-saved-and-kept ()
  "A target note open and saved before is saved and stays open."
  (skip-unless (locate-library "denote-org"))
  (require 'denote-org)
  (my/ds-test-with-notes
    (let ((buffer (find-file-noselect target)))
      (my/ds-test--link-from source target)
      (should (buffer-live-p buffer))
      (should-not (buffer-modified-p buffer))
      (should (string-search ":CUSTOM_ID: h:" (my/ds-test--file-text target))))))

(ert-deftest my/ds-test-heading-link-unsaved-target-left-alone ()
  "A target note with unsaved changes of its own is not saved: the
CUSTOM_ID waits with those changes, as the owner left them."
  (skip-unless (locate-library "denote-org"))
  (require 'denote-org)
  (my/ds-test-with-notes
    (let ((buffer (find-file-noselect target)))
      (with-current-buffer buffer
        (goto-char (point-max))
        (insert "Niezapisane.\n"))
      (my/ds-test--link-from source target)
      (should (buffer-modified-p buffer))
      (should-not (string-search "CUSTOM_ID" (my/ds-test--file-text target)))
      (should (with-current-buffer buffer
                (string-search ":CUSTOM_ID: h:" (buffer-string)))))))

(ert-deftest my/ds-test-heading-link-needs-denote-4-3 ()
  "With a Denote older than 4.3 the command says so before any prompt.
denote-org calls `denote-link--ol-format-heading-description', which
Denote has only since 4.3.0; without it the command used to fail after
both prompts with a void function (2026-12-06)."
  (skip-unless (locate-library "denote-org"))
  (require 'denote-org)
  (let ((definition (symbol-function 'denote-link--ol-format-heading-description))
        (asked nil))
    (unwind-protect
        (progn
          (fmakunbound 'denote-link--ol-format-heading-description)
          (advice-add 'denote-file-prompt :override
                      (lambda (&rest _) (setq asked t) nil)
                      '((name . my/ds-test--asked)))
          (let ((err (should-error (my/denote-link-to-heading) :type 'user-error)))
            (should (string-match-p "Denote 4.3 or newer" (cadr err))))
          (should-not asked))
      (advice-remove 'denote-file-prompt 'my/ds-test--asked)
      (fset 'denote-link--ol-format-heading-description definition))))

(defun my/ds-test--link-here (source text &optional region)
  "Write TEXT into SOURCE, then run `my/denote-link-to-heading-here' there.
The heading chosen is the one on line 4 of TEXT.  With REGION, a
string, it is inserted at the end and selected before the command.
Return the text the source buffer holds afterwards."
  (with-temp-file source (insert text))
  (setq my/ds-test--answers (list "4\t* heading"))
  (with-current-buffer (find-file-noselect source)
    (goto-char (point-max))
    (when region
      (insert region)
      (set-mark (- (point) (length region)))
      (activate-mark))
    (my/denote-link-to-heading-here)
    (buffer-string)))

(ert-deftest my/ds-test-heading-link-here-is-internal ()
  "l i: the link is Org's internal [[#CUSTOM_ID][Heading]]: no
denote: part, the heading's text alone as description (no note title,
no tags), and the CUSTOM_ID written under the heading of the same note."
  (skip-unless (locate-library "denote-org"))
  (require 'denote-org)
  (my/ds-test-with-notes
    (let ((text (my/ds-test--link-here
                 source
                 "#+title: Zrodlo\n#+identifier: 20260101T100000\n\n* System speenhamlandzki :ekonomia:\nTekst.\n")))
      (should-not (string-search "denote:" text))
      (should (string-match "\\[\\[#\\(h:[^]]+\\)\\]\\[System speenhamlandzki\\]\\]" text))
      (should (string-search (concat ":CUSTOM_ID: " (match-string 1 text)) text)))))

(ert-deftest my/ds-test-heading-link-here-existing-id ()
  "l i: a CUSTOM_ID already under the heading is the link's target."
  (skip-unless (locate-library "denote-org"))
  (require 'denote-org)
  (my/ds-test-with-notes
    (let ((text (my/ds-test--link-here
                 source
                 "#+title: Zrodlo\n#+identifier: 20260101T100000\n\n* Kant\n:PROPERTIES:\n:CUSTOM_ID: h:fixed\n:END:\nTekst.\n")))
      (should (string-search "[[#h:fixed][Kant]]" text))
      (should (= 1 (cl-count-if (lambda (line) (string-search ":CUSTOM_ID:" line))
                                 (split-string text "\n")))))))

(ert-deftest my/ds-test-heading-link-here-region-kept ()
  "l i: a region selected before the command stays the description."
  (skip-unless (locate-library "denote-org"))
  (require 'denote-org)
  (my/ds-test-with-notes
    (let ((text (my/ds-test--link-here
                 source
                 "#+title: Zrodlo\n#+identifier: 20260101T100000\n\n* Kant\n:PROPERTIES:\n:CUSTOM_ID: h:fixed\n:END:\nTekst.\n"
                 "patrz wyżej")))
      (should (string-suffix-p "[[#h:fixed][patrz wyżej]]" text)))))

(ert-deftest my/ds-test-heading-link-here-leaves-other-text ()
  "The rewrite touches only the link just inserted: a denote: link that
was already in the note, right after point, stays as it was."
  (skip-unless (locate-library "denote-org"))
  (require 'denote-org)
  (let ((old "[[denote:20260102T100000::#h:x][Cel::Kant]]"))
    (with-temp-buffer
      (org-mode)
      (insert old)
      (my/denote--internal-heading-link 1 1 "20260102T100000" nil)
      (should (equal (buffer-string) old)))))

(ert-deftest my/ds-test-heading-link-other-note-stays-denote ()
  "A link to a heading of another note keeps its denote: form, even
when the text between the positions is exactly that link."
  (let ((old "[[denote:20260102T100000::#h:x][Cel::Kant]]"))
    (with-temp-buffer
      (org-mode)
      (insert old)
      (my/denote--internal-heading-link 1 (point-max) "20260101T100000" nil)
      (should (equal (buffer-string) old)))))

(defmacro my/ds-test-in-capture-of (source text &rest body)
  "Run BODY in a buffer like a capture of SOURCE, holding TEXT.
As `org-capture' does, by its own `org-capture-get-indirect-buffer':
an indirect buffer of SOURCE's buffer, narrowed to an entry added at
its end, point in that entry.  The capture buffer is killed afterwards."
  (declare (indent 2))
  `(progn
     (require 'org-capture)
     (with-temp-file ,source (insert ,text))
     (let* ((base (find-file-noselect ,source))
            (capture (org-capture-get-indirect-buffer base "CAPTURE")))
       (unwind-protect
           (with-current-buffer capture
             (goto-char (point-max))
             (let ((entry (point)))
               (insert "* Nowy termin\nPatrz: ")
               (narrow-to-region entry (point-max)))
             ,@body)
         (kill-buffer capture)))))

(ert-deftest my/ds-test-heading-link-here-in-capture ()
  "l i in a capture buffer: the headings are those of the note the entry
goes into, its whole buffer, and the link is internal."
  (skip-unless (locate-library "denote-org"))
  (require 'denote-org)
  (my/ds-test-with-notes
    (my/ds-test-in-capture-of source
        "#+title: Zrodlo\n#+identifier: 20260101T100000\n\n* Kant\nTekst.\n"
      (setq my/ds-test--answers (list "4\t* Kant"))
      (my/denote-link-to-heading-here)
      (should (string-match "Patrz: \\[\\[#\\(h:[^]]+\\)\\]\\[Kant\\]\\]\\'" (buffer-string)))
      (let ((id (match-string 1 (buffer-string))))
        (save-restriction
          (widen)
          (should (string-search (concat ":CUSTOM_ID: " id) (buffer-string))))))))

(ert-deftest my/ds-test-heading-link-to-capture-target-is-internal ()
  "l h in a capture buffer, choosing the note the entry goes into: the
link is internal too (the link of the glossary of 2026-12-14)."
  (skip-unless (locate-library "denote-org"))
  (require 'denote-org)
  (my/ds-test-with-notes
    (my/ds-test-in-capture-of source
        "#+title: Zrodlo\n#+identifier: 20260101T100000\n\n* Kant\nTekst.\n"
      (setq my/ds-test--answers (list source "4\t* Kant"))
      (my/denote-link-to-heading)
      (should (string-match-p "Patrz: \\[\\[#h:[^]]+\\]\\[Kant\\]\\]\\'" (buffer-string))))))

(ert-deftest my/ds-test-heading-link-here-needs-a-note ()
  "l i in a buffer with no note behind it says so."
  (skip-unless (locate-library "denote-org"))
  (require 'denote-org)
  (with-temp-buffer
    (org-mode)
    (should-error (my/denote-link-to-heading-here) :type 'user-error)))

(ert-deftest my/ds-test-heading-link-in-insert-menu ()
  "Insert → l h runs `my/denote-link-to-heading' once 212-transient loads."
  (my/test-load-modules "205-notes" "212-transient")
  (skip-unless (fboundp 'my/notes-insert-menu))
  (should (eq (my/transient--layout-command
               (transient-get-suffix 'my/notes-insert-menu "lh"))
              #'my/denote-link-to-heading)))

(ert-deftest my/ds-test-heading-link-here-in-insert-menu ()
  "Insert → l i runs `my/denote-link-to-heading-here'."
  (my/test-load-modules "205-notes" "212-transient")
  (skip-unless (fboundp 'my/notes-insert-menu))
  (should (eq (my/transient--layout-command
               (transient-get-suffix 'my/notes-insert-menu "li"))
              #'my/denote-link-to-heading-here)))

(ert-deftest my/ds-test-heading-link-here-through-the-menu ()
  "The keys themselves, Insert menu then l i, in a note: an internal
link.  The direct call is not enough -- C-u typed before the menu was
lost on its way to l h, which no direct call shows (2026-12-14f)."
  (skip-unless (locate-library "denote-org"))
  (require 'denote-org)
  (my/test-load-modules "205-notes" "212-transient")
  (skip-unless (fboundp 'my/notes-insert-menu))
  (my/ds-test-with-notes
    (with-temp-file source
      (insert "#+title: Zrodlo\n#+identifier: 20260101T100000\n\n* Kant\nTekst.\n"))
    (setq my/ds-test--answers (list "4\t* Kant"))
    ;; Keys go to the buffer of the selected window, not to the
    ;; buffer of `with-current-buffer'.
    (with-current-buffer (switch-to-buffer (find-file-noselect source))
      (goto-char (point-max))
      (let ((map (make-sparse-keymap)))
        (define-key map (kbd "C-c z") #'my/notes-insert-menu)
        (use-local-map map)
        (execute-kbd-macro (kbd "C-c z l i")))
      (should (string-match-p "\\[\\[#h:[^]]+\\]\\[Kant\\]\\]\\'" (buffer-string))))))

(provide 'test-denote-settings)
;;; test-denote-settings.el ends here
