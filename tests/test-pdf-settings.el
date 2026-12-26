;;; test-pdf-settings.el --- ERT tests for 717-pdf-settings -*- lexical-binding: t; -*-

;; Tests: 717-pdf-settings

;;; Commentary:

;; The commands of the menu are run with the prompts answered; the presets
;; go to a file in a temporary folder, this machine's changes to a state
;; file there.  Another machine is the same presets file with an empty
;; state.  No PDF is built: `my/org-export-build-pdf' is stood in for.
;;
;;   emacs -Q --batch --eval '(package-initialize)' -l ert \
;;     -l tests/test-pdf-settings.el -f ert-run-tests-batch-and-exit
;;
;; or all tests at once: hooks/check-all.

;;; Code:

(require 'ert)
(require 'cl-lib)

(load (expand-file-name "helper" (file-name-directory (or load-file-name buffer-file-name)))
      nil t)
(my/test-load-modules "205-notes" "212-transient" "716-org-export" "717-pdf-settings")

(defmacro my/ps-test--with (answers &rest body)
  "Run BODY with no presets of one's own and no changes.
ANSWERS are given in order to `completing-read', `read-string' and
`y-or-n-p'; one too many or too few fails the test."
  (declare (indent 1))
  `(let* ((dir (file-name-as-directory (make-temp-file "mypks-pdf-" t)))
          (my/pdf-presets-file (expand-file-name "pdf-presets.eld" dir))
          (my/ui-state-file (expand-file-name "ui-state.el" dir))
          (my/ui-state nil)
          (my/pdf-settings--kind 'notes)
          (my/pdf-settings--note nil)
          (answers ,answers)
          (inhibit-message t)
          (next (lambda (&rest _)
                  (unless answers (error "A question too many"))
                  (pop answers))))
     (unwind-protect
         (cl-letf (((symbol-function 'completing-read) next)
                   ((symbol-function 'read-string) next)
                   ((symbol-function 'y-or-n-p) next))
           ,@body
           (should-not answers))
       (delete-directory dir t))))

(defun my/ps-test--get (key &optional journal-p)
  "Return the setting KEY a PDF would be made with."
  (plist-get (my/org-export-settings journal-p) key))

(defun my/ps-test--file ()
  "Return the text of the presets file."
  (with-temp-buffer
    (insert-file-contents my/pdf-presets-file)
    (buffer-string)))

(ert-deftest my/ps-test-nothing-chosen ()
  "With nothing chosen a PDF has the look it has without this module."
  (my/ps-test--with nil
    (dolist (journal-p '(nil t))
      (should (equal (my/org-export-settings journal-p)
                     (let ((my/org-export-settings-function nil))
                       (my/org-export-settings journal-p)))))))

(ert-deftest my/ps-test-changes-of-this-machine ()
  "A change applies at once to one kind of note, is kept for the next
session, marked in the menu with the preset's value, and forgotten when
the preset's value is chosen again."
  (my/ps-test--with (list "12,5" "11")
    (my/pdf-settings-size)
    (should (equal (my/ps-test--get :size) 12.5))
    (should (equal (my/ps-test--get :size t) 11))
    (should (string-match-p "\\`Text size +12\\.5 pt \\* (11 pt) *\\'"
                            (substring-no-properties (my/pdf-settings--line :size))))
    (should (string-search "changed on this machine" (my/pdf-settings--heading)))
    (setq my/ui-state nil)
    (my/ui-state-load)
    (should (equal (my/ps-test--get :size) 12.5))
    (my/pdf-settings-size)
    (should-not (my/pdf-settings--changes 'notes))
    (should-not (file-exists-p my/pdf-presets-file))))

(ert-deftest my/ps-test-every-setting-can-be-changed ()
  "Each key of the menu changes its setting; the switches and the size of
the headings without a question, and round again."
  (my/ps-test--with (list "EB Garamond" "1.5" "2")
    (my/pdf-settings-font)
    (my/pdf-settings-spacing)
    (my/pdf-settings-margin)
    (my/pdf-settings-headings)
    (my/pdf-settings-numbers)
    (my/pdf-settings-page-numbers)
    (my/pdf-settings-toc)
    (should (equal (my/org-export-settings nil)
                   '(:font "EB Garamond" :size 11 :spacing 1.5 :margin 2
                     :headings normal :numbers t :page-numbers nil :toc t)))
    (my/pdf-settings-headings)
    (should (eq (my/ps-test--get :headings) 'small))
    (my/pdf-settings-headings)
    (my/pdf-settings-toc)
    (should (equal (my/pdf-settings--changes 'notes)
                   '(:font "EB Garamond" :spacing 1.5 :margin 2 :numbers t :page-numbers nil)))
    (my/pdf-settings-back)
    (should-not (my/pdf-settings--changes 'notes))))

(ert-deftest my/ps-test-values-refused ()
  "A number out of range, no number, and a font name with a LaTeX command
in it are refused and change nothing."
  (my/ps-test--with (list "200" "duży" "" "other (any installed font)"
                          "X}\\directlua{os.execute()")
    (dotimes (_ 3) (should-error (my/pdf-settings-size) :type 'user-error))
    (cl-letf (((symbol-function 'my/pdf-settings--installed-families) #'ignore))
      (should-error (my/pdf-settings-font) :type 'user-error))
    (should-not (my/pdf-settings--changes 'notes))))

(ert-deftest my/ps-test-any-installed-font ()
  "The last choice of the short list asks for any installed family."
  (my/ps-test--with (list "other (any installed font)" "DejaVu Serif")
    (cl-letf (((symbol-function 'my/pdf-settings--installed-families) #'ignore))
      (my/pdf-settings-font))
    (should (equal (my/ps-test--get :font) "DejaVu Serif"))))

(ert-deftest my/ps-test-new-preset-on-another-machine ()
  "Settings saved under a name are in use here without being changes, and
on another machine too; that machine's own change stays there."
  (my/ps-test--with (list "14" "Duży druk" "Do czytania z daleka\nw \"dwóch\" liniach" "10")
    (my/pdf-settings-size)
    (my/pdf-settings-save-as)
    (should-not (my/pdf-settings--changes 'notes))
    (let ((here my/ui-state))
      (setq my/ui-state nil)
      (should (equal (my/ps-test--get :size) 14))
      (should (equal (car (my/pdf-settings--in-use 'notes)) "Duży druk"))
      (should (equal (nth 1 (my/pdf-settings--in-use 'notes))
                     "Do czytania z daleka\nw \"dwóch\" liniach"))
      (my/pdf-settings-size)
      (should (equal (my/ps-test--get :size) 10))
      (setq my/ui-state here)
      (should (equal (my/ps-test--get :size) 14)))
    (should (equal (my/ps-test--get :size t) 11))))

(ert-deftest my/ps-test-names-refused ()
  "No name and a name in use save nothing."
  (my/ps-test--with (list " " "Standard")
    (should-error (my/pdf-settings-save-as) :type 'user-error)
    (should-error (my/pdf-settings-save-as) :type 'user-error)
    (should-not (file-exists-p my/pdf-presets-file))))

(ert-deftest my/ps-test-write-into-a-preset-and-delete-it ()
  "Changes written into a preset that comes with the configuration change
it everywhere, after a yes; deleted, it is as it came."
  (my/ps-test--with (list "3" nil t "Standard" t)
    (should-error (my/pdf-settings-save) :type 'user-error)
    (my/pdf-settings-margin)
    (my/pdf-settings-save)
    (should-not (file-exists-p my/pdf-presets-file))
    (my/pdf-settings-save)
    (should-not (my/pdf-settings--changes 'notes))
    (should (equal (my/ps-test--get :margin) 3))
    (should (= 1 (cl-count "Standard" (my/pdf-settings--presets)
                           :key #'car :test #'equal)))
    (my/pdf-settings-delete)
    (should (equal (my/ps-test--get :margin) 2.5))))

(ert-deftest my/ps-test-choose-drops-changes-after-a-yes ()
  "Another preset is in use after a yes about the changes; after a no
nothing happens.  Each kind of note has its own."
  (my/ps-test--with (list "14" "Paper" nil "Paper" t "Compact")
    (my/pdf-settings-size)
    (my/pdf-settings-choose)
    (should (equal (car (my/pdf-settings--in-use 'notes)) "Standard"))
    (should (equal (my/ps-test--get :size) 14))
    (my/pdf-settings-choose)
    (should (equal (my/ps-test--get :size) 12))
    (should (equal (my/ps-test--get :numbers) t))
    (my/pdf-settings-other-kind)
    (my/pdf-settings-choose)
    (should (equal (my/ps-test--get :size t) 10))
    (should (equal (my/ps-test--get :size) 12))))

(ert-deftest my/ps-test-file-from-elsewhere ()
  "Of a file that came from another machine only valid values are used:
none that would be a command in LaTeX, no unknown setting.  A line that
cannot be read costs that line only, and stays in the file when another
is written, as comments do."
  (my/ps-test--with (list "Paper")
    (with-temp-file my/pdf-presets-file
      (insert ";; mine\n"
              "(preset \"Zły\" \"d\" (:font \"X}\\\\directlua{}\" :size \"11pt\" :margin 99 "
              ":headings (big) :toc maybe :spacing 1.5 :nowe 3))\n"
              "(preset \"Urwany\" \"d\" (:size 1\n"
              "(preset \"Nieparzysty\" \"d\" (:numbers))\n"
              "(use notes \"Zły\")\n"
              "(future \"thing\")\n"))
    (should (equal (my/pdf-settings--own-presets)
                   '(("Zły" "d" (:spacing 1.5)) ("Nieparzysty" "d" nil))))
    (should (equal (my/org-export-settings nil)
                   (plist-put (copy-sequence my/org-export-default-settings) :spacing 1.5)))
    (my/pdf-settings-choose)
    (let ((text (my/ps-test--file)))
      (should (string-prefix-p ";; mine\n" text))
      (should (string-search "\"Urwany\"" text))
      (should (string-search "(future \"thing\")" text))
      (should-not (string-search "(use notes \"Zły\")" text)))))

(ert-deftest my/ps-test-lines-merged-by-git ()
  "After a merge that kept the lines of two machines the later line of a
preset, and of what is in use, counts; a preset in use that is gone gives
way to the default one."
  (my/ps-test--with nil
    (with-temp-file my/pdf-presets-file
      (insert "(preset \"A\" \"\" (:size 12))\n(use notes \"Standard\")\n"
              "(preset \"A\" \"\" (:size 13))\n(use notes \"A\")\n(use journal \"Gone\")\n"))
    (should (equal (my/ps-test--get :size) 13))
    (should (equal (car (my/pdf-settings--in-use 'journal)) "Journal"))))

(ert-deftest my/ps-test-shipped-presets-are-valid ()
  "Every preset that comes with the configuration has a description and
only values that can be used, with fonts of the short list."
  (pcase-dolist (`(,_ ,description ,settings) my/pdf-presets-shipped)
    (should-not (string-empty-p description))
    (should (equal (my/pdf-settings--clean settings) settings))
    (when (plist-get settings :font)
      (should (member (plist-get settings :font) (my/org-export-font-names)))))
  (should (equal (my/pdf-settings--clean my/org-export-default-settings)
                 my/org-export-default-settings)))

(ert-deftest my/ps-test-opened-from-a-note ()
  "The menu shows the settings of the kind of note it is opened from, and
without a note nothing can be made."
  (my/ps-test--with nil
    (cl-letf (((symbol-function 'transient-setup) #'ignore))
      (let ((file (expand-file-name "a.org" dir)))
        (with-temp-file file (insert "#+title: A\n#+filetags: :journal:\n"))
        (with-current-buffer (find-file-noselect file)
          (my/pdf-settings)
          (should (eq my/pdf-settings--kind 'journal))
          (should (equal (my/pdf-settings--note-file) file))
          (kill-buffer)))
      (with-temp-buffer
        (my/pdf-settings)
        (should-error (my/pdf-settings-view) :type 'user-error)
        (should-error (my/pdf-settings-export) :type 'user-error)))))

(ert-deftest my/ps-test-view-in-place-of-the-note ()
  "v shows the temporary PDF in the note's window, reads it again when it
is made anew, and still means the same note when the menu is opened from
the PDF.  A build that fails shows nothing."
  (my/ps-test--with nil
    (let* ((my/pdf-settings--preview-file (expand-file-name "preview.txt" dir))
           (file (expand-file-name "a.org" dir))
           (text "one")
           (made nil))
      (with-temp-file file (insert "#+title: A\n"))
      (cl-letf (((symbol-function 'transient-setup) #'ignore)
                ((symbol-function 'my/org-export-build-pdf)
                 (lambda (note pdf)
                   (push note made)
                   (when text
                     (with-temp-file pdf (insert text))
                     pdf))))
        (save-window-excursion
          (delete-other-windows)
          (find-file file)
          (my/pdf-settings)
          (let ((window (selected-window))
                (note (current-buffer)))
            (setq text nil)
            (my/pdf-settings-view)
            (should (eq (window-buffer window) note))
            (setq text "one")
            (my/pdf-settings-view)
            (should (equal (buffer-file-name (window-buffer window))
                           my/pdf-settings--preview-file))
            (with-current-buffer (window-buffer window)
              (my/pdf-settings)
              (setq text "second")
              (my/pdf-settings-view)
              (should (equal (buffer-string) "second")))
            (should (= (count-windows) 1))
            (should (equal (seq-uniq made) (list file)))
            (kill-buffer (window-buffer window))
            (kill-buffer note)))))))

(ert-deftest my/ps-test-switch ()
  "Off: no menu entry, and PDFs have the default look; the changes come
back with the module."
  (my/ps-test--with (list "14")
    (my/pdf-settings-size)
    (let ((entry (lambda () (ignore-errors (transient-get-suffix 'my/notes-export-menu "s")))))
      (should (funcall entry))
      (unwind-protect
          (progn (my/pdf-settings-mode -1)
                 (should-not (funcall entry))
                 (should (equal (my/ps-test--get :size) 11)))
        (my/pdf-settings-mode 1))
      (should (funcall entry))
      (should (equal (my/ps-test--get :size) 14)))))

(provide 'test-pdf-settings)
;;; test-pdf-settings.el ends here
