;;; 646-file-type-labels.el --- The type of each file in Denote's note prompts -*- lexical-binding: t; -*-

;; MyPKS-Requires:
;; MyPKS-Optional: yes
;; MyPKS-Switch: my/file-type-labels-mode
;; Docs: ~/.emacs.d/function_helper.org::#file-type-labels

;;; Commentary:
;; Denote's prompt for a note (`C-c n f f', `C-c n i ll' and every other
;; command that asks for a note, consult-denote's too) shows each file as
;; date, title and keywords -- not its type.  A note and the PDF exported
;; from it share identifier, title and keywords, so they look the same:
;;
;;   2026-05-27 pqc-presentation-main-points   en_it_pqc_work
;;   2026-05-27 pqc-presentation-main-points   en_it_pqc_work
;;
;; This module puts the file type after the date, in capitals:
;;
;;   2026-05-27 ORG  pqc-presentation-main-points   en_it_pqc_work
;;   2026-05-27 PDF  pqc-presentation-main-points   en_it_pqc_work
;;
;; Note types (those `denote-file-type' knows: ORG, MD, TXT) in the
;; quiet colour of the date; anything else (PDF, PNG, DOCX ...) in the
;; colour of a warning, so a file that should not be in a silo stands
;; out in a column of ORG.  The label is padded to four characters so
;; the titles stay in one column.  An encrypted note shows its type
;; without the .gpg/.age suffix (`denote-get-file-extension-sans-
;; encryption').
;;
;; HOW.  Denote builds the prompt's lines with the `affixation-function'
;; of its completion metadata, `denote-file-prompt-extra-metadata':
;; `denote-file-prompt-affixate' returns, for each file, the date as a
;; prefix and the keywords as a suffix.  Denote names that variable as
;; the place to change the prompt's style, and 204-denote.el already
;; sets its sorting there; consult-denote's prompt reads the same
;; variable.  This module sets the affixation function there to one that
;; calls Denote's and adds the label to the prefix -- what Denote
;; computes is kept, nothing of it is rewritten.  The sequence prompts of
;; denote-sequence (C-c n z) have their own metadata and their own
;; affixation function; they get the same treatment once denote-sequence
;; loads.  Off: Denote's functions are put back.
;;
;; Without Denote's function (a version that renamed it) the module
;; changes nothing and says so once.
;;
;; Docs: ~/.emacs.d/function_helper.org::#file-type-labels

;;; Code:

(require 'seq)
(require 'subr-x)

(defvar denote-file-prompt-extra-metadata)
(defvar denote-sequence-file-prompt-extra-metadata)
(declare-function denote-file-prompt-affixate "denote" (files))
(declare-function denote-sequence-file-prompt-affixate "denote-sequence" (files))
(declare-function denote-get-file-extension-sans-encryption "denote" (file))
(declare-function denote-file-has-supported-extension-p "denote" (file))

(defgroup my/file-type-labels nil
  "The file type in Denote's note prompts (646-file-type-labels.el)."
  :tag "File type labels"
  :group 'mypks-notes)

(defface my/file-type-labels-note
  '((t :inherit completions-annotations))
  "A note's type in Denote's prompts (ORG, MD, TXT): as quiet as the date."
  :group 'my/file-type-labels)

(defface my/file-type-labels-other
  '((t :inherit warning))
  "Any other file's type in Denote's prompts (PDF, PNG ...): it stands out."
  :group 'my/file-type-labels)

(defconst my/file-type-labels--width 4
  "Characters the label is padded to, so that the titles line up.")

;; ============================================================
;; THE LABEL
;; ============================================================

(defun my/file-type-labels-label (file)
  "Return FILE's type as a padded, coloured label such as \"ORG \".
The extension without an encryption suffix, in capitals; empty for a
file without one.  `my/file-type-labels-note' for the types
`denote-file-type' knows, `my/file-type-labels-other' for the rest."
  (let* ((extension (if (fboundp 'denote-get-file-extension-sans-encryption)
                        (denote-get-file-extension-sans-encryption file)
                      (file-name-extension file t)))
         (type (upcase (string-remove-prefix "." (or extension "")))))
    (propertize (string-pad type my/file-type-labels--width)
                'face (if (and (fboundp 'denote-file-has-supported-extension-p)
                               (denote-file-has-supported-extension-p file))
                          'my/file-type-labels-note
                        'my/file-type-labels-other))))

(defun my/file-type-labels--add (lines)
  "Add the type label to the prefix of each of LINES.
LINES as an `affixation-function' returns them: (FILE PREFIX SUFFIX).
The label goes after the prefix (the date), followed by a space."
  (mapcar (lambda (line)
            (pcase-let ((`(,file ,prefix ,suffix) line))
              (list file
                    (concat (or prefix "") (my/file-type-labels-label file) " ")
                    (or suffix ""))))
          lines))

(defun my/file-type-labels-affixate (files)
  "Denote's lines for FILES, with the type label after the date."
  (my/file-type-labels--add (denote-file-prompt-affixate files)))

(defun my/file-type-labels-sequence-affixate (files)
  "denote-sequence's lines for FILES, with the type label after the prefix."
  (my/file-type-labels--add (denote-sequence-file-prompt-affixate files)))

;; ============================================================
;; ON AND OFF
;; ============================================================
;; Each entry: the metadata variable, Denote's affixation function, the
;; one this module puts in its place, the feature that defines them.

(defconst my/file-type-labels--places
  '((denote-file-prompt-extra-metadata denote-file-prompt-affixate
     my/file-type-labels-affixate denote)
    (denote-sequence-file-prompt-extra-metadata denote-sequence-file-prompt-affixate
     my/file-type-labels-sequence-affixate denote-sequence))
  "Where the labels go: (VARIABLE ORIGINAL OURS FEATURE) for each prompt.")

(defvar my/file-type-labels--warned nil
  "Non-nil once the missing Denote function has been reported.")

(defun my/file-type-labels--set (variable original ours on)
  "Set the affixation function of VARIABLE to OURS when ON, else ORIGINAL.
Only when VARIABLE exists and ORIGINAL is defined; returns non-nil when
it set something."
  (cond
   ((not (and (boundp variable) (fboundp original)))
    (when (and on (boundp variable) (not my/file-type-labels--warned))
      (setq my/file-type-labels--warned t)
      (display-warning 'file-type-labels
                       (format "%s is not defined: no file types in the note prompts" original)
                       :warning))
    nil)
   (t
    (let ((metadata (symbol-value variable)))
      (setf (alist-get 'affixation-function metadata) (if on ours original))
      (set variable metadata))
    t)))

(defun my/file-type-labels--apply (on)
  "Put the labels in every prompt whose package has loaded, or take them out."
  (dolist (place my/file-type-labels--places)
    (pcase-let ((`(,variable ,original ,ours ,feature) place))
      (if (featurep feature)
          (my/file-type-labels--set variable original ours on)
        ;; Not loaded yet: set when it is, as long as the switch is on
        ;; then (`my/file-type-labels-mode' is read at that moment).
        (with-eval-after-load feature
          (my/file-type-labels--set variable original ours
                                    my/file-type-labels-mode))))))

(define-minor-mode my/file-type-labels-mode
  "The file type in Denote's note prompts, switched on and off.
On: ORG, MD, PDF ... after the date of each file in the prompts for a
note.  Off: Denote's own lines.  Customize saves the position in this
machine's settings."
  :global t
  :init-value t
  :group 'my/file-type-labels
  (my/file-type-labels--apply my/file-type-labels-mode))

(my/file-type-labels-mode (if my/file-type-labels-mode 1 -1))

(provide '646-file-type-labels)
;;; 646-file-type-labels.el ends here
