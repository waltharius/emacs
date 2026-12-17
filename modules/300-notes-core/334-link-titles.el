;;; 334-link-titles.el --- Link texts follow the titles of the notes they open -*- lexical-binding: t; -*-

;; MyPKS-Requires: 227-denote-identifiers
;; MyPKS-Optional: yes
;; MyPKS-Switch: my/link-titles-mode
;; Docs: ~/.emacs.d/function_helper.org::#link-titles

;;; Commentary:
;; A `denote:' link finds its note by the identifier, so renaming the
;; note never breaks it -- but the text of the link, written when the
;; link was made, still shows the old title:
;;
;;   [[denote:20261010T101500][Stary tytuł]]   opens the note now titled
;;                                             "Nowy tytuł"
;;
;; This module rewrites such texts to the current title, on demand:
;;
;;   C-c n d t   this note: every link in it, at once, then saved
;;   C-c n d p   the link at point: its text becomes the title, always
;;   C-c n d T   all notes: a preview first, then one question, then
;;               every changed note saved; broken links listed with it
;;
;; NOT AUTOMATIC, AND WHY.  Obsidian rewrites links the moment a note is
;; renamed because it keeps an index of every link.  Denote keeps none:
;; the links are only text in the files, found by reading the files.
;; Reading three thousand notes after every rename would make renaming
;; slow, and a rename done outside Emacs (a file manager, git, another
;; machine through Syncthing) would be missed anyway.  A command run now
;; and then finds every case, whoever renamed the note.
;;
;; WHICH TEXTS ARE CHANGED.  Not every text that differs from the title:
;; many links are written with other words on purpose -- the days of a
;; week list ("Poniedziałek 2026-12-14", 205-notes.el), "this argument",
;; a shortened title.  Overwriting those would destroy what was written.
;; A text is changed only when it IS A TITLE THE NOTE HAS HAD: the text
;; turned into a file-name slug the way Denote names files (`denote-
;; sluggify', so "Stary tytuł" becomes "stary-tytuł") equals the title
;; part of one of the note's file names, past or present.
;;
;; Past file names come from git: Denote renames the file when the title
;; changes, and the notes folder is committed by 207-git.el, so `git log
;; --diff-filter=A' lists every name every note has had -- in one call,
;; without any index of our own.  Without git (or with
;; `my/link-titles-git-history' off) only the present file name is known,
;; which still covers a title changed in the front matter while the file
;; kept its old name.  A link whose text is not recognised is left as it
;; is and counted ("left as written"); `C-c n d p' on it sets the title
;; anyway, as does Org's own `C-c C-l'.
;;
;; THE SHAPE OF THE TEXT IS KEPT.  Denote's own `denote-link' writes the
;; signature before the title ("11a  Kant"), the modules of this
;; configuration write the title alone.  A text that was signature and
;; title gets Denote's description again (`denote-get-link-description',
;; which follows `denote-link-description-format'); a text that was the
;; title alone gets the title alone.
;;
;; WHAT IS NEVER TOUCHED:
;;   - links to a heading (`denote:ID::#custom-id'): their text names
;;     the heading, not the note;
;;   - links without a text (`[[denote:ID]]');
;;   - links inside source, example and export blocks: examples of link
;;     syntax, not links;
;;   - Markdown notes: their links have another syntax, and the scan
;;     covers .org files;
;;   - notes outside the silos: the staging inbox, a folder no silo
;;     names (see SCOPE below).
;;
;; WHAT IS REPORTED, NOT CHANGED:
;;   - broken links: no file has the identifier (the same finding as
;;     `my/denote-check-broken-links' of 826-maintenance.el, here because
;;     the run reads every link anyway);
;;   - links whose identifier several notes carry: which note they open
;;     is not decided yet (`my/denote-check-identifiers' lists them);
;;   - notes open with unsaved changes of their own (all-notes run only):
;;     saving them would save a half-written edit with ours -- the rule
;;     of `my/denote-call-tidily' (204-denote.el).  Save, run again.
;;
;; SAVED AT ONCE.  Every note changed is saved straight away: through its
;; buffer when it is open (so undo and the auto-commit see it), written
;; in one step on disk otherwise (`my/write-region-atomically',
;; 000-core.el).  `C-c n d t' and `C-c n d p' save the current note
;; whatever it held: they were called on it.
;;
;; SCOPE: THE SILOS ONLY (since 2026-12-17b).  The notes read and
;; changed are the .org notes of the silos, the list asked of 000-core.el
;; at each run (`my/silo-dirs': the enabled silos of `my/silos', a silo
;; added or switched off there counts at once).  The staging inbox is
;; not a silo and is left out: its migrated notes hold many links that
;; open nothing, which would bury the report.  `C-c n d t' and `p' refuse
;; in a note outside the silos for the same reason.  (The first version
;; read every note under `my-notes-dir', inbox included, as the
;; maintenance checks of 826 do.)
;;
;; A link is resolved among the files Denote itself can open, its own
;; list (`denote-directory-files' with identifiers), so the run calls
;; broken exactly the links Denote cannot follow: folders Denote is told
;; to skip (`denote-excluded-directories-regexp': the inbox, a disabled
;; silo) hold no targets.  Attachments and Markdown notes are in the
;; list: a link to a PDF is not broken.  When several files carry the
;; identifier and exactly one of them is a note (.org, .md, .txt, the
;; others being exports such as the PDF of the note), that note is the
;; one; two notes make it ambiguous.
;;
;; DEPENDENCIES.  000-core.el: the silos (`my/silo-dirs') and the file
;; walk.  227-denote-identifiers.el (core): the identifier regexp and the
;; identifier table.  Denote itself for
;; titles, slugs and the description format.  212-transient.el is
;; optional: the menu entries skip themselves without it, and the
;; commands stay for M-x.
;;
;; Docs: ~/.emacs.d/function_helper.org::#link-titles

;;; Code:

(require 'subr-x)
(require 'seq)
(require 'cl-lib)
(require 'denote)
(require 'ol)
(require 'grep)

(declare-function org-in-regexp "org-macs" (regexp &optional nlines visually))

(defgroup my/link-titles nil
  "Link texts that follow the titles of the notes (334-link-titles.el)."
  :tag "Link titles"
  :group 'mypks-notes)

(defcustom my/link-titles-git-history t
  "Non-nil: titles a note had before are read from git.
The notes folder's history (`git log') lists every file name each note
has had; a link whose text is one of those titles is brought up to
date.  Nil, or no git repository: only the present file name and title
are known, so a text holding an older title is left as written."
  :type 'boolean
  :group 'my/link-titles)

(defconst my/link-titles-report-buffer "*Link titles*"
  "Name of the buffer listing what a run changed and found.")

;; ============================================================
;; READING LINKS
;; ============================================================
;; One Org link to a note: [[denote:ID]] or [[denote:ID][text]], with
;; an optional ::search part after the identifier.
;;   group 1  the identifier
;;   group 2  the ::search part (a link to a heading), or nil
;;   group 3  the text, or nil
;; The text may hold a single "]" and line breaks (a filled paragraph);
;; it ends at the first "]]".  `org-link-make-string', which writes the
;; new texts, never leaves "]]" inside one.

(defconst my/link-titles--link-regexp
  (concat "\\[\\[denote:\\(" my/denote-identifier-regexp "\\)"
          "\\(::[^]]*\\)?\\]"
          "\\(?:\\[\\(\\(?:[^]]\\|\\][^]]\\)*?\\)\\]\\)?\\]")
  "Regexp of an Org `denote:' link; see the comment above it.")

(defun my/link-titles--norm (text)
  "TEXT with runs of white space made one space, trimmed.
Also drops zero-width spaces, which `org-link-make-string' adds to a
text ending in a bracket.  Two texts equal after this read the same."
  (string-trim (replace-regexp-in-string
                "[ \t\n]+" " " (string-replace "\u200b" "" text))))

(defun my/link-titles--key (text)
  "TEXT as the title part of a Denote file name would hold it."
  (denote-sluggify 'title (my/link-titles--norm text)))

(defun my/link-titles--in-block-p ()
  "Non-nil when point is inside a source, example or export block."
  (save-excursion
    (save-match-data
      (let ((case-fold-search t))
        (and (re-search-backward
              "^[ \t]*#\\+\\(begin\\|end\\)_\\(?:src\\|example\\|export\\)\\_>" nil t)
             (equal (downcase (match-string 1)) "begin"))))))

;; ============================================================
;; WHAT THE NOTES ARE CALLED, NOW AND BEFORE
;; ============================================================

(defun my/link-titles--identified-files ()
  "Every file with an identifier that Denote can open from a link.
Denote's own list: notes of any type and attachments, without the
folders `denote-excluded-directories-regexp' hides (the inbox, a
disabled silo)."
  (denote-directory-files nil nil nil nil :has-identifier))

(defun my/link-titles--silo-notes ()
  "The .org notes of the enabled silos, in `my/silos' order.
The silos are asked of 000-core.el at each call, never listed here."
  (delete-dups
   (seq-mapcat (lambda (dir) (my/notes-files dir "\\.org\\'" t))
               (delq nil (my/silo-dirs)))))

(defun my/link-titles--in-silo-p (file)
  "Non-nil when FILE is inside one of the enabled silos."
  (and file
       (seq-some (lambda (dir) (and dir (file-in-directory-p file dir)))
                 (my/silo-dirs))))

(defun my/link-titles--git-names (&optional ids)
  "Return a hash: identifier -> file names it has had, from git.
Only the names (no folder).  IDS limits the search to those
identifiers, which is faster for one note; nil reads the whole history.
Empty when `my/link-titles-git-history' is nil, git is missing or the
notes folder is not in a repository."
  (let ((table (make-hash-table :test #'equal)))
    (when (and my/link-titles-git-history
               (executable-find "git")
               (file-directory-p my-notes-dir))
      (with-temp-buffer
        (let ((default-directory (file-name-as-directory my-notes-dir))
              ;; File names with Polish letters arrive as written, not
              ;; as octal escapes, and are read as UTF-8.
              (coding-system-for-read 'utf-8)
              (args (append '("-c" "core.quotePath=false" "log" "--format="
                              "--name-only" "--diff-filter=A" "--no-renames" "--")
                            (mapcar (lambda (id) (format ":(glob)**/%s*" id)) ids))))
          (when (eq 0 (apply #'process-file "git" nil '(t nil) nil args))
            (goto-char (point-min))
            (while (not (eobp))
              (let* ((name (file-name-nondirectory
                            (buffer-substring-no-properties
                             (line-beginning-position) (line-end-position))))
                     (id (my/denote-file-identifier name)))
                (when id
                  (unless (member name (gethash id table))
                    (puthash id (cons name (gethash id table)) table))))
              (forward-line 1))))))
    table))

(defun my/link-titles--note-file-p (file)
  "Non-nil when FILE is a note (Org, Markdown, text), not an attachment."
  (denote-file-has-supported-extension-p file))

(defun my/link-titles--pick (files)
  "Return the file a link to FILES opens, `ambiguous', or nil for none.
One file: that one.  Several: the only note among them (the others are
exports or attachments sharing its identifier); two notes or more, or
none, are `ambiguous'."
  (cond
   ((null files) nil)
   ((null (cdr files)) (car files))
   (t (let ((notes (seq-filter #'my/link-titles--note-file-p files)))
        (if (and notes (null (cdr notes))) (car notes) 'ambiguous)))))

(defun my/link-titles--target (id context)
  "Return what CONTEXT knows of the note with ID, computed once.
A plist: :status (`ok', `broken' or `ambiguous'), and for `ok' :file,
:title (what a link text holds when it is the title alone), :denote
\(Denote's description: the signature and the title by default), :note
\(non-nil for a note with front matter), :title-keys and :sig-keys (the
slugs of every title the note has had, alone and after its signature).
CONTEXT is a plist: :table (identifier -> files), :history (from
`my/link-titles--git-names'), :cache."
  (let ((cache (plist-get context :cache)))
    (or (gethash id cache)
        (puthash
         id
         (let ((file (my/link-titles--pick (gethash id (plist-get context :table)))))
           (cond
            ((null file) (list :status 'broken))
            ((eq file 'ambiguous) (list :status 'ambiguous))
            (t
             (let* ((type (denote-filetype-heuristics file))
                    (title (denote-retrieve-title-or-filename file type))
                    ;; Outside any region: Denote's default description
                    ;; is the active region when there is one.
                    (described (with-temp-buffer
                                 (denote-get-link-description file type)))
                    (names (cons (file-name-nondirectory file)
                                 (gethash id (plist-get context :history))))
                    (current-sig (denote-retrieve-filename-signature file))
                    title-keys sig-keys)
               (dolist (name names)
                 (when-let* ((slug (denote-retrieve-filename-title name)))
                   (push slug title-keys)
                   (when-let* ((sig (denote-retrieve-filename-signature name)))
                     (push (concat (denote-sluggify 'title sig) "-" slug) sig-keys))))
               ;; The title in the front matter may be newer than the
               ;; file name (changed without renaming the file).
               (push (my/link-titles--key title) title-keys)
               (when current-sig
                 (push (my/link-titles--key (concat current-sig " " title)) sig-keys))
               (list :status 'ok :file file :title title :denote described
                     :sig current-sig
                     :note (my/link-titles--note-file-p file)
                     :title-keys (delete-dups title-keys)
                     :sig-keys (delete-dups sig-keys))))))
         cache))))

(defun my/link-titles--current-p (text target)
  "Non-nil when TEXT already reads as TARGET's title or description.
For a note, the words must be the same (spaces aside): a title changed
only in its letters' case or punctuation is a change.  For an
attachment, whose title is only the slug in its file name, the slug
must be the same: \"Some article\" is not rewritten to \"some-article\"."
  (if (plist-get target :note)
      (member (my/link-titles--norm text)
              (list (my/link-titles--norm (plist-get target :title))
                    (my/link-titles--norm (plist-get target :denote))))
    (member (my/link-titles--key text)
            (list (my/link-titles--key (plist-get target :title))
                  (my/link-titles--key (plist-get target :denote))))))

(defun my/link-titles--new-text (text target)
  "Return the text TEXT should become for TARGET, or nil to leave it.
Nil when TEXT is no title the note has had: it was written that way on
purpose.  Signature and title stay signature and title (Denote's
description), the title alone stays the title alone."
  (let ((key (my/link-titles--key text)))
    (cond
     ((member key (plist-get target :sig-keys))
      (if (plist-get target :sig)
          (plist-get target :denote)
        ;; The note has lost its signature since.
        (plist-get target :title)))
     ((member key (plist-get target :title-keys))
      (plist-get target :title)))))

;; ============================================================
;; FINDING
;; ============================================================
;; A finding is a plist: :file, :line, :id, :status, :old (the whole
;; link as written), :new (the whole link to write, for `update'),
;; :text and :title (the old and the new text, for the report).
;; Statuses: `update', `broken', `ambiguous', `own' (left as written).
;; Links already up to date, to headings, without a text or inside a
;; block produce no finding.

(defun my/link-titles--scan-text (file context)
  "Return the findings in the current buffer, read as FILE's text.
Point is moved; callers scan a copy or wrap this in `save-excursion'."
  (let (found)
    (save-restriction
      (widen)
      (goto-char (point-min))
      (while (re-search-forward my/link-titles--link-regexp nil t)
        (let ((start (match-beginning 0))
              (old (match-string-no-properties 0))
              (id (match-string-no-properties 1))
              (search (match-beginning 2))
              (text (match-string-no-properties 3))
              (end (point)))
          (unless (or search (null text)
                      (string-empty-p (string-trim text))
                      (save-excursion (goto-char start) (my/link-titles--in-block-p)))
            (let* ((target (my/link-titles--target id context))
                   (status (plist-get target :status))
                   (line (line-number-at-pos start))
                   (new-text (and (eq status 'ok)
                                  (not (my/link-titles--current-p text target))
                                  (my/link-titles--new-text text target))))
              (cond
               ((memq status '(broken ambiguous))
                (push (list :file file :line line :id id :status status :old old)
                      found))
               ((and (eq status 'ok) new-text)
                (push (list :file file :line line :id id :status 'update :old old
                            :new (org-link-make-string (concat "denote:" id) new-text)
                            :text text :title new-text)
                      found))
               ((and (eq status 'ok)
                     (not (my/link-titles--current-p text target)))
                (push (list :file file :line line :id id :status 'own :old old)
                      found)))))
          (goto-char end))))
    (nreverse found)))

(defun my/link-titles--ids-in-buffer ()
  "Return the identifiers the links of the current buffer point at."
  (let (ids)
    (save-excursion
      (save-restriction
        (widen)
        (goto-char (point-min))
        (while (re-search-forward my/link-titles--link-regexp nil t)
          (cl-pushnew (match-string-no-properties 1) ids :test #'equal))))
    ids))

(defun my/link-titles--context (&optional ids)
  "Return a fresh context for a run; IDS limits the git history read."
  (list :table (my/denote-identifier-table (my/link-titles--identified-files))
        :history (my/link-titles--git-names ids)
        :cache (make-hash-table :test #'equal)))

(defun my/link-titles--scan-file (file context)
  "Return FILE's findings and whether its buffer has unsaved changes.
A cons (FINDINGS . MODIFIED).  An open buffer is read rather than the
file, so that unsaved text and line numbers are the ones on screen."
  (let ((buffer (find-buffer-visiting file)))
    (with-temp-buffer
      (if buffer
          (insert (with-current-buffer buffer
                    (save-restriction (widen) (buffer-string))))
        (insert-file-contents file))
      (goto-char (point-min))
      (cons (and (search-forward "[[denote:" nil t)
                 (my/link-titles--scan-text file context))
            (and buffer (buffer-modified-p buffer))))))

;; ============================================================
;; CHANGING
;; ============================================================

(defun my/link-titles--replace-here (findings)
  "Replace the links of FINDINGS in the current buffer; return how many.
Each link is found again by its exact text, not by a position, so text
typed since the scan does not shift it.  Every copy of the same link in
the buffer is replaced (they read the same and open the same note)."
  (let ((count 0))
    (save-excursion
      (save-restriction
        (widen)
        (dolist (pair (delete-dups
                       (mapcar (lambda (f) (cons (plist-get f :old) (plist-get f :new)))
                               findings)))
          (goto-char (point-min))
          (while (search-forward (car pair) nil t)
            (replace-match (cdr pair) t t)
            (setq count (1+ count))))))
    count))

(defun my/link-titles--apply (findings)
  "Write the `update' FINDINGS into their notes and save each at once.
Return a plist: :links (replaced), :files (notes written), :unsaved
\(notes skipped because their buffer has unsaved changes of its own),
:gone (notes where no link was found any more: changed since the scan)."
  (let ((by-file (seq-group-by (lambda (f) (plist-get f :file))
                               (seq-filter (lambda (f) (eq (plist-get f :status) 'update))
                                           findings)))
        (links 0) (files 0) unsaved gone)
    (dolist (group by-file)
      (let* ((file (car group))
             (buffer (find-buffer-visiting file)))
        (if (and buffer (buffer-modified-p buffer))
            (push file unsaved)
          (let ((count (if buffer
                           (with-current-buffer buffer
                             (prog1 (my/link-titles--replace-here (cdr group))
                               (when (buffer-modified-p) (save-buffer))))
                         (with-temp-buffer
                           (insert-file-contents file)
                           (let ((n (my/link-titles--replace-here (cdr group))))
                             (when (> n 0) (my/write-region-atomically file))
                             n)))))
            (if (> count 0)
                (setq links (+ links count) files (1+ files))
              (push file gone))))))
    (list :links links :files files :unsaved (nreverse unsaved) :gone (nreverse gone))))

;; ============================================================
;; THE REPORT
;; ============================================================
;; Lines "FILE:LINE: what" in `grep-mode': RET (or a click) opens the
;; note at the link, n and p move between them -- the shape of the
;; suspect-links report of 227-denote-identifiers.el.

(defun my/link-titles--line (finding)
  "Return FINDING as one line of the report."
  (format "%s:%d: %s"
          (file-relative-name (plist-get finding :file) my-notes-dir)
          (plist-get finding :line)
          (if (eq (plist-get finding :status) 'update)
              (format "\"%s\" -> \"%s\""
                      (my/link-titles--norm (plist-get finding :text))
                      (plist-get finding :title))
            (my/link-titles--norm (plist-get finding :old)))))

(defun my/link-titles--of (status findings)
  "The FINDINGS with STATUS."
  (seq-filter (lambda (f) (eq (plist-get f :status) status)) findings))

(defun my/link-titles--count-notes (findings)
  "How many notes FINDINGS are in."
  (length (delete-dups (mapcar (lambda (f) (plist-get f :file)) findings))))

(defun my/link-titles--report (scope findings &optional unsaved read)
  "Show the report of a run over SCOPE (a string) in its buffer.
FINDINGS as `my/link-titles--scan-text' returns them; UNSAVED the notes
left out because of unsaved changes; READ how many notes were read."
  (let ((updates (my/link-titles--of 'update findings))
        (broken (my/link-titles--of 'broken findings))
        (ambiguous (my/link-titles--of 'ambiguous findings))
        (own (my/link-titles--of 'own findings)))
    (with-current-buffer (get-buffer-create my/link-titles-report-buffer)
      (let ((inhibit-read-only t))
        (erase-buffer)
        (setq default-directory (file-name-as-directory my-notes-dir))
        (insert (format "Link titles: %s, %s.%s\n\n" scope
                        (format-time-string "%Y-%m-%d %H:%M")
                        (if read (format "  %d note(s) read." read) "")))
        (cl-flet ((section (heading items)
                    (when items
                      (insert heading "\n")
                      (dolist (f items) (insert (my/link-titles--line f) "\n"))
                      (insert "\n"))))
          (section (format "To update: %d link(s) in %d note(s) -- the text is a title the note had:"
                           (length updates) (my/link-titles--count-notes updates))
                   updates)
          (section (format "Broken: %d link(s) -- no file has the identifier:" (length broken))
                   broken)
          (section (format "Several notes share the identifier: %d link(s) -- left; C-c n ! i lists them:"
                           (length ambiguous))
                   ambiguous))
        (when unsaved
          (insert (format "Open with unsaved changes, so not changed: %d note(s) -- save them, then run again:\n"
                          (length unsaved)))
          (dolist (file unsaved)
            (insert (format "%s:1: unsaved\n" (file-relative-name file my-notes-dir))))
          (insert "\n"))
        (when own
          (insert (format "Left as written: %d link(s) whose text is no title the note has had\n"
                          (length own))
                  "(lists of days, own wording).  C-c n d p on one sets the title anyway.\n")))
      (grep-mode)
      (goto-char (point-min))
      (display-buffer (current-buffer)))))

(defun my/link-titles--report-note (line)
  "Put LINE at the top of the report buffer, under its first line."
  (when-let* ((buffer (get-buffer my/link-titles-report-buffer)))
    (with-current-buffer buffer
      (let ((inhibit-read-only t))
        (save-excursion
          (goto-char (point-min))
          (forward-line 1)
          (insert line "\n"))))))

(defun my/link-titles--problems-p (findings)
  "Non-nil when FINDINGS hold a broken or an ambiguous link."
  (seq-some (lambda (f) (memq (plist-get f :status) '(broken ambiguous))) findings))

(defun my/link-titles--summary (findings)
  "A short tail for a message: broken, ambiguous and own counts."
  (string-join
   (delq nil
         (list (let ((n (length (my/link-titles--of 'broken findings))))
                 (and (> n 0) (format "%d broken" n)))
               (let ((n (length (my/link-titles--of 'ambiguous findings))))
                 (and (> n 0) (format "%d with a shared identifier" n)))
               (let ((n (length (my/link-titles--of 'own findings))))
                 (and (> n 0) (format "%d left as written" n)))))
   ", "))

;; ============================================================
;; COMMANDS
;; ============================================================

(defun my/link-titles--check-buffer ()
  "Signal unless the current buffer is an Org note in a silo.
A capture buffer counts as the file it captures into."
  (unless (derived-mode-p 'org-mode)
    (user-error "Not an Org note: link titles are updated in Org notes only"))
  (unless (my/link-titles--in-silo-p
           (buffer-file-name (or (buffer-base-buffer) (current-buffer))))
    (user-error "Not a note in a silo: link titles are updated in the silos only")))

;;;###autoload
(defun my/link-titles-refresh-note ()
  "Bring every link text of this note up to date, then save the note.
A text is changed when it is a title the linked note has had (see the
commentary of 334-link-titles.el); other texts are left as written.
The note is saved straight away, with whatever else it held unsaved:
the command was called on it.  Broken links and links whose identifier
several notes share are shown in the `*Link titles*' buffer."
  (interactive)
  (my/link-titles--check-buffer)
  (let* ((file (or buffer-file-name (buffer-name)))
         (context (my/link-titles--context (my/link-titles--ids-in-buffer)))
         (findings (save-excursion (my/link-titles--scan-text file context)))
         (updates (my/link-titles--of 'update findings))
         (count (my/link-titles--replace-here updates))
         (tail (my/link-titles--summary findings)))
    (when (and (> count 0) buffer-file-name)
      (save-buffer))
    (when (my/link-titles--problems-p findings)
      (my/link-titles--report "this note" findings))
    (message "Link titles: %s%s"
             (if (> count 0)
                 (format "%d updated%s" count (if buffer-file-name ", note saved" ""))
               "nothing to update")
             (if (string-empty-p tail) "" (concat "; " tail)))
    count))

;;;###autoload
(defun my/link-titles-refresh-at-point ()
  "Make the text of the `denote:' link at point the linked note's title.
Whatever the text was: this is the way to update a link written with
other words, or with a title that git does not remember.  A text that
was signature and title gets Denote's description, otherwise the title
alone.  The note is saved straight away."
  (interactive)
  (my/link-titles--check-buffer)
  (unless (org-in-regexp my/link-titles--link-regexp 3)
    (user-error "No denote: link at point"))
  (let ((start (match-beginning 0))
        (end (match-end 0))
        (id (match-string-no-properties 1))
        (text (match-string-no-properties 3)))
    (when (match-beginning 2)
      (user-error "A link to a heading: its text names the heading, not the note"))
    (let ((target (my/link-titles--target id (my/link-titles--context (list id)))))
      (pcase (plist-get target :status)
        ('broken (user-error "No file has the identifier %s" id))
        ('ambiguous (user-error "Several notes have the identifier %s; C-c n ! i lists them" id)))
      (let* ((new-text (if (and text (plist-get target :sig)
                                (member (my/link-titles--key text) (plist-get target :sig-keys)))
                           (plist-get target :denote)
                         (plist-get target :title)))
             (new (org-link-make-string (concat "denote:" id) new-text)))
        (if (equal new (buffer-substring-no-properties start end))
            (message "Link titles: this link already reads \"%s\"" new-text)
          (save-excursion
            (goto-char start)
            (delete-region start end)
            (insert new))
          (when buffer-file-name (save-buffer))
          (message "Link titles: \"%s\"%s" new-text
                   (if buffer-file-name ", note saved" "")))))))

;;;###autoload
(defun my/link-titles-refresh-all ()
  "Bring link texts up to date in every note, after a preview.
Reads every .org note of the silos (`my/silo-dirs'; the staging inbox
is not one), and lists in the `*Link titles*' buffer the links to
update, the broken ones, the ones whose identifier several notes share,
and how many were left as written.  One question then updates them
all; each changed note is saved at once.  A note open with unsaved
changes of its own is left out and listed: save it, then run again."
  (interactive)
  (let* ((files (my/link-titles--silo-notes))
         (context (my/link-titles--context))
         findings unsaved)
    (dolist (file files)
      (let ((result (my/link-titles--scan-file file context)))
        (setq findings (nconc findings (car result)))
        (when (and (cdr result)
                   (seq-some (lambda (f) (eq (plist-get f :status) 'update)) (car result)))
          (push file unsaved))))
    (setq unsaved (nreverse unsaved))
    (let* ((updates (my/link-titles--of 'update findings))
           (writable (seq-remove (lambda (f) (member (plist-get f :file) unsaved)) updates)))
      (if (not (or updates (my/link-titles--problems-p findings)))
          (message "Link titles: every link up to date in %d note(s) of the silos%s"
                   (length files)
                   (let ((tail (my/link-titles--summary findings)))
                     (if (string-empty-p tail) "" (concat "; " tail))))
        (my/link-titles--report "all notes of the silos" findings unsaved (length files))
        (if (and writable
                 (y-or-n-p (format "Update %d link(s) in %d note(s) and save them? "
                                   (length writable)
                                   (my/link-titles--count-notes writable))))
            (let* ((done (my/link-titles--apply writable))
                   (line (format "Done: %d link(s) updated in %d note(s), saved.%s"
                                 (plist-get done :links) (plist-get done :files)
                                 (if (plist-get done :gone)
                                     (format "  %d note(s) changed since the preview: run again."
                                             (length (plist-get done :gone)))
                                   ""))))
              (my/link-titles--report-note line)
              (message "Link titles: %s" line))
          (my/link-titles--report-note
           (if writable "Nothing changed (answered no)." "Nothing to change."))
          (message "Link titles: nothing changed"))))))

;; ============================================================
;; ON AND OFF
;; ============================================================
;; `my/link-titles-mode' is this module's switch (module contract, rule
;; 12).  On: the column "Link titles" in the Document menu (C-c n d),
;; inserted before its Quit column, a place that belongs to
;; 212-transient.el itself.  Off: the column is gone; the commands stay
;; for M-x.
;;
;; In the Document menu because renaming is there (C-c n d r): the link
;; texts are what a rename leaves behind.  "T" is a capital because it
;; writes into many notes, as the repairs of C-c n ! are.

(defconst my/link-titles--menu-entries
  '((insert my/notes-doc-menu (0 1)
            ["Link titles"
             ("t" "This note"           my/link-titles-refresh-note)
             ("p" "Link at point"       my/link-titles-refresh-at-point)
             ("T" "All notes (preview)" my/link-titles-refresh-all)]))
  "Menu entries of this module, for `my/transient-entries'.")

(define-minor-mode my/link-titles-mode
  "Link titles as a module, switched on and off.
On: the column Link titles in the Document menu (C-c n d t, p, T).
Off: the column is gone, and the commands remain for M-x.  Customize
saves the position in this machine's settings."
  :global t
  :init-value t
  :group 'my/link-titles
  (with-eval-after-load '212-transient
    (when (fboundp 'my/transient-entries)
      (my/transient-entries my/link-titles-mode my/link-titles--menu-entries))))

(my/link-titles-mode (if my/link-titles-mode 1 -1))

(provide '334-link-titles)
;;; 334-link-titles.el ends here
