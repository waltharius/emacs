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
;; goes to the conclusions.  `my/observation-link' (C-c n c l, C-c n i o)
;; links the note, or the heading at point, in another note.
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
(declare-function denote-file-prompt "denote"
                  (&optional files-matching-regexp prompt-text no-require-match
                             has-identifier))
(declare-function org-capture-get "org-capture" (prop &optional local))
(declare-function my/similar-names-ask "206-similar-names" (name candidates &optional what))
(declare-function my/journal-file-for-date "205-notes" (date &optional files))
(declare-function my/journal-file-date "205-notes" (file))
(declare-function my/denote-journal-new-today "205-notes" ())
(declare-function my/note-add-front-matter-extras "205-notes" ())
(declare-function my/denote-hub-files "333-denote-hubs" ())

;; Bound with `let' below; without this the binding would be lexical
;; when Denote is not loaded yet, and Denote would not see it.
(defvar denote-directory)
(defvar denote-known-keywords)
(defvar denote-file-prompt-extra-metadata)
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

(defcustom my/observations-list-heading "Obserwacje"
  "Heading under which other notes list their links to observations.
New entries of the journal go above it (`my/note-closing-headings').
After a change the old heading stays where it is in the notes that have
it, and the next link makes a new one."
  :type 'string
  :tag "Heading of the links in other notes"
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

(defun my/observations--heading-position (name)
  "Return the position of the top-level heading NAME in the buffer, or nil.
The last one of that name."
  (save-excursion
    (goto-char (point-max))
    (let ((case-fold-search nil))
      (and (re-search-backward
            (format "^\\* +%s[ \t]*\\(:[^ \t\n]+:\\)?[ \t]*$" (regexp-quote name))
            nil t)
           (point)))))

(defun my/observations--conclusions-position ()
  "Return the position of the conclusions' heading in the buffer, or nil."
  (my/observations--heading-position my/observations-conclusions-heading))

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
  "Link waiting to be written to the journal: (DATE . LINK), or nil.")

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
;; LINKS IN OTHER NOTES
;; ============================================================
;; They stand in one list, under `my/observations-list-heading'.  This
;; code only adds to that list: a link written in a sentence, or anywhere
;; else, is never moved or removed.

(defun my/observations--link (file id heading)
  "Return a link to the observation note FILE, or to its heading ID.
The text is the title of the note, followed by HEADING when that is not
nil, in the form of Denote's own links to headings."
  (let ((title (my/observations--title file)))
    (org-link-make-string
     (concat "denote:" (denote-retrieve-filename-identifier file)
             (and id (concat "::#" id)))
     (if heading (concat title "::" heading) title))))

(defun my/observations--list-bounds ()
  "Return (START . END) of the text under the list heading, or nil."
  (when-let* ((position (my/observations--heading-position
                         my/observations-list-heading)))
    (save-excursion
      (goto-char position)
      (forward-line)
      (cons (point)
            (if (re-search-forward "^\\*+ " nil t)
                (line-beginning-position)
              (point-max))))))

(defun my/observations--add-link (file link)
  "Add LINK at the end of the list in the note FILE; save the note.
The heading is made at the end of a note without it."
  (let ((open (find-buffer-visiting file)))
    (with-current-buffer (or open (find-file-noselect file))
      (org-with-wide-buffer
       (let ((bounds (my/observations--list-bounds)))
         (goto-char (if bounds (cdr bounds) (point-max)))
         (skip-chars-backward " \t\n")
         (unless bounds
           (delete-region (point) (point-max))
           (insert "\n\n* " my/observations-list-heading))
         (insert "\n- " link)
         (when (eobp) (insert "\n"))))
      (save-buffer)
      (unless open (kill-buffer)))))

(defun my/observations--already (file note id)
  "Return how the note NOTE links the observation note FILE already, or nil.
What is about to be linked is the heading ID, or the whole of FILE when
ID is nil or not made yet (`new').  The value is `listed' when the same
link is in the list, `text' when it is elsewhere in the note, `whole'
when only the whole of FILE is linked, and the number of links to its
headings when it is the whole that is to be linked."
  (let* ((identifier (regexp-quote (denote-retrieve-filename-identifier file)))
         (whole (format "\\[\\[denote:%s\\]" identifier))
         (same (cond ((null id) whole)
                     ((stringp id) (format "\\[\\[denote:%s::#%s\\]" identifier
                                           (regexp-quote id)))))
         (open (find-buffer-visiting note)))
    (with-temp-buffer
      (if open
          (insert (with-current-buffer open
                    (org-with-wide-buffer
                     (buffer-substring-no-properties (point-min) (point-max)))))
        (insert-file-contents note))
      (let ((bounds (my/observations--list-bounds))
            (found (lambda (regexp &optional start end)
                     (goto-char (or start (point-min)))
                     (re-search-forward regexp end t))))
        (cond
         ((and same bounds (funcall found same (car bounds) (cdr bounds))) 'listed)
         ((and same (funcall found same)) 'text)
         (id (and (funcall found whole) 'whole))
         (t (let ((headings (how-many (format "\\[\\[denote:%s::" identifier)
                                      (point-min) (point-max))))
              (and (> headings 0) headings))))))))

(defun my/observations--heading-at-point ()
  "Return (POSITION HEADING DATE NAMED) of the heading at point, or nil.
Nil above the first heading.  DATE is the day of the observation the
heading belongs to, or nil outside one; NAMED is non-nil when the
heading is that dated one itself."
  (save-excursion
    (unless (org-before-first-heading-p)
      (org-back-to-heading t)
      (let ((position (point))
            (heading (org-link-display-format (org-get-heading t t t t))))
        (while (org-up-heading-safe))
        (let ((date (and (looking-at my/observations--dated-regexp)
                         (match-string-no-properties 1))))
          (list position heading date (and date (= (point) position))))))))

(defun my/observations--read-target (prompt first)
  "Ask with PROMPT for the Org note a link goes to; return its file.
The note FIRST, when not nil, stands before all others."
  (let* ((sort (alist-get 'display-sort-function denote-file-prompt-extra-metadata))
         (denote-file-prompt-extra-metadata
          (cons (cons 'display-sort-function
                      (lambda (files)
                        ;; Candidates are relative to the notes folder.
                        (let* ((sorted (if sort (funcall sort files) files))
                               (top (and first
                                         (seq-find (lambda (file)
                                                     (string-suffix-p file first))
                                                   sorted))))
                          (if top (cons top (remove top sorted)) sorted))))
                (assq-delete-all 'display-sort-function
                                 (copy-alist denote-file-prompt-extra-metadata)))))
    (denote-file-prompt "\\.org\\'" prompt nil :has-identifier)))

;;;###autoload
(defun my/observation-link ()
  "Link the observation at point in another note, chosen by name.
Under a heading the link goes to that heading, above the first one to the
whole note.  The journal of that day comes first in the list.  The link
is added to the list under `my/observations-list-heading', and the
windows stay as they are.

A link that is in the list already is not added again.  When the note
links the same thing in its text, or links the whole observation and now
a heading is to be linked (or the other way round), it says so and asks."
  (interactive)
  (unless (require 'denote nil t)
    (user-error "Denote is not available"))
  (let ((file (or (my/observations--current)
                  (user-error "Not an observation note; a link to one is inserted with C-c n i l h"))))
    (when (bound-and-true-p org-capture-mode)
      (user-error "Finish the observation first (C-c C-c)"))
    (pcase-let*
        ((`(,position ,heading ,date ,dated) (my/observations--heading-at-point))
         (title (my/observations--title file))
         (id (and position
                  (or (org-entry-get position "CUSTOM_ID") 'new)))
         (note (my/observations--read-target
                (format "Link %s in note" (if heading (concat title "::" heading) title))
                (and date (my/journal-file-for-date date))))
         (name (my/observations--title note))
         (already (my/observations--already file note id)))
      (cond
       ;; A hub takes the list under its last heading for its own entries
       ;; and keeps it in order: another list there would be mixed up
       ;; with them.
       ((and (fboundp 'my/denote-hub-files)
             (member note (my/denote-hub-files)))
        (user-error "%s is a hub, and C-c n i H adds this note to it" name))
       ((eq already 'listed)
        (message "Already under %s in %s; nothing added"
                 my/observations-list-heading name))
       ((and already
             (not (y-or-n-p
                   (pcase already
                     ('text (format "%s links it in its text already.  Add it under %s too? "
                                    name my/observations-list-heading))
                     ('whole (format "%s links the whole of %s already.  Add this heading too? "
                                     name title))
                     (_ (format "%s links headings of %s already (%d).  Add the whole note too? "
                                name title already))))))
        (message "Nothing added"))
       (t
        ;; The identifier is saved before anything names it.
        (when (eq id 'new)
          (setq id (save-excursion
                     (goto-char position)
                     (denote-link-ol-get-id)))
          (save-buffer))
        (my/observations--add-link
         note
         (my/observations--link
          file id
          ;; In the journal of the same day the title says enough.
          (unless (and dated (equal date (my/journal-file-date note)))
            heading)))
        (message "Linked under %s in %s" my/observations-list-heading name))))))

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
  "Return the weekday of DATE as the headings have it, in full.
In the language of `system-time-locale'."
  (format-time-string "%A" (my/date-to-time date)))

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
              :my/observation ,(list :file file :date date)))))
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

(defun my/observations--heading-day (date)
  "Return the date in the heading of the finished observation.
DATE is the one it was begun with, returned too when the heading has no
date any more.  With another date in the heading, the weekday and the
link to the journal are made to follow it."
  (save-excursion
    (goto-char (point-min))
    (unless (org-at-heading-p) (outline-next-heading))
    (if (not (looking-at my/observations--dated-regexp))
        date
      (let ((new (match-string-no-properties 1)))
        (unless (equal new date)
          ;; Any other word there is not a weekday but a title.
          (when (equal (match-string-no-properties 2) (my/observations--weekday date))
            (replace-match (my/observations--weekday new) t t nil 2))
          (forward-line)
          (let ((line (my/observations--journal-line date)))
            (when (or (null line) (looking-at-p (regexp-quote line)))
              (delete-region (point) (+ (point) (length line)))
              (insert (or (my/observations--journal-line new) "")))))
        new))))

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

(defun my/observations--ask-journal (file date)
  "Ask about the journal link of the observation of DATE in FILE."
  ;; Only the note of today is made here; for another day there may be no
  ;; journal to offer.
  (when (and (or (my/journal-file-for-date date)
                 (equal date (my/date-of)))
             (my/observations--read-journal date))
    ;; The heading gets its identifier only now, so that an observation
    ;; without a link has no drawer.
    (let ((id (save-excursion
                (goto-char (point-min))
                (when (or (org-at-heading-p) (outline-next-heading))
                  (denote-link-ol-get-id)))))
      ;; The journal has the day already: the title says enough.
      (setq my/observations--journal-link
            (cons date (my/observations--link file id nil))))))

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
    (my/observations--ask-journal
     file (my/observations--heading-day (plist-get observation :date)))
    (setq my/observations--saved file)))

(defun my/observations--link-in-journal (date link)
  "Add LINK to the journal note of DATE, made when there is none."
  (let ((journal (my/journal-file-for-date date)))
    (unless journal
      (make-directory my-notes-journal t)
      (save-window-excursion
        (save-current-buffer
          (my/denote-journal-new-today)
          (setq journal (buffer-file-name)))))
    (my/observations--add-link journal link)))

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
  (pcase-let ((`(,date . ,link) my/observations--journal-link))
    (when link
      (setq my/observations--journal-link nil)
      (condition-case err
          (progn
            (my/observations--link-in-journal date link)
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
;; On: the Observation column in the Create menu, the link in the Insert
;; menu, the question about the journal, the order by date, the heading of
;; the links kept last in other notes, and the keyword among Denote's own.
;; Off: none of them; the notes stay as they are and the commands remain
;; for M-x.
;;
;; Everything about observations stands together in the Create menu.  The
;; link is in the Insert menu as well, where the other links are; there it
;; is grey outside an observation note.

(defconst my/observations--menu-entries
  '((insert my/notes-create-menu (0 1)
            ["Observation"
             ("o" "Add"                my/observation-add)
             ("D" "Add, another day"   my/observation-add-dated)
             ("O" "Conclusions"        my/observation-conclude)
             ("l" "Link into a note"   my/observation-link
              :inapt-if-not my/observations--current)])
    (append my/notes-insert-menu (0 0 -1)
            ("o" "Observation into a note" my/observation-link
             :inapt-if-not my/observations--current)))
  "Menu entries of this module, for `my/transient-entries'.")

(define-minor-mode my/observations-mode
  "Observation notes as a module, switched on and off.
On: the Observation column in the Create menu (C-c n c), o in the Insert
menu (C-c n i) and, when an observation is finished, the question about
the journal and the order by date.  Off:
none of them; the commands remain for M-x.  Customize saves the position
in this machine's settings."
  :global t
  :init-value t
  :group 'my/observations
  (if my/observations-mode
      (progn
        (add-hook 'org-capture-prepare-finalize-hook #'my/observations--finish)
        (add-hook 'org-capture-after-finalize-hook #'my/observations--finished)
        (add-to-list 'my/note-closing-headings my/observations-list-heading)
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
