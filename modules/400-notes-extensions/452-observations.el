;;; 452-observations.el --- Observations of one subject, dated, in one note -*- lexical-binding: t; -*-

;; MyPKS-Requires: 205-notes
;; MyPKS-Optional: yes
;; MyPKS-Switch: my/observations-mode
;; Docs: ~/.emacs.d/function_helper.org::#observations

;;; Commentary:
;; Something is watched for weeks -- a habit, a diet -- and what is seen
;; has to be read in one place, not collected from the journal
;; afterwards.  Each subject has one Denote note:
;;
;;     #+title:      Dieta
;;     #+filetags:   :obserwacja:
;;
;;     Description given when the note was made.
;;
;;     * 2026-01-05 pon 14:30
;;     [[denote:20260105T080000][2026-01-05]]
;;
;;     What was observed.
;;
;;     * Wnioski
;;     - What holds beyond one day.
;;
;; `my/observation-add' (C-c n c o) asks which subject, or makes a new
;; note, and opens a capture for a dated heading.  `my/observation-add-dated'
;; (C-c n c D) asks for the day first.  `my/observation-conclude' (C-c n c O)
;; goes to the conclusions.
;;
;; The note is kept in the order of the dates in its headings, the
;; conclusions last: once an observation is saved, what is out of order is
;; sorted.  So an earlier day finds its place, whether it was asked for,
;; typed over the heading, or changed in the note since.
;;
;; The hubs of 333-denote-hubs.el work the other way round: the text is
;; in the journal and the hub links to it.  Here the text is in the
;; observation note, and the journal gets a link to it when asked for.
;;
;; WHAT DOES THE WORK
;; ------------------
;; Org's capture writes, saves and takes back an entry given up, and Org
;; sorts headings; Denote makes the note and the identifier of a heading.
;; This module chooses the note and says what the order is.
;;
;; Optional helpers, each skipped when its module is off: 306-capture.el
;; puts the capture to the right of the text, 206-similar-names.el warns
;; before a second note of nearly the same title, 212-transient.el holds
;; the menu entries.

;;; Code:

(require 'org)
(require 'seq)
(require 'subr-x)

(declare-function denote "denote" (&optional title keywords file-type directory date template signature identifier))
(declare-function denote-directory-files "denote"
                  (&optional files-matching-regexp omit-current text-only
                             exclude-regexp has-identifier))
(declare-function denote-extract-keywords-from-path "denote" (path))
(declare-function denote-retrieve-title-or-filename "denote" (file type))
(declare-function denote-filetype-heuristics "denote" (file))
(declare-function denote-retrieve-filename-identifier "denote" (file))
(declare-function denote-link-ol-get-id "denote" ())
(declare-function org-capture-get "org-capture" (prop &optional local))
(declare-function my/similar-names-ask "206-similar-names" (name candidates &optional what))
(declare-function my/journal-file-for-date "205-notes" (date &optional files))
(declare-function my/denote-journal "205-notes" ())
(declare-function my/note-add-front-matter-extras "205-notes" ())

;; Bound with `let' below; without this the binding would be lexical
;; when Denote is not loaded yet, and Denote would not see it.
(defvar denote-directory)
(defvar denote-known-keywords)
;; Set by `org-read-date' when an hour was typed; bound here to see it.
(defvar org-time-was-given)
(defvar org-read-date-prefer-future)
(defvar org-capture-templates)
(defvar org-note-abort)
(defvar org-capture-is-refiling)

;; ============================================================
;; OPTIONS
;; ============================================================

(defgroup my/observations nil
  "Dated observations of one subject, kept in one note."
  :tag "Observations"
  :group 'mypks-notes)

(defcustom my/observations-keyword "obserwacja"
  "Denote keyword by which observation notes are found.
A new observation note gets it by itself.  Any Org note that carries it
is offered, so an existing note becomes one by adding the keyword.
After a change the notes with the old keyword are no longer offered."
  :type 'string
  :tag "Keyword of observation notes"
  :group 'my/observations)

(defcustom my/observations-directory my-notes-pks
  "Folder in which a new observation note is made."
  :type 'directory
  :tag "Folder of new observation notes"
  :group 'my/observations)

(defcustom my/observations-conclusions-heading "Wnioski"
  "Heading of the conclusions, kept last in an observation note.
New dated headings go above it.  After a change, rename the heading in
the notes that exist: a note without it gets a new one."
  :type 'string
  :tag "Heading of the conclusions"
  :group 'my/observations)

(defcustom my/observations-journal-label "Obserwacja"
  "Word before the link to an observation in the journal."
  :type 'string
  :tag "Label of the link in the journal"
  :group 'my/observations)

(defconst my/observations-new-label "[Nowa obserwacja]"
  "Candidate of the prompt that makes a new observation note.")

;; ============================================================
;; THE NOTES
;; ============================================================

(defun my/observations--note-p (file)
  "Return non-nil when FILE is an Org note with `my/observations-keyword'."
  (and file
       (string-suffix-p ".org" file)
       (member my/observations-keyword (denote-extract-keywords-from-path file))
       t))

(defun my/observations--changed (file)
  "Return when FILE was last written, or the epoch when it is not there."
  (or (file-attribute-modification-time (file-attributes file)) 0))

(defun my/observations-files ()
  "Return the observation notes, the one written last first."
  (sort (seq-filter #'my/observations--note-p
                    (denote-directory-files nil nil :text-only))
        (lambda (a b)
          (time-less-p (my/observations--changed b) (my/observations--changed a)))))

(defun my/observations--title (file)
  "Return the title of the note FILE."
  (denote-retrieve-title-or-filename file (denote-filetype-heuristics file)))

(defun my/observations--current ()
  "Return the observation note of the current buffer, or nil.
In a capture the note is that of the buffer the capture belongs to."
  (let ((file (buffer-file-name (or (buffer-base-buffer) (current-buffer)))))
    (and (my/observations--note-p file) file)))

(defun my/observations--candidates (files)
  "Return an alist of label to file for FILES.
Two notes of one title are told apart by their identifiers."
  (let* ((titles (mapcar #'my/observations--title files))
         (labels (seq-mapn (lambda (title file)
                             (if (> (seq-count (lambda (other) (equal other title)) titles) 1)
                                 (format "%s (%s)" title
                                         (denote-retrieve-filename-identifier file))
                               title))
                           titles files)))
    (seq-mapn #'cons labels files)))

(defun my/observations--read (prompt new)
  "Ask with PROMPT for an observation note; return its file.
The note of the current buffer comes first, then the one written last.
With NEW, making a note is offered too, and nil returned for it."
  (let* ((current (my/observations--current))
         (files (my/observations-files))
         (candidates (my/observations--candidates
                      (if current (cons current (delete current files)) files)))
         (labels (append (and new (list my/observations-new-label))
                         (mapcar #'car candidates)))
         (choice (completing-read
                  prompt
                  (my/completion-table-annotated labels (make-hash-table :test #'equal))
                  nil t nil nil (caar candidates))))
    (cdr (assoc choice candidates))))

(defun my/observations--make (title description)
  "Make the observation note TITLE with DESCRIPTION; return its file.
The windows stay as they are."
  (let ((file (let ((denote-directory (file-name-as-directory my/observations-directory)))
                (make-directory denote-directory t)
                (save-window-excursion
                  (denote title (list my/observations-keyword))))))
    ;; Denote leaves a new note unsaved unless told otherwise.
    (with-current-buffer (find-file-noselect file)
      (my/note-add-front-matter-extras)
      (goto-char (point-max))
      (skip-chars-backward " \t\n")
      (delete-region (point) (point-max))
      (insert "\n\n")
      (unless (string-empty-p description)
        (insert description "\n\n"))
      (insert "* " my/observations-conclusions-heading "\n")
      (save-buffer))
    file))

(defun my/observations--read-new ()
  "Ask for a new observation note and make it; return its file.
Everything is asked before anything is made, so C-g leaves nothing
behind.  A note of nearly the same title is offered first."
  (let ((title (string-trim (read-string "New observation, title: "))))
    (when (string-empty-p title)
      (user-error "An observation needs a title"))
    (let* ((candidates (my/observations--candidates (my/observations-files)))
           (close (and (fboundp 'my/similar-names-ask)
                       (my/similar-names-ask title (mapcar #'car candidates)
                                             "observation"))))
      (or (cdr (assoc close candidates))
          (my/observations--make
           title (string-trim (read-string "Description (RET for none): ")))))))

;; ============================================================
;; PLACES IN A NOTE
;; ============================================================

(defun my/observations--conclusions-position ()
  "Return the position of the conclusions' heading in the buffer, or nil.
The last top-level heading of that name."
  (save-excursion
    (goto-char (point-max))
    (let ((case-fold-search nil))
      (and (re-search-backward
            (format "^\\* +%s[ \t]*\\(:[^ \t\n]+:\\)?[ \t]*$"
                    (regexp-quote my/observations-conclusions-heading))
            nil t)
           (point)))))

(defconst my/observations--dated-regexp
  (concat "\\* +\\([0-9]\\{4\\}-[0-9]\\{2\\}-[0-9]\\{2\\}\\)"
          "\\(?:[ \t]+\\([^ \t\n0-9]+\\)\\)?"
          "\\(?:[ \t]+\\([0-9]\\{1,2\\}:[0-9]\\{2\\}\\)\\)?")
  "Heading of an observation: 1 the date, 2 the weekday, 3 the hour.
The weekday and the hour may be missing.")

(defvar my/observations--file nil
  "The note the capture being started goes to.
Set by `my/observations--capture' just before Org asks for the place.")

(defvar my/observations--saved nil
  "Note of the observation being finished, or nil when it is given up.")

(defvar my/observations--journal-link nil
  "Link waiting to be written to the journal: (DATE HOUR LINK), or nil.")

(defun my/observations--capture-target ()
  "Move to where the next dated heading goes, for `org-capture'.
Above the conclusions; `my/observations--sort' puts it in its place."
  (set-buffer (find-file-noselect my/observations--file))
  (widen)
  (goto-char (or (my/observations--conclusions-position) (point-max))))

;; ============================================================
;; THE ORDER OF THE HEADINGS
;; ============================================================

(defun my/observations--order ()
  "Return the top-level headings as an alist (POSITION . KEY), in place.
The order wanted is that of the keys as strings: the date and the hour,
an observation without an hour before the others of its day, and the
conclusions after every date.  A heading without a date has the key of the
one above it, so that it stays below it."
  (let ((conclusions (my/observations--conclusions-position))
        (key "")
        headings)
    (save-excursion
      (goto-char (point-min))
      (while (re-search-forward "^\\* " nil t)
        (forward-line 0)
        (cond ((eq (point) conclusions) (setq key "~"))
              ((looking-at my/observations--dated-regexp)
               (setq key (format "%s %5s" (match-string-no-properties 1)
                                 (or (match-string-no-properties 3) "")))))
        (push (cons (point) key) headings)
        (end-of-line)))
    (nreverse headings)))

(defun my/observations--capturing-p ()
  "Non-nil when an unfinished capture writes into the current buffer."
  (seq-some (lambda (buffer)
              (and (eq (buffer-base-buffer buffer) (current-buffer))
                   (buffer-local-value 'org-capture-mode buffer)))
            (buffer-list)))

(defun my/observations--sort (file)
  "Put the headings of the note FILE in the order of their dates; save it.
A note in order is not touched.  Neither is one with another observation
still being written, whose text would be moved from under it: finishing
that one sorts the note."
  (with-current-buffer (find-file-noselect file)
    (org-with-wide-buffer
     (let ((headings (my/observations--order))
           (end (lambda (text)
                  (goto-char (point-max))
                  (skip-chars-backward " \t\n")
                  (delete-region (point) (point-max))
                  (insert text))))
       (unless (or (let ((keys (mapcar #'cdr headings)))
                     (equal keys (sort (copy-sequence keys) #'string<)))
                   (my/observations--capturing-p))
         ;; The last heading may move up: it needs the empty line the
         ;; others end with.
         (funcall end "\n\n")
         (goto-char (point-min))
         (org-sort-entries nil ?f (lambda () (cdr (assq (point) headings))) #'string<)
         (funcall end "\n")
         (save-buffer))))))

;; ============================================================
;; ADDING AN OBSERVATION
;; ============================================================

(defconst my/observations--capture-key "O"
  "Key of the capture template, bound only around the capture.")

(defun my/observations--journal-line (date)
  "Return the line with a link to the journal note of DATE, or nil."
  (when-let* ((journal (my/journal-file-for-date date))
              (id (denote-retrieve-filename-identifier journal)))
    (concat (org-link-make-string (concat "denote:" id) date) "\n")))

(defun my/observations--weekday (date)
  "Return the weekday of DATE as the headings have it."
  (format-time-string "%a" (my/date-to-time date)))

(defun my/observations--template (date hour)
  "Return the capture template of an observation of DATE at HOUR, or nil.
The heading is the date and hour, as text: a timestamp would put every
observation in the agenda.  Under it is a link to that day's journal
note when there is one."
  (concat "* " date " " (my/observations--weekday date)
          (and hour (concat " " hour)) "\n"
          (my/observations--journal-line date)
          "\n%?"))

(defun my/observations--capture (date hour)
  "Ask for an observation note and open a capture for DATE and HOUR into it."
  (unless (require 'denote nil t)
    (user-error "Denote is not available"))
  (require 'org-capture)
  (let ((file (or (my/observations--read "Observation: " t)
                  (my/observations--read-new))))
    (setq my/observations--file file
          my/observations--saved nil
          my/observations--journal-link nil)
    (let ((org-capture-templates
           `((,my/observations--capture-key "Observation" plain
              (function my/observations--capture-target)
              ,(my/observations--template date hour)
              ;; At the place found, although a heading stands there:
              ;; newer Org would otherwise file the text under it.
              :insert-here t
              :empty-lines 1
              :my/observation ,(list :file file :date date :hour hour)))))
      (my/org-capture-beside my/observations--capture-key))))

;;;###autoload
(defun my/observation-add ()
  "Add a dated observation to the note of its subject.
Asks which observation note, or makes a new one (title, description),
and opens a capture beside the text: a heading with the date and hour.
C-c C-c saves it, among the others in the order of their dates, and asks
whether the journal of that day gets a link to it; C-c C-k leaves both
notes as they were."
  (interactive)
  (my/observations--capture (my/date-of) (format-time-string "%H:%M")))

;;;###autoload
(defun my/observation-add-dated ()
  "Add an observation of another day, asked for first.
The day is typed as anywhere in Org (-2, 12-20, a click in the calendar),
with an hour when it is known (-2 8:30); without one the heading has
only the day.  The rest is as in `my/observation-add'."
  (interactive)
  (let* ((org-time-was-given nil)
         ;; A day alone, 20, is that of this month, not of the next.
         (org-read-date-prefer-future nil)
         (time (org-read-date t t nil "Day of the observation, hour if known")))
    (my/observations--capture (my/date-of time)
                              (and org-time-was-given
                                   (format-time-string "%H:%M" time)))))

;; ============================================================
;; FINISHING AN OBSERVATION
;; ============================================================
;; Asked when the observation is finished, written once it is saved: an
;; observation given up, or one Org could not file, leaves no link to
;; nowhere in the journal.

(defun my/observations--heading-day (date hour)
  "Return (DATE . HOUR) as the heading of the finished observation has them.
DATE and HOUR are those it was begun with, returned too when the heading
has no date any more.  With another date in the heading, the weekday and
the link to the journal are made to follow it."
  (save-excursion
    (goto-char (point-min))
    (unless (org-at-heading-p) (outline-next-heading))
    (if (not (looking-at my/observations--dated-regexp))
        (cons date hour)
      (let ((new (match-string-no-properties 1))
            (new-hour (match-string-no-properties 3)))
        (unless (equal new date)
          ;; Any other word there is not a weekday but a title.
          (when (equal (match-string-no-properties 2) (my/observations--weekday date))
            (replace-match (my/observations--weekday new) t t nil 2))
          (forward-line)
          (let ((line (my/observations--journal-line date)))
            (when (or (null line) (looking-at-p (regexp-quote line)))
              (delete-region (point) (+ (point) (length line)))
              (insert (or (my/observations--journal-line new) "")))))
        (cons new new-hour)))))

(defun my/observations--read-journal (date)
  "Ask whether the journal of DATE gets a link; return non-nil for y.
Any other key means no."
  (memq (read-key
         (format "%s %s? (y/N) "
                 (if (my/journal-file-for-date date)
                     "Link this observation in the journal of"
                   "Make the journal note and link this observation in it, for")
                 date))
        '(?y ?Y)))

(defun my/observations--ask-journal (file date hour)
  "Ask about the journal link of the observation of DATE and HOUR in FILE."
  ;; `my/denote-journal' makes the note of today only; for another day
  ;; there may be no journal to offer.
  (when (and (or (my/journal-file-for-date date)
                 (equal date (my/date-of)))
             (my/observations--read-journal date))
    (let* ((target (concat "denote:" (denote-retrieve-filename-identifier file)))
           ;; The heading gets its identifier only now, so that an
           ;; observation without a link has no drawer.
           (id (save-excursion
                 (goto-char (point-min))
                 (when (or (org-at-heading-p) (outline-next-heading))
                   (denote-link-ol-get-id)))))
      (setq my/observations--journal-link
            (list date hour
                  (org-link-make-string (if id (concat target "::#" id) target)
                                        (my/observations--title file)))))))

(defun my/observations--finish ()
  "Read the day of the observation being finished and ask about the journal.
From `org-capture-prepare-finalize-hook'; silent for other captures and
for one given up."
  (setq my/observations--saved nil
        my/observations--journal-link nil)
  (when-let* (((not (bound-and-true-p org-note-abort)))
              ((not (bound-and-true-p org-capture-is-refiling)))
              (observation (org-capture-get :my/observation))
              (file (plist-get observation :file)))
    (pcase-let ((`(,date . ,hour)
                 (my/observations--heading-day (plist-get observation :date)
                                               (plist-get observation :hour))))
      (my/observations--ask-journal file date hour)
      (setq my/observations--saved file))))

(defun my/observations--write-journal-link (date hour link)
  "Write LINK to the journal note of DATE, under its HOUR.
Without an hour the heading is the one `my/denote-journal-date' gives to
what is added to a day later.  The entry has the shape of those
`my/denote-journal' makes; that command makes the note when there is
none."
  (let* ((entry (format "%s: %s\n" my/observations-journal-label link))
         (journal (my/journal-file-for-date date))
         (open (and journal (find-buffer-visiting journal))))
    (save-window-excursion
      (save-current-buffer
        (if (not journal)
            (progn (make-directory my-notes-journal t)
                   (my/denote-journal))
          (set-buffer (or open (find-file-noselect journal))))
        (save-excursion
          (save-restriction
            (widen)
            (goto-char (point-max))
            (skip-chars-backward " \t\n")
            (delete-region (point) (point-max))
            (insert (if journal
                        (format "\n\n* %s\n" (or hour "Uzupełnienie"))
                      "\n")
                    entry)))
        (save-buffer)
        (unless (or open (not journal))
          (kill-buffer))))))

(defun my/observations--finished ()
  "Sort the note and write the link that waits, the observation being saved.
From `org-capture-after-finalize-hook'.  A failure of either is shown and
does not stop the other."
  (when-let* ((file my/observations--saved))
    (setq my/observations--saved nil)
    (condition-case err
        (my/observations--sort file)
      (error
       (display-warning
        'observations
        (format "The observation is saved, but %s could not be put in order: %s"
                (abbreviate-file-name file) (error-message-string err))))))
  (pcase-let ((`(,date ,hour ,link) my/observations--journal-link))
    (when link
      (setq my/observations--journal-link nil)
      (condition-case err
          (progn
            (my/observations--write-journal-link date hour link)
            (message "Observation saved and linked in the journal"))
        (error
         (display-warning
          'observations
          (format "The observation is saved, but its link is not in the journal: %s\n%s"
                  (error-message-string err) link)))))))

;; ============================================================
;; CONCLUSIONS
;; ============================================================

;;;###autoload
(defun my/observation-conclude ()
  "Go to the conclusions of an observation note, on a new list item.
In an observation note, or in a capture into one, it is that note;
anywhere else the note is asked for.  The heading is added when the
note has none."
  (interactive)
  (unless (require 'denote nil t)
    (user-error "Denote is not available"))
  (let ((file (or (my/observations--current)
                  (if (my/observations-files)
                      (my/observations--read "Conclusions of: " nil)
                    (user-error "No observation note yet: C-c n c o makes one"))))
        (capturing (bound-and-true-p org-capture-mode)))
    ;; An unfinished capture keeps its window.
    (if capturing
        (pop-to-buffer (find-file-noselect file))
      (pop-to-buffer-same-window (find-file-noselect file)))
    (widen)
    (if-let* ((position (my/observations--conclusions-position)))
        (progn (goto-char position)
               (org-end-of-subtree t))
      (goto-char (point-max))
      (skip-chars-backward " \t\n")
      (insert "\n\n* " my/observations-conclusions-heading))
    ;; An empty item left from last time is used again.
    (unless (save-excursion (forward-line 0) (looking-at-p "- *$"))
      (insert "\n- "))
    (end-of-line)
    (org-fold-show-context 'agenda)))

;; ============================================================
;; ON AND OFF
;; ============================================================
;; On: o, D and O in the Create menu, the question about the journal, the
;; order by date and the keyword among Denote's own.  Off: none of them;
;; the notes stay as they are and the commands remain for M-x.

(defconst my/observations--menu-entries
  '((append my/notes-create-menu "L" ("O" "Observation: conclusions" my/observation-conclude))
    (append my/notes-create-menu "L" ("D" "Observation: another day" my/observation-add-dated))
    (append my/notes-create-menu "L" ("o" "Observation" my/observation-add)))
  "Menu entries of this module, for `my/transient-entries'.
Each goes right after L, so the last one added stands first.")

(define-minor-mode my/observations-mode
  "Observation notes as a module, switched on and off.
On: o, D and O in the Create menu (C-c n c) and, when an observation is
finished, the question about the journal and the order by date.  Off:
none of them; the commands remain for M-x.  Customize saves the position
in this machine's settings."
  :global t
  :init-value t
  :group 'my/observations
  (if my/observations-mode
      (progn
        (add-hook 'org-capture-prepare-finalize-hook #'my/observations--finish)
        (add-hook 'org-capture-after-finalize-hook #'my/observations--finished)
        (with-eval-after-load 'denote
          (add-to-list 'denote-known-keywords my/observations-keyword)))
    (remove-hook 'org-capture-prepare-finalize-hook #'my/observations--finish)
    (remove-hook 'org-capture-after-finalize-hook #'my/observations--finished))
  (with-eval-after-load '212-transient
    (when (fboundp 'my/transient-entries)
      (my/transient-entries my/observations-mode my/observations--menu-entries))))

(my/observations-mode (if my/observations-mode 1 -1))

(provide '452-observations)
;;; 452-observations.el ends here
