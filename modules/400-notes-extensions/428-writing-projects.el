;;; 428-writing-projects.el --- Writing projects: registry, membership, progress -*- lexical-binding: t; -*-

;; MyPKS-Requires:
;; MyPKS-Optional: yes

;;; Commentary:
;; A writing project is a directory under `my/writing-projects-directory'
;; containing one hub file named after the directory, plus subdirectories
;; for material that is not a note (mail, for now).
;;
;; The text itself does NOT live here.  Everything written stays in the
;; Denote silos and carries a `#+project:' line naming the projects it
;; belongs to.  The project directory holds the organisational layer only.
;; That split is deliberate: notes are knowledge and outlive the project,
;; while the hub, its task list and its mail are scaffolding that dies with
;; the deadline.  The hub is a window onto the silos, not a container.
;;
;; TWO RELATIONS, TWO MECHANISMS.  A note can belong to a project or merely
;; mention it, and conflating them makes the project list useless:
;;
;;   belongs   -> `#+project: slug' in the note's front matter, plus a link
;;                in the hub's materials section (the hub is the fast path,
;;                the keyword is repair data)
;;   mentions  -> Denote keyword `slug' in the file name, nothing else
;;
;; A journal entry tagged `licencjat' records that something about the
;; thesis happened that day.  It is not a chapter.  Listing it as project
;; material would be wrong, so mentions are shown separately and can be
;; promoted with one key.
;;
;; Because a member note may also carry the Denote keyword, the mentions
;; listing subtracts everything already under materials: what remains is
;; exactly the set of candidates for promotion, which is the only reason
;; to look at that section at all.
;;
;; THE DESCRIPTION -- what the project is for, in the owner's words --
;; is the first section of the hub.  It is the one part of the hub that
;; is neither derived from the notes nor a task: like the deadline and
;; the character target it exists only here, and like them it goes with
;; the project when the project is deleted.  A separate note would
;; outlive the project in a silo, under a name nobody chose.  Old
;; versions are in the project's git history, not kept in the file.
;; The section carries `:VISIBILITY: all', so the hub's
;; `#+startup: overview' folds everything except the description.
;;
;; LINKS ARE BY IDENTIFIER.  Hub entries are `[[denote:IDENTIFIER][Title]]',
;; and a Denote identifier is fixed at creation and survives every rename.
;; Adding a keyword to a chapter changes its file name and breaks nothing.
;; Only the description goes stale, which is cosmetic and repaired by
;; `my/writing-project-refresh-titles'.
;;
;; This does NOT extend to `#+INCLUDE:', which takes a path and therefore
;; does break on rename.  Assembling a manuscript needs identifiers
;; resolved to paths at export time; that belongs to the export layer, not
;; here.
;;
;; PROGRESS is measured against a character target, over the files linked
;; under the "Text" section only.  Source notes and outlines are excluded
;; because they are not the deliverable.  The measurement runs on exported
;; plain text rather than the Org source: a publisher counts the characters
;; the reader gets, and front matter, drawers and citation syntax can be a
;; fifth of an Org file.
;;
;; RELATION TO OTHER MODULES
;; - Requires nothing.  Degrades if `denote' or `pandoc' are absent;
;;   creating notes needs `denote' and says so rather than failing.
;; - Appends to the menus of 212-transient via `my/transient-append', so a
;;   missing 212-transient leaves the entry out instead of breaking init.
;; - Owns `org-agenda-files' when 437-tasks.el is absent.  When it is
;;   present, that module owns the variable and this one supplies the
;;   project half of the list; see the Agenda section below.  The
;;   setting that used to live in 205-notes.el has been removed.
;; - Requires `org-clock-persist-file' to name a real file (no-littering
;;   sets it, 000-core.el).  See the
;;   Clock section: 204-denote.el used to set it to nil.
;;
;; Docs: ~/.emacs.d/function_helper.org::#writing-projects

;;; Code:

(require 'subr-x)
(require 'seq)
;; Its menu is a transient prefix: the macro must be defined before
;; this file is read, whatever loaded first (2026-10-22, weekly test
;; `alone': 'void-function transient-define-prefix' with transient 0.13).
(require 'transient)
;; `org-link-make-string' and `org-link-bracket-re', for link text.
(require 'ol)

;; Org's clock and D-Bus load when used; named here for the compiler.
(defvar org-clock-persist)
(defvar org-clock-history-length)
(defvar org-clock-out-remove-zero-time-clocks)
(defvar org-clock-report-include-clocking-task)
(declare-function dbus-call-method "dbus" (bus service path interface method &rest args))
(declare-function org-emacs-idle-seconds "org-clock" ())

;; ============================================================
;; OPTIONS
;; ============================================================

(defgroup my/writing-projects nil
  "Managing long-form writing projects."
  :tag "Writing projects"
  :group 'mypks-writing)

(defcustom my/writing-projects-directory (expand-file-name "~/projects/")
  "Root directory holding one subdirectory per writing project.

Deliberately outside the notes tree.  Notes are synchronised by
Syncthing; project directories are meant to be independent git
repositories, and a git repository inside a Syncthing folder needs
`.git' excluded on every device to avoid concurrent writes to the
index."
  :type 'directory
  :group 'my/writing-projects)

(defcustom my/writing-project-subdirectories '("email")
  "Subdirectories created inside every new project directory."
  :type '(repeat string)
  :group 'my/writing-projects)

(defcustom my/writing-project-silos
  (my/silo-dirs)
  "Directories scanned when rebuilding project membership from notes.

Only used by the on-demand rebuild and mention-refresh commands.
Ordinary operation reads the hub, which is one file, because scanning
several thousand notes on every project visit would make the project
unusable."
  :type '(repeat directory)
  :group 'my/writing-projects)

(defcustom my/writing-project-note-directory
  my-notes-pks
  "Silo in which `my/writing-project-new-note' creates notes.

Project text lives in the knowledge silo like any other note, not in
the project directory.  A chapter draft is still a note: it is
searched, linked and transcluded with everything else, and it outlives
the project as material even when the project itself is finished and
archived."
  :type 'directory
  :group 'my/writing-projects)

(defcustom my/writing-keyword-new-notes t
  "When non-nil, new project notes also carry the project slug as a
Denote keyword.

The keyword is what makes a note findable by the ordinary Denote
commands -- `denote-open-or-create', `consult-denote' and a plain file
listing all key off the file name.  Without it a chapter is reachable
only through its hub.

It does mean a member note also satisfies the mention search, which is
why `my/writing-project-refresh-mentions' subtracts current members
before listing."
  :type 'boolean
  :group 'my/writing-projects)

(defcustom my/writing-count-with-pandoc t
  "When non-nil, count characters of exported plain text via pandoc.

Pandoc resolves citations and strips front matter, drawers and Org
markup, so the number matches what a reader would receive.  When nil,
or when pandoc is not installed, a cruder in-Emacs count is used that
merely skips keyword lines, drawers and comments."
  :type 'boolean
  :group 'my/writing-projects)

(defcustom my/writing-clock-idle-minutes 10
  "Minutes of idleness after which Org asks what to do with the time.
Takes effect at once."
  :type 'integer
  :set (my/settings-apply-on-set #'my/writing--apply-clock-options)
  :group 'my/writing-projects)

(defcustom my/writing-clock-auto-clockout-seconds 600
  "Seconds of idleness after which a running clock stops by itself.

Ten minutes.  It was thirty, on the theory that this only had to catch
falling asleep over the manuscript.  The case that actually happens is
leaving the desk to deal with something and coming back three hours
later to a clock that has been counting the whole time -- and half an
hour of that is already enough to make the day\='s figures fiction.

Note that `org-clock-idle-time' handles the other half of the problem:
when idleness is noticed while Emacs is still open, Org asks what to do
with the time rather than deciding.  This is the fallback for when
nobody is there to answer.  Nil disables it.  Takes effect from the
next clock-in."
  :type '(choice integer (const nil))
  :set (my/settings-apply-on-set #'my/writing--apply-clock-options)
  :group 'my/writing-projects)

(defcustom my/writing-use-mutter-idle nil
  "When non-nil, take idle time from GNOME Mutter over D-Bus.

On X11 Org can use `xprintidle' to learn how long the *user* has been
idle.  Under Wayland there is no such program, so Org falls back to
Emacs' own idle time -- which means time spent reading in a browser
while an Emacs frame is focused is counted as work.

Mutter exposes the session idle time on D-Bus.  Verify it works on this
machine before enabling:

  dbus-send --print-reply --dest=org.gnome.Mutter.IdleMonitor \\
    /org/gnome/Mutter/IdleMonitor/Core \\
    org.gnome.Mutter.IdleMonitor.GetIdletime

This is off by default because it has not been tested here.  Takes
effect at once."
  :type 'boolean
  :set (my/settings-apply-on-set #'my/writing--apply-idle-source)
  :group 'my/writing-projects)

;; Section headings written into every new hub, and looked for when
;; reading one back.  Configurable because hub files are read and edited
;; by hand and may as well be in the language they are written in, but
;; the defaults are English like the rest of this configuration.
;;
;; Changing these after projects exist orphans their sections: the
;; commands would look for headings that are not there.  Set them once,
;; before creating the first project, or rename the headings in every
;; existing hub at the same time.

(defcustom my/writing-heading-description "Description"
  "Hub heading holding what the project is for.
The first section of a hub, kept open when the hub is opened.  A hub
without it gets it from `my/writing-project-description'."
  :type 'string
  :group 'my/writing-projects)

(defcustom my/writing-heading-tasks "Tasks"
  "Hub heading holding the project's task list."
  :type 'string
  :group 'my/writing-projects)

(defcustom my/writing-heading-time "Time"
  "Hub heading holding the clocktable."
  :type 'string
  :group 'my/writing-projects)

(defcustom my/writing-heading-materials "Materials"
  "Hub heading grouping the two membership sections."
  :type 'string
  :group 'my/writing-projects)

(defcustom my/writing-heading-text "Text"
  "Hub heading listing the notes that make up the deliverable.
Only files linked here count towards the character target."
  :type 'string
  :group 'my/writing-projects)

(defcustom my/writing-heading-sources "Sources"
  "Hub heading listing source notes, outlines and excerpts.
Not counted towards the character target."
  :type 'string
  :group 'my/writing-projects)

(defcustom my/writing-heading-mentions "Mentions"
  "Hub heading listing notes that merely mention the project.
Regenerated wholesale, so nothing may be written there by hand."
  :type 'string
  :group 'my/writing-projects)

(defcustom my/writing-heading-mail "Mail"
  "Hub heading for correspondence belonging to the project."
  :type 'string
  :group 'my/writing-projects)

;; ============================================================
;; FRONT MATTER
;; ============================================================
;; Deliberately a `#+keyword:' line rather than an Org property.  Org
;; properties live in a drawer under a heading, and Denote notes start with
;; `#+title:' and often have no top-level heading at all, so a file-scope
;; property would need the awkward `#+PROPERTY: PROJECT foo' form.  A plain
;; keyword line matches what Denote already writes, is greppable from a
;; shell, and takes several values separated by spaces.

(defun my/writing--front-matter-end ()
  "Return the end of the current buffer's front matter.
The front matter is the run of `#+KEY:' lines at the top, as Denote
writes it.  A keyword further down -- an example in a source block, a
quoted note -- is body text: until 2026-10-24 the first 2000
characters were searched, and a `#+project:' line in the body of a
short note was read as its membership and rewritten (outside audits of
2026-10-24, the same fault as in 826-maintenance)."
  (save-excursion
    (goto-char (point-min))
    (while (looking-at "#\\+[[:alnum:]_-]+:")
      (forward-line 1))
    (point)))

(defun my/writing--keyword-in-buffer (keyword)
  "Return the value of KEYWORD in the current buffer's front matter, or nil."
  (save-excursion
    (goto-char (point-min))
    (when (re-search-forward
           (format "^#\\+%s:[ \t]+\\(.+\\)$" (regexp-quote keyword))
           (my/writing--front-matter-end) t)
      (string-trim (match-string-no-properties 1)))))

(defun my/writing--read-keyword (file keyword)
  "Return the value of KEYWORD from FILE front matter, or nil.

A live buffer visiting FILE wins over the copy on disk, so that a hub
edited and not yet saved still reports its own target.  Otherwise only
the head of the file is read: loading whole notes here would make
membership scans needlessly slow."
  (let ((buffer (find-buffer-visiting file)))
    (if buffer
        (with-current-buffer buffer (my/writing--keyword-in-buffer keyword))
      (when (file-readable-p file)
        (with-temp-buffer
          (insert-file-contents file nil 0 2000)
          (my/writing--keyword-in-buffer keyword))))))

(defun my/writing-file-projects (file)
  "Return the list of project slugs FILE declares membership in."
  (when-let* ((value (my/writing--read-keyword file "project")))
    (split-string value "[ \t]+" t)))

(defun my/writing--set-file-projects (slugs)
  "Write SLUGS as the `#+project:' line of the current buffer.

Replaces the whole line, so callers pass the complete list.  Membership
is additive -- see `my/writing--add-file-project'.

Placed after the last front-matter keyword so it joins the existing
block instead of landing in the body."
  (save-excursion
    (goto-char (point-min))
    (let ((end (my/writing--front-matter-end)))
      (if (re-search-forward "^#\\+project:.*$" end t)
          (replace-match (concat "#+project: " (string-join slugs " ")) t t)
        (goto-char end)
        (insert "#+project: " (string-join slugs " ") "\n")))))

(defun my/writing--add-file-project (slug)
  "Add SLUG to the current buffer's project list, keeping the others.

A note routinely belongs to more than one project: a section written
for a chapter is often reused in a talk, and both should find it.
Returns non-nil when the buffer changed."
  (let ((current (my/writing-file-projects (buffer-file-name))))
    (unless (member slug current)
      (my/writing--set-file-projects (append current (list slug)))
      t)))

;; ============================================================
;; PROJECT REGISTRY
;; ============================================================
;; There is no registry file.  The set of projects is whatever directories
;; exist, and a project is valid when it contains a hub named after it.
;; A separate index would be a second source of truth that can disagree
;; with the file system, and repairing that disagreement is work nobody
;; wants to do.

(defun my/writing--slugify (name)
  "Turn NAME into a directory name.
Polish characters are kept: the notes tree already uses them and one
transliteration rule applied inconsistently is worse than none.

A name that leaves nothing usable -- empty, or starting with a dot -- is
refused: an empty one named the projects folder itself, and `..' the
folder above it; `my/writing-project-new' then started a git repository
there, and an empty title is one press of RET away (found 2026-10-24
by the tests of this module)."
  (let ((s (string-trim name)))
    (setq s (replace-regexp-in-string "[/\\:*?\"<>|]" "" s))
    (setq s (replace-regexp-in-string "[ \t]+" "-" s))
    (setq s (downcase s))
    (when (or (string-empty-p s) (string-prefix-p "." s))
      (user-error "Not a usable project name: `%s' (empty, or starting with a dot)" name))
    s))

(defun my/writing-project-directory (slug)
  "Return the directory of project SLUG."
  (file-name-as-directory
   (expand-file-name slug my/writing-projects-directory)))

(defun my/writing-hub-file (slug)
  "Return the hub file of project SLUG."
  (expand-file-name (concat slug ".org") (my/writing-project-directory slug)))

(defun my/writing-project-slugs ()
  "Return the slugs of all projects that have a hub file."
  (when (file-directory-p my/writing-projects-directory)
    (seq-filter
     (lambda (slug) (file-exists-p (my/writing-hub-file slug)))
     (seq-remove
      (lambda (name) (string-prefix-p "." name))
      (seq-filter
       (lambda (name)
         (file-directory-p (expand-file-name name my/writing-projects-directory)))
       (directory-files my/writing-projects-directory nil nil t))))))

(defun my/writing--read-project (&optional prompt)
  "Prompt for a project slug with completion, using PROMPT.
The project of the current buffer, when there is one, is offered as the
default."
  (let ((slugs (my/writing-project-slugs)))
    (unless slugs
      (user-error "No writing projects yet -- create one with `my/writing-project-new'"))
    (completing-read (or prompt "Project: ") slugs nil t nil nil
                     (my/writing-current-project))))

(defun my/writing--read-section (&optional prompt)
  "Prompt for one of the two materials sections, using PROMPT."
  (completing-read (or prompt "Section: ")
                   (list my/writing-heading-text my/writing-heading-sources)
                   nil t nil nil my/writing-heading-text))

(defun my/writing-current-project ()
  "Return the slug of the project the current buffer belongs to, or nil.
A buffer inside the project directory belongs to it; so does a note
whose front matter names exactly one project."
  (let ((file (buffer-file-name)))
    (when file
      (or (seq-find (lambda (slug)
                      (string-prefix-p (my/writing-project-directory slug)
                                       (expand-file-name file)))
                    (my/writing-project-slugs))
          (let ((declared (my/writing-file-projects file)))
            (when (= (length declared) 1) (car declared)))))))

;; ============================================================
;; CREATING A PROJECT
;; ============================================================

(defvar my/writing-project-created-hook nil
  "Hook run after a project has been created, before its hub is opened.

Each function is called with the slug and the project directory.

A hook rather than a list of things this module does itself: giving a
new project a git remote, registering it somewhere, generating
scaffolding -- none of that is what a writing-project module is about,
and every one of them would otherwise have to be added here.  Nothing
in this file needs to know which of them exist.")

(defun my/writing--description-section (&optional description)
  "Return a hub's description section, holding DESCRIPTION.
DESCRIPTION nil or blank gives the heading and its drawer only.

The drawer's `:VISIBILITY: all' keeps the section open when the hub
opens folded (`#+startup: overview'): the description is what the
hub is opened to be reminded of, so it should not take a key to see."
  (concat "* " my/writing-heading-description "\n"
          ":PROPERTIES:\n"
          ":VISIBILITY: all\n"
          ":END:\n"
          (if (and description (not (string-blank-p description)))
              (concat (string-trim description) "\n")
            "")
          "\n"))

(defun my/writing--hub-template (title slug target-chars target-date
                                       &optional description)
  "Return the initial contents of a hub file.
TITLE, SLUG, TARGET-CHARS and TARGET-DATE describe the new project;
DESCRIPTION, when given, is what it is for."
  (concat
   "#+title: " title "\n"
   "#+category: " slug "\n"
   "#+project_slug: " slug "\n"
   "#+target_chars: " (number-to-string target-chars) "\n"
   "#+target_date: " target-date "\n"
   "#+startup: overview\n"
   "#+todo: TODO NEXT INPROGRESS WAITING | DONE CANCELLED\n"
   "#+property: Effort_ALL 0:15 0:30 1:00 2:00 4:00 8:00 16:00\n"
   "#+columns: %48ITEM(Task) %TODO %3PRIORITY %8Effort(Est){:} %8CLOCKSUM(Clocked)\n"
   "\n"
   (my/writing--description-section description)
   "* " my/writing-heading-tasks "\n"
   "\n"
   "* " my/writing-heading-time "\n"
   "#+BEGIN: clocktable :scope file :maxlevel 3 :link t :compact t\n"
   "#+END:\n"
   "\n"
   "* " my/writing-heading-materials "\n"
   "** " my/writing-heading-text "\n"
   "Notes that make up the deliverable.  Only these count towards the\n"
   "character target.\n"
   "\n"
   "** " my/writing-heading-sources "\n"
   "Source notes, outlines, excerpts.  Not counted.\n"
   "\n"
   "* " my/writing-heading-mentions "\n"
   "Generated -- this section is overwritten in full.\n"
   "\n"
   "* " my/writing-heading-mail "\n"))

;;;###autoload
(defun my/writing-project-new (title target-chars target-date
                                     &optional description)
  "Create a new writing project.

TITLE is the human-readable name, TARGET-CHARS the size of the finished
text, TARGET-DATE the day it is due, DESCRIPTION what the project is
for (nil or blank: an empty section, filled in later with
`my/writing-project-description').  Creates the directory, the
subdirectories from `my/writing-project-subdirectories', the hub file,
and initialises a git repository if git is available.

The description is asked right after the title, while the idea is
fresh; the title is checked first, so an unusable one is refused
before anything else is typed.

The repository is local: it exists so that a bulk operation gone wrong
can be undone across the whole project at once, which per-file version
history cannot do.  Whether it also gets a remote is decided by
`my/writing-project-created-hook' -- 439-project-git.el attaches one,
and nothing here depends on that module being loaded."
  (interactive
   (let ((title (read-string "Project title: ")))
     ;; An unusable title is refused here, before the other questions.
     (my/writing--slugify title)
     (let ((description (read-string "What is the project for (RET: later): ")))
       (list title
             (read-number "Target characters: " 20000)
             (org-read-date nil nil nil "Deadline: ")
             description))))
  (let* ((slug (my/writing--slugify title))
         (dir (my/writing-project-directory slug))
         (hub (my/writing-hub-file slug)))
    (when (file-exists-p hub)
      (user-error "Project `%s' already exists" slug))
    (make-directory dir t)
    (dolist (sub my/writing-project-subdirectories)
      (make-directory (expand-file-name sub dir) t))
    (with-temp-file hub
      (insert (my/writing--hub-template title slug target-chars target-date
                                        description)))
    (if (executable-find "git")
        (let ((default-directory dir))
          (unless (file-directory-p (expand-file-name ".git" dir))
            (call-process "git" nil nil nil "init" "--quiet")))
      (message "git not found -- project created without a repository"))
    (my/writing-projects-update-agenda-files)
    ;; Before the hub is opened: a hook that publishes the project
    ;; should have finished before anything is edited in it.
    (run-hook-with-args 'my/writing-project-created-hook slug dir)
    (find-file hub)
    (message "Project `%s' created in %s" slug dir)))

;;;###autoload
(defun my/writing-project-open (slug)
  "Open the hub file of project SLUG."
  (interactive (list (my/writing--read-project "Open project: ")))
  (find-file (my/writing-hub-file slug)))

;;;###autoload
(defun my/writing-project-dired (slug)
  "Open the directory of project SLUG in Dired."
  (interactive (list (my/writing--read-project "Project directory: ")))
  (dired (my/writing-project-directory slug)))

;; ============================================================
;; DESCRIPTION
;; ============================================================

(declare-function org-fold-show-entry "org-fold" (&optional hide-drawers))

(defun my/writing--ensure-description-section ()
  "Add the description section to the hub in this buffer when missing.
Inserted above the first heading, where a new hub has it.  Returns
non-nil when it was added; a hub that has it is left untouched."
  (unless (my/writing--section-bounds my/writing-heading-description)
    (save-excursion
      (goto-char (point-min))
      (if (re-search-forward "^\\*+ " nil t)
          (beginning-of-line)
        (goto-char (point-max))
        (unless (bolp) (insert "\n")))
      ;; A blank line between the front matter and the section, as in
      ;; the template.
      (unless (or (bobp)
                  (save-excursion (forward-line -1) (looking-at-p "[ \t]*$")))
        (insert "\n"))
      (insert (my/writing--description-section)))
    t))

(defun my/writing--goto-description-end ()
  "Move point to the end of the description's text in this buffer.
Past the property drawer.  When the section holds no text, to an empty
line under the drawer with a second empty line below it, made when
missing: typing never lands in a heading, and the text stays separated
from the next heading by a blank line, as in a new hub."
  (let* ((bounds (my/writing--section-bounds my/writing-heading-description))
         (text-start (car bounds)))
    (goto-char text-start)
    (when (looking-at "[ \t]*:PROPERTIES:[ \t]*\n\\(?:.*\n\\)*?[ \t]*:END:[ \t]*\n?")
      (setq text-start (match-end 0)))
    (goto-char (cdr bounds))
    (skip-chars-backward " \t\n" text-start)
    (when (<= (point) text-start)
      (goto-char text-start)
      (let ((blank 0))
        (save-excursion
          (while (and (< blank 2) (looking-at "[ \t]*\n"))
            (goto-char (match-end 0))
            (setq blank (1+ blank))))
        (when (< blank 2)
          (save-excursion (insert (make-string (- 2 blank) ?\n))))))))

;;;###autoload
(defun my/writing-project-description (slug)
  "Open the hub of project SLUG at its description, to read or change it.

The description is what the project is for, written when the project
is created (`my/writing-project-new') and rewritten as the aim shifts.
Its earlier versions are in the project's git history (Magit:
`magit-log-buffer-file' on the hub), so the section holds only the
current one.

A hub made before the section existed (2026-12-19) gets it above its
first heading, and is saved; the echo area says so."
  (interactive (list (my/writing--read-project "Description of project: ")))
  (find-file (my/writing-hub-file slug))
  (let ((added (my/writing--ensure-description-section)))
    (when added (save-buffer))
    (my/writing--goto-description-end)
    (when (and (derived-mode-p 'org-mode) (fboundp 'org-fold-show-entry))
      (org-fold-show-entry t))
    (message (if added
                 "Description of %s: section added to the hub"
               "Description of %s")
             slug)))

;; ============================================================
;; HUB SECTIONS
;; ============================================================

(defun my/writing--section-bounds (heading)
  "Return (START . END) of the body of HEADING in this buffer, or nil.
END is the next heading at the same or a shallower level."
  (save-excursion
    (goto-char (point-min))
    (when (re-search-forward
           (format "^\\(\\*+\\) +%s[ \t]*$" (regexp-quote heading)) nil t)
      (let* ((level (length (match-string 1)))
             (start (progn (forward-line 1) (point)))
             (end (or (save-excursion
                        (when (re-search-forward
                               (format "^\\*\\{1,%d\\} " level) nil t)
                          (line-beginning-position)))
                      (point-max))))
        (cons start end)))))

(defun my/writing--links-in-section (heading)
  "Return the Denote identifiers linked under HEADING in this buffer."
  (when-let* ((bounds (my/writing--section-bounds heading)))
    (save-excursion
      (goto-char (car bounds))
      (let (ids)
        (while (re-search-forward "\\[\\[denote:\\([^]]+\\)\\]" (cdr bounds) t)
          (push (match-string-no-properties 1) ids))
        (nreverse ids)))))

(defun my/writing--member-ids ()
  "Return every identifier listed under either materials section."
  (append (my/writing--links-in-section my/writing-heading-text)
          (my/writing--links-in-section my/writing-heading-sources)))

(defun my/writing--link (id title)
  "Return an Org link to Denote identifier ID described by TITLE.
Org's own `org-link-make-string': a title ending in `]' -- `Chapter 2
[draft]' -- written into the brackets as it is ended the link early
and left a stray bracket (until 2026-10-24)."
  (org-link-make-string (concat "denote:" id) title))

(defun my/writing--append-link (heading id title)
  "Append a Denote link to ID titled TITLE at the end of HEADING's body.
Returns nil when HEADING is absent or already lists ID."
  (let ((bounds (my/writing--section-bounds heading)))
    (when (and bounds (not (member id (my/writing--links-in-section heading))))
      (save-excursion
        (goto-char (cdr bounds))
        (skip-chars-backward " \t\n")
        (insert "\n- " (my/writing--link id title) "\n")
        t))))

(defun my/writing--id-to-file (id)
  "Resolve Denote identifier ID to a file path, or nil."
  (when (fboundp 'denote-get-path-by-id)
    (ignore-errors (denote-get-path-by-id id))))

(defun my/writing--file-title (file)
  "Return the title of FILE, falling back to its base name."
  (or (my/writing--read-keyword file "title") (file-name-base file)))

;; ============================================================
;; MEMBERSHIP
;; ============================================================

;;;###autoload
(defun my/writing-project-new-note (slug section title)
  "Create a new note for project SLUG and list it under SECTION.

Asks only for the title.  Everything that makes the note a member is
written automatically: the `#+project:' keyword, the Denote keyword
when `my/writing-keyword-new-notes' is on, and a link from the hub.

The note is created in `my/writing-project-note-directory', not in the
project directory.  Project text is still knowledge: it is searched,
linked and transcluded with every other note, and it stays useful after
the project is finished."
  (interactive
   (list (my/writing--read-project "New note in project: ")
         (my/writing--read-section)
         (read-string "Title: ")))
  (unless (fboundp 'denote)
    (user-error "Denote is not available -- cannot create notes"))
  (when (string-empty-p (string-trim title))
    (user-error "A title is required"))
  ;; A note of a close title already in a silo is offered first, when
  ;; 206-similar-names.el is loaded (since 2026-11-27): y adds that note
  ;; to the project, as `my/writing-project-add-note' does, and nothing
  ;; is created.
  (if-let* ((existing (and (fboundp 'my/similar-names-ask-note)
                           (my/similar-names-ask-note
                            title "Add it to the project instead?"))))
      (with-current-buffer (find-file existing)
        (my/writing-project-add-note slug section))
    (my/writing-project--create-note slug section title)))

(defun my/writing-project--create-note (slug section title)
  "Make the note of `my/writing-project-new-note' and list it."
  (let ((keywords (when my/writing-keyword-new-notes (list slug))))
    ;; `denote' creates the file and visits it, so the new buffer is
    ;; current afterwards and its own file name is the one to use.
    (denote title keywords 'org my/writing-project-note-directory)
    (let ((file (buffer-file-name)))
      (unless file
        (user-error "Denote did not produce a file"))
      (my/writing--add-file-project slug)
      (save-buffer)
      (let ((id (my/writing--keyword-in-buffer "identifier")))
        (if (null id)
            (message "Note created, but it has no identifier -- not linked")
          (with-current-buffer (find-file-noselect (my/writing-hub-file slug))
            (if (my/writing--append-link section id title)
                (progn (save-buffer)
                       (message "Created and listed under %s / %s" slug section))
              (message "Created, but the hub has no `%s' section" section))))))))

;;;###autoload
(defun my/writing-project-add-note (slug section)
  "Add the note in the current buffer to project SLUG under SECTION.

Membership is ADDITIVE: a note already belonging to other projects keeps
them and gains this one.  A note is routinely material for more than one
text, and losing the older membership silently would be worse than any
duplication.

Writes both halves of the relation: the `#+project:' keyword into the
note, and a Denote link into the hub.  The hub is what gets read during
normal work; the keyword is what allows the hub to be rebuilt if it is
lost."
  (interactive
   (list (my/writing--read-project "Add to project: ")
         (my/writing--read-section)))
  (let ((file (buffer-file-name)))
    (unless file (user-error "This buffer is not visiting a file"))
    (unless (derived-mode-p 'org-mode) (user-error "Not an Org buffer"))
    (let ((id (my/writing--keyword-in-buffer "identifier"))
          (title (or (my/writing--keyword-in-buffer "title")
                     (file-name-base file))))
      (unless id
        (user-error "No `#+identifier:' -- this does not look like a Denote note"))
      ;; Note side.
      (when (my/writing--add-file-project slug)
        (save-buffer))
      ;; Hub side.
      (with-current-buffer (find-file-noselect (my/writing-hub-file slug))
        (unless (my/writing--section-bounds section)
          (user-error "Hub has no `%s' section" section))
        (if (my/writing--append-link section id title)
            (progn (save-buffer)
                   (message "Added to %s / %s" slug section))
          (message "Already listed under %s" section))))))

;;;###autoload
(defun my/writing-project-rebuild-materials (slug)
  "Rebuild the hub's materials sections for SLUG by scanning the silos.

Repair, not routine: this reads the head of every note in
`my/writing-project-silos'.  Existing entries are kept and only missing
ones are appended, under the sources heading, because the scan cannot
know whether a note is deliverable text or a source."
  (interactive (list (my/writing--read-project "Rebuild materials of: ")))
  (let ((found '())
        (scanned 0))
    (dolist (silo my/writing-project-silos)
      (when (file-directory-p silo)
        (dolist (file (my/notes-files silo "\\.org\\'" t))
          (setq scanned (1+ scanned))
          (when (member slug (my/writing-file-projects file))
            (push file found)))))
    (let ((added 0))
      (with-current-buffer (find-file-noselect (my/writing-hub-file slug))
        (let ((known (my/writing--member-ids)))
          (dolist (file (nreverse found))
            (let ((id (my/writing--read-keyword file "identifier"))
                  (title (my/writing--file-title file)))
              (when (and id (not (member id known)))
                (when (my/writing--append-link my/writing-heading-sources id title)
                  (push id known)
                  (setq added (1+ added)))))))
        (when (> added 0) (save-buffer)))
      (message "Scanned %d notes, %d newly added to %s" scanned added slug))))

;;;###autoload
(defun my/writing-project-refresh-titles (slug)
  "Update stale link descriptions in SLUG's hub from the notes' titles.

Denote links carry an identifier, which is fixed at creation, so a
renamed note stays linked and nothing breaks.  The description, however,
is a copy of the title made when the link was written, and retitling a
chapter leaves the hub showing the old wording.  This resynchronises it.

Purely cosmetic: nothing depends on the description."
  (interactive (list (my/writing--read-project "Refresh titles in: ")))
  (let ((updated 0))
    (with-current-buffer (find-file-noselect (my/writing-hub-file slug))
      (save-excursion
        (goto-char (point-min))
        ;; Org's own pattern for a bracket link, which also matches a
        ;; description holding brackets.  Compared as whole links, so a
        ;; description Org had to alter (`]' at its end) is not
        ;; rewritten again at every refresh.
        (while (re-search-forward org-link-bracket-re nil t)
          ;; The link's place is kept before the note is read: finding
          ;; and reading it searches too, in other buffers, and changes
          ;; the match data.  Until 2026-10-24 `replace-match' ran after
          ;; that and wrote the new link over the start of the hub,
          ;; where the note's own title had been found (found by the
          ;; tests of this module).
          (let ((start (match-beginning 0))
                ;; Advances past a new link inserted at START, so the
                ;; search goes on after it.
                (end (copy-marker (match-end 0) t))
                (shown (match-string-no-properties 0))
                (target (match-string-no-properties 1))
                (described (match-beginning 2)))
            (when (and described (string-prefix-p "denote:" target))
              (let* ((id (substring target (length "denote:")))
                     (file (my/writing--id-to-file id))
                     (title (and file (my/writing--file-title file)))
                     (link (and title (my/writing--link id title))))
                (when (and link (not (equal link shown)))
                  (goto-char start)
                  (delete-region start end)
                  (insert link)
                  (setq updated (1+ updated)))))
            (goto-char end)
            (set-marker end nil))))
      (when (> updated 0) (save-buffer)))
    (message "%d link description(s) updated" updated)))

;; ============================================================
;; MENTIONS
;; ============================================================
;; Matched on the file name alone.  Denote encodes keywords after `__' in
;; the name, so this needs no file to be opened -- which is what makes it
;; affordable at all, though it still lists several thousand directory
;; entries and is therefore a command, not something run on every visit.
;;
;; Members are subtracted from the result.  A note created by
;; `my/writing-project-new-note' carries the project keyword and would
;; otherwise appear in both lists, and the point of this section is to
;; show what is NOT yet material -- the candidates for promotion.

(defun my/writing--mention-files (slug)
  "Return notes whose Denote keywords include SLUG."
  (let (files)
    (dolist (silo my/writing-project-silos)
      (when (file-directory-p silo)
        (dolist (file (my/notes-files silo "\\.org\\'" t))
          (let ((base (file-name-base file)))
            (when (and (string-match-p "__" base)
                       (member slug (split-string
                                     (cadr (split-string base "__")) "_" t)))
              (push file files))))))
    (sort files #'string>)))

;;;###autoload
(defun my/writing-project-refresh-mentions (slug)
  "Replace the mentions section of SLUG's hub with a fresh listing.

Notes already listed under materials are left out: they are members, and
the purpose of this section is to show what could still become one.

The whole section is overwritten, so nothing may be written there by
hand -- anything worth keeping belongs under materials."
  (interactive (list (my/writing--read-project "Refresh mentions of: ")))
  (let ((files (my/writing--mention-files slug))
        (listed 0))
    (with-current-buffer (find-file-noselect (my/writing-hub-file slug))
      (let ((bounds (my/writing--section-bounds my/writing-heading-mentions))
            (members (my/writing--member-ids)))
        (unless bounds
          (user-error "Hub has no `%s' section" my/writing-heading-mentions))
        (save-excursion
          (delete-region (car bounds) (cdr bounds))
          (goto-char (car bounds))
          (insert "Generated -- this section is overwritten in full.\n"
                  "Notes already under materials are omitted.\n\n")
          (dolist (file files)
            (let ((id (my/writing--read-keyword file "identifier"))
                  (title (my/writing--file-title file)))
              (unless (and id (member id members))
                (setq listed (1+ listed))
                (insert "- "
                        (if id
                            (my/writing--link id title)
                          (org-link-make-string (concat "file:" file) title))
                        "\n"))))
          (insert (if (= listed 0) "No mentions outside materials.\n\n" "\n"))))
      (save-buffer))
    (message "%d mention(s) of %s outside materials (%d matched the keyword)"
             listed slug (length files))))

;; ============================================================
;; PROGRESS
;; ============================================================

(defvar my/writing--char-cache (make-hash-table :test #'equal)
  "Cache of character counts, keyed by (FILE . MODIFICATION-TIME).
Counting shells out to pandoc, which is far too slow to repeat for every
file each time the progress line is drawn.")

(defun my/writing-clear-char-cache ()
  "Empty the character-count cache.
Only needed after changing `my/writing-count-with-pandoc', since
ordinary edits invalidate their own entries through the file's
modification time."
  (interactive)
  (clrhash my/writing--char-cache)
  (message "Character cache cleared"))

(defun my/writing--count-chars-crude (file)
  "Count characters of FILE, skipping keyword lines, drawers and comments."
  (with-temp-buffer
    (insert-file-contents file)
    (goto-char (point-min))
    (flush-lines "^#\\+[a-zA-Z_]+:")
    (goto-char (point-min))
    (flush-lines "^[ \t]*#[^+]")
    (goto-char (point-min))
    (while (re-search-forward "^[ \t]*:[A-Za-z_]+:[ \t]*$" nil t)
      (let ((start (line-beginning-position)))
        (when (re-search-forward "^[ \t]*:END:[ \t]*$" nil t)
          (delete-region start (line-end-position)))))
    (buffer-size)))

(defun my/writing--count-chars (file)
  "Return the character count of FILE, cached on its modification time."
  (let* ((mtime (file-attribute-modification-time (file-attributes file)))
         (key (cons file mtime))
         (hit (gethash key my/writing--char-cache)))
    (or hit
        (let ((n (if (and my/writing-count-with-pandoc (executable-find "pandoc"))
                     (with-temp-buffer
                       (if (zerop (call-process "pandoc" nil t nil
                                                "-f" "org" "-t" "plain" file))
                           (buffer-size)
                         (my/writing--count-chars-crude file)))
                   (my/writing--count-chars-crude file))))
          (puthash key n my/writing--char-cache)
          n))))

(defun my/writing--days-until (date)
  "Return calendar days from today until DATE, an Org date string.
Negative once the date has passed, 0 on the day itself
\(`my/date-days-between', 000-core.el).  Until 2026-10-25 it was seconds
divided by 86400 and rounded up, one day too many late in the evening
before a 25-hour day."
  (when date
    (my/date-days-between (current-time) (org-time-string-to-time date))))

(defun my/writing-project-stats (slug)
  "Return a plist of progress figures for SLUG."
  (with-current-buffer (find-file-noselect (my/writing-hub-file slug))
    (let* ((target (string-to-number
                    (or (my/writing--keyword-in-buffer "target_chars") "0")))
           (date (my/writing--keyword-in-buffer "target_date"))
           (ids (my/writing--links-in-section my/writing-heading-text))
           (files (delq nil (mapcar #'my/writing--id-to-file ids)))
           (chars (apply #'+ 0 (mapcar #'my/writing--count-chars files))))
      (list :target target :chars chars
            :files (length files) :linked (length ids)
            :date date :days (my/writing--days-until date)))))

;;;###autoload
(defun my/writing-project-progress (slug)
  "Report progress of SLUG in the echo area.

Below the target the message says how much to write per day; above it,
how much to cut.  There is no notion of a drafting or editing phase,
because in practice the two alternate from one session to the next and
a flag would spend most of its life set wrongly."
  (interactive (list (or (my/writing-current-project)
                         (my/writing--read-project "Progress of: "))))
  (let* ((s (my/writing-project-stats slug))
         (target (plist-get s :target))
         (chars (plist-get s :chars))
         (days (plist-get s :days))
         (files (plist-get s :files))
         (linked (plist-get s :linked))
         (pct (if (> target 0) (round (* 100.0 (/ (float chars) target))) 0))
         (remaining (- target chars)))
    (message
     "%s: %s / %s chars (%d%%, %d file%s%s) · %s"
     slug chars target pct files (if (= files 1) "" "s")
     ;; A link that resolves to nothing means a note was deleted or its
     ;; identifier changed; silently counting fewer files would hide that.
     (if (= files linked) "" (format ", %d unresolved" (- linked files)))
     (cond
      ((null days) "no deadline")
      ((and (> remaining 0) (> days 0))
       (format "%d days · %d chars/day" days (ceiling (/ (float remaining) days))))
      ((> remaining 0)
       (format "due today or overdue · %d chars short" remaining))
      ((> days 0)
       (format "%d days · %d chars over target" days (- remaining)))
      (t (format "%d chars over target" (- remaining)))))))

;; ============================================================
;; AGENDA
;; ============================================================
;; Only hub files.  205-notes.el used to point `org-agenda-files' at the
;; three silos plus the capture file, which meant every agenda build read
;; some 3700 notes looking for TODO keywords that are not there -- the
;; silos hold no tasks, and the TODOs in docu/ are documentation examples
;; that should never appear as work.  That setting has been removed;
;; leaving both in place would have made the result depend on module load
;; order, which is not something to leave to chance.
;;
;; Personal tasks are not an exception to be carved out here: a project
;; named "Life" is a project like any other.
;;
;; 437-tasks.el ADDS ITS OWN FILES to the same variable, so the same
;; question arises again.  It is answered the same way: one owner.  When
;; that module is loaded it owns `org-agenda-files' outright and this
;; function delegates to it, so pressing "U" in either menu produces the
;; complete list rather than whichever half belongs to the menu that was
;; open.  Without it, this module still sets the variable on its own and
;; the agenda holds the project hubs, as before.
;;
;; Missing files are filtered out.  A project directory that exists on
;; the desktop but not on the laptop would otherwise make `org-agenda'
;; signal instead of showing a shorter agenda.

(defun my/writing-projects-agenda-files ()
  "Return the hub file of every writing project that has one."
  (seq-filter #'file-exists-p
              (mapcar #'my/writing-hub-file (my/writing-project-slugs))))

(defun my/writing-projects-update-agenda-files (&optional interactive)
  "Set `org-agenda-files' to the hub file of every writing project.

Delegates to `my/tasks-update-agenda-files' when 437-tasks.el is
loaded, because that module contributes files of its own and only one
of the two can have the last word.

INTERACTIVE is non-nil when called as a command (M-x, a key, a menu):
an argument rather than `called-interactively-p', which answers nil for
a command run from a transient menu."
  (interactive (list t))
  (if (fboundp 'my/tasks-update-agenda-files)
      (my/tasks-update-agenda-files interactive)
    (setq org-agenda-files (my/writing-projects-agenda-files))
    (when interactive
      (message "org-agenda-files: %d project(s)" (length org-agenda-files)))))

(with-eval-after-load 'org
  ;; Skipped when 437-tasks.el is present: that module registers its own
  ;; `with-eval-after-load' later and would immediately overwrite this.
  ;; Both orders end at the same value; running it twice only wastes a
  ;; directory scan and makes the sequence harder to follow.
  (unless (fboundp 'my/tasks-update-agenda-files)
    (my/writing-projects-update-agenda-files)))

;; ============================================================
;; CLOCK
;; ============================================================
;; Clocking is opt-in per heading: nothing is measured until `C-c C-x C-i'
;; is pressed on a task, so this cannot leak into unrelated Emacs use.
;; What follows only decides what happens to time that was clocked but not
;; worked.
;;
;; Persistence matters here because a writing session outlives an Emacs
;; session, and because a clock left running through a crash can be
;; resolved on the next start using the Org file's modification time as
;; the end of the work.  This needs `org-clock-persist-file' to name a
;; real file; 204-denote.el used to set it to nil, which would make
;; `org-clock-persistence-insinuate' fail on the first save.

(with-eval-after-load 'org-clock
  (setq org-clock-persist 'history)
  (setq org-clock-history-length 20)
  (setq org-clock-out-remove-zero-time-clocks t)
  (setq org-clock-report-include-clocking-task t)
  ;; Round manual corrections to five-minute steps, so that S-<up> on a
  ;; timestamp inside a CLOCK line moves by a useful amount.  Correcting
  ;; by hand is the fallback whenever idle detection is not trustworthy.
  (setq org-time-stamp-rounding-minutes '(0 5))
  (org-clock-persistence-insinuate))

(defvar org-clock-idle-time)
(defvar org-clock-auto-clockout-timer)

(defun my/writing--apply-clock-options ()
  "Hand the idle and auto clock-out options to Org, now or once it loads.
Org's auto clock-out reads `org-clock-auto-clockout-timer' at every
clock-in and does nothing when it is nil, so switching it off needs no
hook removed."
  (with-eval-after-load 'org-clock
    (setq org-clock-idle-time my/writing-clock-idle-minutes)
    (setq org-clock-auto-clockout-timer my/writing-clock-auto-clockout-seconds)
    (when my/writing-clock-auto-clockout-seconds
      (org-clock-auto-clockout-insinuate))))

(my/writing--apply-clock-options)

;; Idle time under Wayland.  Org knows how to ask macOS and X11 how long
;; the user has been idle; under Wayland it can only ask Emacs, so time
;; spent reading elsewhere with an Emacs frame focused counts as work.
;; Mutter answers the same question over D-Bus.  UNVERIFIED -- see the
;; docstring of `my/writing-use-mutter-idle' for the check to run first.
(defun my/writing--mutter-idle-seconds ()
  "Return session idle time in seconds according to GNOME Mutter."
  (require 'dbus)
  (/ (float (dbus-call-method
             :session "org.gnome.Mutter.IdleMonitor"
             "/org/gnome/Mutter/IdleMonitor/Core"
             "org.gnome.Mutter.IdleMonitor" "GetIdletime"))
     1000.0))

(defun my/writing--user-idle-seconds (&rest _)
  "Idle seconds from Mutter, falling back to Emacs' own idle time."
  (or (ignore-errors (my/writing--mutter-idle-seconds))
      (org-emacs-idle-seconds)))

(defun my/writing--apply-idle-source ()
  "Take idle time from Mutter or from Org, as `my/writing-use-mutter-idle' says."
  (with-eval-after-load 'org-clock
    (if my/writing-use-mutter-idle
        (advice-add 'org-user-idle-seconds :override #'my/writing--user-idle-seconds)
      (advice-remove 'org-user-idle-seconds #'my/writing--user-idle-seconds))))

(my/writing--apply-idle-source)

;; ============================================================
;; MENU
;; ============================================================

(transient-define-prefix my/writing-projects-menu ()
  "Writing projects."
  [["Project"
    ("n" "New project"        my/writing-project-new)
    ("o" "Open hub"           my/writing-project-open)
    ("d" "Description"        my/writing-project-description)
    ("D" "Directory (dired)"  my/writing-project-dired)]
   ["Materials"
    ("f" "New note in project" my/writing-project-new-note)
    ("a" "Add this note"      my/writing-project-add-note)
    ("m" "Refresh mentions"   my/writing-project-refresh-mentions)
    ("t" "Refresh titles"     my/writing-project-refresh-titles)
    ("R" "Rebuild from scan"  my/writing-project-rebuild-materials)]
   ["Progress & time"
    ("p" "Progress"           my/writing-project-progress)
    ("i" "Clock in"           org-clock-in)
    ("c" "Clock out"          org-clock-out)
    ("z" "Cancel clock"       org-clock-cancel)
    ("g" "Goto clock"         org-clock-goto)]
   ["Agenda"
    ("A" "Agenda"             org-agenda)
    ("U" "Update agenda files" my/writing-projects-update-agenda-files)]
   [("q" "Quit" transient-quit-one)]])

(with-eval-after-load '212-transient
  (my/transient-append 'my/notes-menu "x"
                       '("p" "Writing projects →" my/writing-projects-menu)))

(provide '428-writing-projects)
;;; 428-writing-projects.el ends here
