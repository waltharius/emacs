;;; 717-pdf-settings.el --- How a PDF looks, chosen in a menu -*- lexical-binding: t; -*-

;; MyPKS-Requires: 716-org-export
;; MyPKS-Optional: yes
;; MyPKS-Switch: my/pdf-settings-mode
;; Docs: ~/.emacs.d/function_helper.org::#pdf-settings

;;; Commentary:
;; `my/pdf-settings' (C-c n x s) opens a menu at the right edge of the
;; frame: the font, its size, line spacing, margins, headings, page
;; numbers and the table of contents of a PDF.  v makes a temporary PDF of
;; the note and shows it in place of the note, so a setting can be changed
;; and looked at again without leaving the menu.
;;
;; WHERE THE SETTINGS ARE
;; ----------------------
;; A PDF should come out the same on every machine, and yet one machine
;; may have to differ without spoiling what is known to be good.  Hence
;; two places, the second on top of the first:
;;
;;   a PRESET   a name, a description and all the settings.  Presets, and
;;              which of them is in use, are in one file of the settings
;;              folder (`my/pdf-presets-file'), shared by the machines.
;;   CHANGES    what the menu changes on this machine.  They are kept
;;              between sessions, marked with * in the menu, and go into
;;              the preset or into a new one only when told to.
;;
;; Both are kept separately for journal notes and for all others.
;;
;; The file arrives from other machines by git or synchronisation, and its
;; values end up in a LaTeX document, where text can be a command.  So it
;; is read as data, and a value that is not of the kind expected is left
;; out (`my/pdf-settings--fields').
;;
;; This module chooses the settings; 716-org-export.el turns them into
;; LaTeX.  Without this module a PDF has its default look.

;;; Code:

(require 'cl-lib)
(require 'eieio)
(require 'seq)
(require 'subr-x)
(require 'transient)

(declare-function my/org-export-settings "716-org-export" (journal-p))
(declare-function my/org-export-font-names "716-org-export" ())
(declare-function my/org-export-journal-p "716-org-export" (org-file))
(declare-function my/org-export-build-pdf "716-org-export" (org-file pdf-dest))
(declare-function my/org-export-to-pdf "716-org-export" ())
(defvar my/org-export-settings-function)
(defvar my/org-export-default-settings)
(defvar my/org-export-default-font)
(defvar my/org-export-journal-font)

;; ============================================================
;; OPTIONS
;; ============================================================

(defgroup my-pdf-settings nil
  "How a PDF looks: presets shared by the machines."
  :tag "PDF settings"
  :group 'mypks-writing)

(defcustom my/pdf-presets-file
  (expand-file-name "pdf-presets.eld" my/settings-directory)
  "File with the PDF presets, and with the ones in use.
In the settings folder, so that every machine shares it.  One preset per
line; written by the menu of `my/pdf-settings'."
  :type 'file
  :tag "PDF presets (file)"
  :group 'my-pdf-settings)

;; ============================================================
;; WHAT CAN BE SET
;; ============================================================

(defun my/pdf-settings--font-p (value)
  "Non-nil when VALUE can be the name of a font.
Letters, digits, spaces, dots and hyphens: nothing LaTeX reads as a
command."
  (and (stringp value)
       (string-match-p "\\`[[:alnum:]][[:alnum:] .-]*\\'" value)))

(defun my/pdf-settings--between (low high)
  "Return a predicate accepting a number from LOW to HIGH."
  (lambda (value) (and (numberp value) (<= low value high))))

(defconst my/pdf-settings--fields
  `((:font         "Font"               ,#'my/pdf-settings--font-p)
    (:size         "Text size"          ,(my/pdf-settings--between 8 20)
                   "pt" ("10" "11" "12" "13" "14"))
    (:spacing      "Line spacing"       ,(my/pdf-settings--between 0.8 3)
                   "" ("1" "1.2" "1.5" "2"))
    (:margin       "Margins"            ,(my/pdf-settings--between 0.5 6)
                   "cm" ("1.5" "2" "2.5" "3"))
    (:headings     "Headings"           ,(lambda (value) (memq value '(big normal small))))
    (:numbers      "Numbered headings"  ,#'booleanp)
    (:page-numbers "Page numbers"       ,#'booleanp)
    (:toc          "Table of contents"  ,#'booleanp))
  "The settings as (KEY LABEL VALID [UNIT CHOICES]).
VALID is a predicate; UNIT and CHOICES belong to the numbers.")

(defun my/pdf-settings--clean (settings)
  "Return the plist SETTINGS with only known keys and valid values."
  (when (and (proper-list-p settings) (cl-evenp (length settings)))
    (cl-loop for (key value) on settings by #'cddr
             for field = (assq key my/pdf-settings--fields)
             when (and field (funcall (nth 2 field) value))
             append (list key value))))

(defun my/pdf-settings--merge (settings changes)
  "Return the plist SETTINGS with CHANGES put on top."
  (let ((result (copy-sequence settings)))
    (cl-loop for (key value) on changes by #'cddr
             do (setq result (plist-put result key value)))
    result))

;; ============================================================
;; PRESETS
;; ============================================================
;; A preset is a list (NAME DESCRIPTION SETTINGS).  A KIND of note is
;; `notes' or `journal'.

(defconst my/pdf-presets-shipped
  `(("Standard" "Notes and essays read on the screen or printed at home" nil)
    ("Journal" "Journal entries, in the journal's own font"
     (:font ,my/org-export-journal-font))
    ("Paper" "A paper to hand in: a serif font, wide spacing, numbered headings, contents"
     (:font "TeX Gyre Termes" :size 12 :spacing 1.5 :numbers t :toc t))
    ("Compact" "Long notes on few pages"
     (:font "TeX Gyre Pagella" :size 10 :spacing 1 :margin 2 :headings small)))
  "Presets that come with the configuration.
One of the same name in `my/pdf-presets-file' replaces it.")

(defconst my/pdf-settings--default-presets '((notes . "Standard") (journal . "Journal"))
  "The preset of each kind of note while no other is in use.")

(defun my/pdf-settings--read-lines ()
  "Return the lines of `my/pdf-presets-file', each as (FORM . LINE).
FORM is the Lisp data of LINE, nil for a comment or a line that cannot
be read.  A line stands on its own, so one damaged line loses one preset."
  (when (file-readable-p my/pdf-presets-file)
    (with-temp-buffer
      (let ((coding-system-for-read 'utf-8))
        (insert-file-contents my/pdf-presets-file))
      (mapcar (lambda (line)
                (cons (pcase (ignore-errors (car (read-from-string line)))
                        ((and form (or `(preset ,(pred stringp) ,(pred stringp) ,_)
                                       `(use ,(or 'notes 'journal) ,(pred stringp))))
                         form))
                      line))
              (split-string (buffer-string) "\n" t)))))

(defun my/pdf-settings--own-presets ()
  "Return the presets of `my/pdf-presets-file'; a later line of a name wins."
  (let (presets)
    (pcase-dolist (`(,form . ,_) (my/pdf-settings--read-lines))
      (when (eq (car form) 'preset)
        (setf (alist-get (nth 1 form) presets nil nil #'equal)
              (list (nth 2 form) (my/pdf-settings--clean (nth 3 form))))))
    (nreverse presets)))

(defun my/pdf-settings--presets ()
  "Return every preset, those of the file first."
  (let ((own (my/pdf-settings--own-presets)))
    (append own (seq-remove (lambda (preset) (assoc (car preset) own))
                            my/pdf-presets-shipped))))

(defun my/pdf-settings--in-use (kind)
  "Return the preset in use for KIND, one that exists."
  (let ((presets (my/pdf-settings--presets))
        (name nil))
    (pcase-dolist (`(,form . ,_) (my/pdf-settings--read-lines))
      (when (and (eq (car form) 'use) (eq (nth 1 form) kind))
        (setq name (nth 2 form))))
    (or (assoc name presets)
        (assoc (alist-get kind my/pdf-settings--default-presets) presets))))

(defun my/pdf-settings--write (drop &rest forms)
  "Write FORMS into `my/pdf-presets-file', without the lines DROP accepts.
DROP is called with the data of each line there.  Lines that cannot be
read stay: they may be right on another machine, with newer code."
  (let* ((file (expand-file-name my/pdf-presets-file))
         (buffer (find-buffer-visiting file))
         (lines (or (cl-loop for (form . line) in (my/pdf-settings--read-lines)
                             unless (and form (funcall drop form))
                             collect line)
                    (list ";; PDF presets, one per line.  Written by the menu C-c n x s."))))
    (when (and buffer (buffer-modified-p buffer))
      (user-error "Save or revert %s first: it has unsaved changes" (buffer-name buffer)))
    (make-directory (file-name-directory file) t)
    (with-temp-buffer
      (let ((print-length nil) (print-level nil) (print-escape-newlines t))
        (dolist (line lines) (insert line "\n"))
        (dolist (form forms) (insert (prin1-to-string form) "\n")))
      (let ((coding-system-for-write 'utf-8-unix))
        (my/write-region-atomically file)))
    (when buffer
      (with-current-buffer buffer (revert-buffer t t t)))
    (my/git-merge-by-union file "717-pdf-settings.el")))

(defun my/pdf-settings--use (kind name)
  "Use the preset NAME for KIND, on every machine."
  (my/pdf-settings--write (lambda (form) (and (eq (car form) 'use) (eq (nth 1 form) kind)))
                          (list 'use kind name)))

(defun my/pdf-settings--store (name description settings)
  "Store SETTINGS as the preset NAME with DESCRIPTION, for every machine."
  (my/pdf-settings--write (lambda (form) (and (eq (car form) 'preset)
                                              (equal (nth 1 form) name)))
                          (list 'preset name description settings)))

;; ============================================================
;; CHANGES OF THIS MACHINE, AND THE RESULT
;; ============================================================

(defun my/pdf-settings--changes (kind)
  "Return this machine's changes for KIND, a plist."
  (my/pdf-settings--clean (plist-get (my/ui-state-get :pdf-settings) kind)))

(defun my/pdf-settings--set-changes (kind changes)
  "Keep the plist CHANGES as this machine's changes for KIND."
  (my/ui-state-set :pdf-settings
                   (plist-put (copy-sequence (my/ui-state-get :pdf-settings))
                              kind changes)))

(defun my/pdf-settings--of-preset (preset)
  "Return the settings of PRESET, the default ones where it has none."
  (my/pdf-settings--merge my/org-export-default-settings (nth 2 preset)))

(defun my/pdf-settings--current (kind)
  "Return the settings a PDF of KIND is made with on this machine."
  (my/pdf-settings--merge (my/pdf-settings--of-preset (my/pdf-settings--in-use kind))
                          (my/pdf-settings--changes kind)))

(defun my/pdf-settings-for-export (journal-p)
  "Return the settings of journal notes when JOURNAL-P, else of the others.
For `my/org-export-settings-function'."
  (my/pdf-settings--current (if journal-p 'journal 'notes)))

(defun my/pdf-settings--set (kind key value)
  "Set KEY to VALUE for KIND on this machine.
A value the preset has already is no change and is forgotten."
  (let ((preset (my/pdf-settings--of-preset (my/pdf-settings--in-use kind)))
        (changes (cl-loop for (k v) on (my/pdf-settings--changes kind) by #'cddr
                          unless (eq k key) append (list k v))))
    (my/pdf-settings--set-changes
     kind (if (equal value (plist-get preset key))
              changes
            (append changes (list key value))))))

;; ============================================================
;; THE MENU
;; ============================================================

(defvar my/pdf-settings--kind 'notes
  "Kind of note the menu shows: `notes' or `journal'.")

(defvar my/pdf-settings--note nil
  "Buffer of the note the menu was opened from, or nil.")

(defun my/pdf-settings--show-value (key value)
  "Return VALUE of the setting KEY as the menu shows it."
  (cond ((eq value t) "yes")
        ((null value) "no")
        (t (string-trim-right
            (format "%s %s" value
                    (or (nth 3 (assq key my/pdf-settings--fields)) ""))))))

(defun my/pdf-settings--line (key)
  "Return the menu's line for the setting KEY.
A change of this machine is marked with * and followed by the value of
the preset.  Every line has the same length: the window is as wide as the
menu was when it opened, and would cut off what is longer."
  (let ((value (plist-get (my/pdf-settings--current my/pdf-settings--kind) key))
        (changed (plist-member (my/pdf-settings--changes my/pdf-settings--kind) key)))
    (string-pad
     (concat (format "%-18s " (nth 1 (assq key my/pdf-settings--fields)))
             (propertize (my/pdf-settings--show-value key value) 'face 'transient-value)
             (when changed
               (format " * (%s)"
                       (my/pdf-settings--show-value
                        key (plist-get (my/pdf-settings--of-preset
                                        (my/pdf-settings--in-use my/pdf-settings--kind))
                                       key)))))
     56)))

(defun my/pdf-settings--heading ()
  "Return the first lines of the menu: the kind of note and its preset."
  (let ((preset (my/pdf-settings--in-use my/pdf-settings--kind)))
    (concat (propertize (if (eq my/pdf-settings--kind 'journal)
                            "PDF of journal notes" "PDF of notes")
                        'face 'transient-heading)
            "\nPreset: " (propertize (car preset) 'face 'transient-value)
            (when (my/pdf-settings--changes my/pdf-settings--kind)
              ", changed on this machine *"))))

(defun my/pdf-settings--installed-families ()
  "Return the font families installed in the system, sorted, or nil."
  (when (executable-find "fc-list")
    (sort (seq-uniq
           (seq-filter #'my/pdf-settings--font-p
                       (mapcar (lambda (line) (car (split-string line ",")))
                               (process-lines "fc-list" ":" "family"))))
          #'string-collate-lessp)))

(defun my/pdf-settings--read-font ()
  "Ask for a font: one of the short list, or any installed one."
  (let* ((other "other (any installed font)")
         (names (my/org-export-font-names))
         (answer (completing-read "Font: " (append names (list other)) nil t)))
    (if (equal answer other)
        (completing-read "Installed font: " (my/pdf-settings--installed-families))
      answer)))

(defun my/pdf-settings--read-number (key)
  "Ask for the number of the setting KEY."
  (pcase-let ((`(,_ ,label ,_ ,unit ,choices) (assq key my/pdf-settings--fields)))
    (let ((answer (string-replace
                   "," "."
                   (completing-read (format "%s%s: " label
                                            (if (string-empty-p unit) "" (format " (%s)" unit)))
                                    choices))))
      (and (string-match-p "\\`[0-9]+\\(?:\\.[0-9]+\\)?\\'" answer)
           (string-to-number answer)))))

(defun my/pdf-settings--change (key)
  "Change the setting KEY: ask for a value, or take the next one."
  (let* ((field (assq key my/pdf-settings--fields))
         (value (plist-get (my/pdf-settings--current my/pdf-settings--kind) key))
         (new (pcase key
                (:font (my/pdf-settings--read-font))
                (:headings (pcase value ('big 'normal) ('normal 'small) (_ 'big)))
                ((or :size :spacing :margin) (my/pdf-settings--read-number key))
                (_ (not value)))))
    (unless (funcall (nth 2 field) new)
      (user-error "%s: not a value that can be used" (nth 1 field)))
    (my/pdf-settings--set my/pdf-settings--kind key new)))

(defun my/pdf-settings-font ()
  "Change the font, from a short list or any installed one."
  (interactive)
  (my/pdf-settings--change :font))

(defun my/pdf-settings-size ()
  "Change the size of the text."
  (interactive)
  (my/pdf-settings--change :size))

(defun my/pdf-settings-spacing ()
  "Change the space between lines."
  (interactive)
  (my/pdf-settings--change :spacing))

(defun my/pdf-settings-margin ()
  "Change the margins."
  (interactive)
  (my/pdf-settings--change :margin))

(defun my/pdf-settings-headings ()
  "Take the next size of the headings: big, normal, small."
  (interactive)
  (my/pdf-settings--change :headings))

(defun my/pdf-settings-numbers ()
  "Turn the numbers of the headings on or off."
  (interactive)
  (my/pdf-settings--change :numbers))

(defun my/pdf-settings-page-numbers ()
  "Turn the page numbers on or off."
  (interactive)
  (my/pdf-settings--change :page-numbers))

(defun my/pdf-settings-toc ()
  "Turn the table of contents after the title on or off."
  (interactive)
  (my/pdf-settings--change :toc))

(defun my/pdf-settings-other-kind ()
  "Switch the menu between the journal and the other notes."
  (interactive)
  (setq my/pdf-settings--kind (if (eq my/pdf-settings--kind 'journal) 'notes 'journal)))

(defun my/pdf-settings--read-preset (prompt presets)
  "Ask with PROMPT for one of PRESETS, their descriptions beside them."
  (let ((completion-extra-properties
         (list :annotation-function
               (lambda (name) (concat "  " (nth 1 (assoc name presets)))))))
    (assoc (completing-read prompt presets nil t) presets)))

(defun my/pdf-settings-choose ()
  "Choose the preset in use, on every machine.
This machine's changes are dropped, after a question."
  (interactive)
  (let ((preset (my/pdf-settings--read-preset "Preset: " (my/pdf-settings--presets)))
        (kind my/pdf-settings--kind))
    (when (and preset
               (or (null (my/pdf-settings--changes kind))
                   (y-or-n-p "Drop this machine's changes? ")))
      (my/pdf-settings--use kind (car preset))
      (my/pdf-settings--set-changes kind nil))))

(defun my/pdf-settings-back ()
  "Drop this machine's changes: back to the preset."
  (interactive)
  (my/pdf-settings--set-changes my/pdf-settings--kind nil))

(defun my/pdf-settings-save ()
  "Put this machine's changes into the preset in use, for every machine."
  (interactive)
  (let ((preset (my/pdf-settings--in-use my/pdf-settings--kind)))
    (unless (my/pdf-settings--changes my/pdf-settings--kind)
      (user-error "Nothing changed on this machine"))
    (when (y-or-n-p (format "Change the preset \"%s\" on every machine? " (car preset)))
      (my/pdf-settings--store (car preset) (nth 1 preset)
                              (my/pdf-settings--current my/pdf-settings--kind))
      (my/pdf-settings--set-changes my/pdf-settings--kind nil))))

(defun my/pdf-settings-save-as ()
  "Save the settings shown as a new preset, and use it."
  (interactive)
  (let ((name (string-trim (read-string "Name of the new preset: "))))
    (when (string-empty-p name)
      (user-error "No name: nothing saved"))
    (when (assoc name (my/pdf-settings--presets))
      (user-error "There is a preset \"%s\" already" name))
    (my/pdf-settings--store name (string-trim (read-string "What it is good for: "))
                            (my/pdf-settings--current my/pdf-settings--kind))
    (my/pdf-settings--use my/pdf-settings--kind name)
    (my/pdf-settings--set-changes my/pdf-settings--kind nil)))

(defun my/pdf-settings-delete ()
  "Delete a preset of the file, on every machine.
Where it was in use the default preset takes its place; a preset that
comes with the configuration is as it came again."
  (interactive)
  (let ((preset (my/pdf-settings--read-preset
                 "Delete the preset: "
                 (or (my/pdf-settings--own-presets)
                     (user-error "No preset of your own yet")))))
    (when (and preset (y-or-n-p (format "Delete \"%s\" on every machine? " (car preset))))
      (my/pdf-settings--write (lambda (form) (and (eq (car form) 'preset)
                                                  (equal (nth 1 form) (car preset))))))))

;; ============================================================
;; LOOKING AT THE RESULT
;; ============================================================

(defconst my/pdf-settings--preview-file (my/var-file "pdf-preview.pdf")
  "The temporary PDF, one for all notes, replaced each time.")

(defun my/pdf-settings--note-file ()
  "Return the file of the note the menu was opened from, or signal."
  (or (and (buffer-live-p my/pdf-settings--note)
           (buffer-file-name my/pdf-settings--note))
      (user-error "Open the menu from an Org note to make a PDF of it")))

(defun my/pdf-settings-view ()
  "Make a temporary PDF of the note and show it in place of the note.
Nothing is written into the pdf folder.  q in the PDF goes back to the
note."
  (interactive)
  (let ((note (my/pdf-settings--note-file)))
    (message "Making the PDF...")
    (when (my/org-export-build-pdf note my/pdf-settings--preview-file)
      (let ((buffer (find-buffer-visiting my/pdf-settings--preview-file)))
        (if buffer
            (with-current-buffer buffer (revert-buffer t t t))
          (setq buffer (find-file-noselect my/pdf-settings--preview-file)))
        (unless (get-buffer-window buffer)
          (when-let* ((window (get-buffer-window my/pdf-settings--note)))
            (select-window window))
          (pop-to-buffer-same-window buffer)))
      (message "Temporary PDF; e in the menu makes the one to keep"))))

(defun my/pdf-settings-export ()
  "Export the note to the pdf folder with the settings shown."
  (interactive)
  (my/pdf-settings--note-file)
  (with-current-buffer my/pdf-settings--note
    (my/org-export-to-pdf)))

(transient-define-prefix my/pdf-settings-menu ()
  "How a PDF looks.  Opened by `my/pdf-settings'."
  [:description my/pdf-settings--heading
   ("f" "Font" my/pdf-settings-font :transient t
    :description (lambda () (my/pdf-settings--line :font)))
   ("s" "Text size" my/pdf-settings-size :transient t
    :description (lambda () (my/pdf-settings--line :size)))
   ("l" "Line spacing" my/pdf-settings-spacing :transient t
    :description (lambda () (my/pdf-settings--line :spacing)))
   ("m" "Margins" my/pdf-settings-margin :transient t
    :description (lambda () (my/pdf-settings--line :margin)))
   ("h" "Headings" my/pdf-settings-headings :transient t
    :description (lambda () (my/pdf-settings--line :headings)))
   ("n" "Numbered headings" my/pdf-settings-numbers :transient t
    :description (lambda () (my/pdf-settings--line :numbers)))
   ("p" "Page numbers" my/pdf-settings-page-numbers :transient t
    :description (lambda () (my/pdf-settings--line :page-numbers)))
   ("t" "Table of contents" my/pdf-settings-toc :transient t
    :description (lambda () (my/pdf-settings--line :toc)))]
  ["This note"
   ("v" "View (temporary PDF)" my/pdf-settings-view :transient t)
   ("e" "Export to the pdf folder" my/pdf-settings-export)]
  ["Preset"
   ("c" "Choose another" my/pdf-settings-choose :transient t)
   ("b" "Back to the preset" my/pdf-settings-back :transient t)
   ("w" "Write changes into the preset" my/pdf-settings-save :transient t)
   ("a" "Save as a new preset" my/pdf-settings-save-as :transient t)
   ("d" "Delete a preset" my/pdf-settings-delete :transient t)]
  [("j" "Journal / other notes" my/pdf-settings-other-kind :transient t)
   ("q" "Quit" transient-quit-one)])

;;;###autoload
(defun my/pdf-settings ()
  "Choose how a PDF looks, in a menu at the right edge of the frame.
Opened from a journal note it shows the settings of the journal, else
those of the other notes; j switches."
  (interactive)
  (let ((file (buffer-file-name (buffer-base-buffer))))
    (cond
     ((and file (derived-mode-p 'org-mode))
      (setq my/pdf-settings--note (or (buffer-base-buffer) (current-buffer))
            my/pdf-settings--kind (if (my/org-export-journal-p file) 'journal 'notes)))
     ;; From the temporary PDF the note stays the one it was made of.
     ((not (equal file my/pdf-settings--preview-file))
      (setq my/pdf-settings--note nil))))
  (apply #'transient-setup 'my/pdf-settings-menu nil nil
         ;; An older transient has no place of its own for a menu.
         (when (slot-exists-p 'transient-prefix 'display-action)
           '(:display-action (display-buffer-in-side-window
                              (side . right) (slot . 1)
                              (dedicated . t) (inhibit-same-window . t))))))

;; For 253-menu-search.el: entries of that menu are found, and open it.
(put 'my/pdf-settings 'my/menu-opens 'my/pdf-settings-menu)

;; ============================================================
;; ON AND OFF
;; ============================================================

(defconst my/pdf-settings--menu-entries
  '((insert my/notes-export-menu "q" ("s" "PDF settings →" my/pdf-settings)))
  "Menu entries of this module, for `my/transient-entries'.")

(define-minor-mode my/pdf-settings-mode
  "PDF settings as a module, switched on and off.
On: s in the Export menu (C-c n x), and every PDF is made with the
settings chosen there.  Off: PDFs have their default look; presets and
changes are kept.  Customize saves the position in this machine's
settings."
  :global t
  :init-value t
  :group 'my-pdf-settings
  (setq my/org-export-settings-function
        (and my/pdf-settings-mode #'my/pdf-settings-for-export))
  (with-eval-after-load '212-transient
    (when (fboundp 'my/transient-entries)
      (my/transient-entries my/pdf-settings-mode my/pdf-settings--menu-entries))))

(my/pdf-settings-mode (if my/pdf-settings-mode 1 -1))

(provide '717-pdf-settings)
;;; 717-pdf-settings.el ends here
