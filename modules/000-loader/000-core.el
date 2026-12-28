;;; 000-core.el --- Package system and core variables -*- lexical-binding: t; -*-

;; MyPKS-Requires:
;; MyPKS-Optional: no
;; MyPKS-Writes: var/backups/, var/autosaves/, var/notes-root.eld, .gitignore of the settings folder
;; Docs: ~/.emacs.d/function_helper.org::#settings

;;; Commentary:
;; Core configuration: package management and essential variables
;; This file MUST be loaded first!

;;; Code:

;; ============================================================
;; PACKAGE MANAGEMENT: use-package + MELPA
;; ============================================================

(require 'package)

;; Add MELPA repository
(add-to-list 'package-archives '("melpa" . "https://melpa.org/packages/") t)

;; Initialize package system
(package-initialize)

;; Built-in packages upgraded from the archives when a package needs a
;; newer one.  By default package.el (Emacs 29 and later) neither
;; installs nor upgrades a package Emacs ships, also when a dependency
;; asks for more: Magit 4.x needs transient 0.13, Emacs 30 ships an
;; older one, and with no transient in the package folder Magit loaded
;; on the built-in one and its commit menu stopped with
;; "void-function transient--set-layout" (2026-10-25, the owner's
;; machine).  The setting Magit's own warning prescribes
;; (`magit--display-core-upgrade-instructions' in magit-section.el).
;; Set before the first installation below.  Not used by `C-c n ! U'
;; (149-packages.el), which upgrades only what is in the package folder.
(setq package-install-upgrade-built-in t)

;; A fresh list of packages before the first installation of a session.
;; package.el installs from the list it keeps on disk, which can be
;; weeks old; MELPA deletes a build once a newer one exists, so a
;; package the old list names fails with "Not found" (asked 2026-10-19:
;; no-littering, https://melpa.org/packages/no-littering-<old>.tar).
;; use-package refreshes only when a package is not on the list at all.
;; The usual remedy, from the Emacs wiki and use-package's own issues:
;; refresh once, before the first `package-install', then step aside.
(defun my/package--refresh-before-first-install (&rest _)
  "Refresh the package list once, before the first installation."
  (advice-remove 'package-install #'my/package--refresh-before-first-install)
  (package-refresh-contents))

(advice-add 'package-install :before #'my/package--refresh-before-first-install)

;; Install use-package if not present
(unless (package-installed-p 'use-package)
  (package-refresh-contents)
  (package-install 'use-package))

;; Load use-package
(require 'use-package)
(setq use-package-always-ensure t)  ; Auto-install packages

(require 'cl-lib)
(require 'seq)
(require 'subr-x)

;; ============================================================
;; THE SETTINGS FOLDER, AND THE SETTINGS OF THIS MACHINE
;; ============================================================
;; The settings live outside this repository, in a folder of their own,
;; so that the code holds nothing personal and can be public:
;;
;;   <settings folder>/hosts/<host>/custom.el    what Customize saves
;;   <settings folder>/hosts/<host>/ui-state.el  choices made with keys:
;;                                               theme, font size
;;
;; The settings folder is ~/.config/mypks/ by default -- the usual place
;; for a program's settings on Linux -- and is itself a setting,
;; `my/settings-folder' (C-c n , ,).  It cannot be stored in custom.el,
;; which lives inside it, so it is kept in `my/local-file' in this
;; repository's folder, a file of this installation and not in git.  Put
;; it inside the notes repository (~/notes/.mypks/) and the automatic
;; commits back the settings up with the notes; or make it a git
;; repository of its own, and 207-git.el commits it too.
;;
;; <host> is the machine's short host name, so after a reinstall the
;; same machine finds its settings again, and two machines never write
;; into each other's file.  A value wanted on both is saved on both.
;;
;; First match wins:
;;   settings folder  env MYPKS_DIR, `my/local-file' :directory, ~/.config/mypks/
;;   host             env MYPKS_HOST, `my/local-file' :host, the host name
;;
;; A host name that is not one plain folder name is refused and
;; reported (`my/host--valid-name-p'); a `my/local-file' that cannot be
;; read is reported, not taken for an empty one (`my/local--damaged').
;;
;; FIRST START WITH A FOLDER.  When this machine has no settings there
;; yet, they are copied, in this order of preference, from: the previous
;; settings folder (after a change of `my/settings-folder'); the folder
;; hosts/ in this repository (where they were in October 2026); the old
;; shared custom.el and ui-state.el here.  Otherwise, when other
;; machines have settings, the user chooses: copy one, or start with the
;; defaults.  Nothing is deleted anywhere.  The outcome is reported once
;; 000-core.el can show reports.
;;
;; Loaded here, at the top of the core, rather than in init.el: the
;; settings must be read before any option is defined below.

(defconst my/settings-default-folder "~/.config/mypks/"
  "Settings folder used when nothing else names one.")

(defconst my/local-file (locate-user-emacs-file "mypks-local.eld")
  "Choices of this installation that cannot live in the settings folder.
A plist: :directory (the settings folder), :previous (the one before a
change, until its settings are copied), :host (another machine's
settings to use).  Not in git.")

(defvar my/host--reports nil
  "Reports about the settings folder, shown once reports can be shown.
Each is (KIND TITLE LINES).")

;; A DAMAGED mypks-local.eld (cut short by a crash, a bad hand edit)
;; must not pass for an empty one: an empty one means "defaults", and
;; the default settings folder may hold another set of settings.  The
;; defaults still apply for this session -- Emacs has to start -- but the
;; damage is reported, and nothing writes over the file until it reads
;; again, so the value it held can still be recovered by hand.

(defvar my/local--damaged nil
  "The read error of `my/local-file', or nil when it read cleanly.")

(defun my/local--read ()
  "Return the plist in `my/local-file', or nil.
A file that exists but cannot be read as a plist sets `my/local--damaged'
and also returns nil; see the commentary above."
  (when (file-readable-p my/local-file)
    (condition-case err
        (with-temp-buffer
          (insert-file-contents my/local-file)
          (let ((data (read (current-buffer))))
            (unless (listp data)
              (error "Not a list: %S" data))
            (setq my/local--damaged nil)
            data))
      (error
       (setq my/local--damaged (error-message-string err))
       nil))))

(defun my/local--put (key value)
  "Store VALUE under KEY in `my/local-file'; nil removes KEY.
Refused while the file cannot be read: writing would replace what it
still holds."
  (let ((data (my/local--read)))
    (when my/local--damaged
      (user-error "%s cannot be read (%s); fix or delete it first"
                  (abbreviate-file-name my/local-file) my/local--damaged))
    (setq data (if value
                   (plist-put data key value)
                 (cl-loop for (k v) on data by #'cddr
                          unless (eq k key) append (list k v))))
    (with-temp-file my/local-file
      (insert ";; Written by 000-core.el: choices of this installation, not in git.\n")
      (prin1 data (current-buffer))
      (insert "\n"))))

(defun my/local--env (name)
  "Return the environment variable NAME, or nil when unset or empty."
  (let ((value (getenv name)))
    (and value (not (string-empty-p value)) value)))

(defconst my/settings-directory
  (file-name-as-directory
   (expand-file-name (or (my/local--env "MYPKS_DIR")
                         (plist-get (my/local--read) :directory)
                         my/settings-default-folder)))
  "The settings folder this Emacs uses.  See the commentary above.")

(defconst my/hosts-directory (expand-file-name "hosts/" my/settings-directory)
  "Folder holding one folder of settings per machine.")

(defun my/host--system-name ()
  "Return this machine's short host name, lower case."
  (downcase (car (split-string (system-name) "\\."))))

(defun my/host--read-choice ()
  "Return the host named in `my/local-file', or in the older file `host'."
  (or (plist-get (my/local--read) :host)
      (let ((old (locate-user-emacs-file "host")))
        (when (file-readable-p old)
          (with-temp-buffer
            (insert-file-contents old)
            (let ((name (string-trim (buffer-string))))
              (unless (string-empty-p name) name)))))))

;; A HOST NAME BECOMES A PATH: hosts/<host>/.  Taken as it is, MYPKS_HOST
;; or :host set to "../x", "/etc" or "~x" would point outside the
;; settings folder, and this Emacs would read and save a custom.el
;; there.  Only one plain folder name is accepted; anything else is
;; reported and the machine's own name used instead.

(defun my/host--valid-name-p (name)
  "Non-nil when NAME can be a folder in `my/hosts-directory'.
One plain folder name: not empty, not \".\" or \"..\", no slash or
backslash, no control character, not starting with \"~\" (which
`expand-file-name' reads as a home folder)."
  (and (stringp name)
       (not (member name '("" "." "..")))
       (not (string-prefix-p "~" name))
       (not (string-match-p "[/\\\\[:cntrl:]]" name))))

(defun my/host--checked (name source)
  "Return NAME when it is a valid host name, else nil.
A rejected NAME is reported, naming SOURCE, where it came from."
  (cond
   ((null name) nil)
   ((my/host--valid-name-p name) name)
   (t (push (list 'refused (format "Host name %S not used" name)
                  (list (format "It comes from %s." source)
                        "A host name must be one plain folder name: no / or \\, not . or ..,"
                        "not starting with ~ -- otherwise it would point outside hosts/."
                        (format "This Emacs uses the machine's own name, %s, instead."
                                (my/host--system-name))))
            my/host--reports)
      nil)))

(defconst my/host-name
  (or (my/host--checked (my/local--env "MYPKS_HOST") "the environment variable MYPKS_HOST")
      (my/host--checked (my/host--read-choice)
                        (format ":host in %s" (abbreviate-file-name my/local-file)))
      (let ((own (my/host--system-name)))
        (if (my/host--valid-name-p own) own "default")))
  "Name of the folder in `my/hosts-directory' this Emacs uses.")

(defconst my/host-directory
  (file-name-as-directory (expand-file-name my/host-name my/hosts-directory))
  "This Emacs's settings: <settings folder>/hosts/<host>/.")

(when my/local--damaged
  (push (list 'failed (format "%s cannot be read" (abbreviate-file-name my/local-file))
              (list my/local--damaged
                    ""
                    "This session uses the defaults: the settings folder from MYPKS_DIR or"
                    (format "%s, and the machine's own name.  Nothing writes over the file"
                            my/settings-default-folder)
                    "until it reads again, so what it holds can still be put right by hand:"
                    "a plist such as (:directory \"~/notes/.mypks/\" :host \"laptop\")."
                    "Deleting it returns to the defaults for good."))
        my/host--reports))

(defconst my/host--custom-header
  ";;; custom.el --- Settings of this machine, saved by Customize -*- lexical-binding: t; -*-

;; Written by Customize (C-c n , ,).  One file per machine, in
;; <settings folder>/hosts/<host>/; see \"The settings folder\" in
;; function_helper.org.
"
  "Start of a new, empty settings file.")

;; MODULES A NEW MACHINE STARTS WITHOUT.  A module whose header says
;; `;; MyPKS-Default: off' -- one that needs an account, another program
;; or a habit of its own (Readwise, Zotero, the Obsidian import, the
;; blog) -- is turned off in the settings file a new machine starts with,
;; and turned on with C-c n , m like any other.  Only a new settings file
;; gets the list: a machine with settings keeps what it has, and settings
;; copied from another machine bring that machine's choice.  The headers
;; are read here, before the loader is defined, with the same pattern
;; lisp-mnt uses.  Asked 2026-10-20, for a first-time user.

(defun my/host--new-machine-modules-off ()
  "Return the names of the modules whose header says MyPKS-Default: off."
  (let ((dir (expand-file-name "modules/" user-emacs-directory))
        found)
    (when (file-directory-p dir)
      ;; Recursively: the modules are in a folder per group.
      (dolist (file (directory-files-recursively dir "\\`[0-9][0-9][0-9]?[a-z]?-.*\\.el\\'"))
        (with-temp-buffer
          (insert-file-contents file nil 0 4000)
          (when (re-search-forward "^;+[ \t]*MyPKS-Default[ \t]*:[ \t]*off[ \t]*$" nil t)
            (push (file-name-base file) found)))))
    (sort found #'string<)))

(defun my/host--write-new-settings (custom)
  "Write a new settings file CUSTOM; return report lines about it.
The file holds the header and the modules a new machine starts without."
  (let ((off (my/host--new-machine-modules-off)))
    (with-temp-file custom
      (insert my/host--custom-header)
      (when off
        (insert "\n(custom-set-variables\n '(my/modules-off '"
                (prin1-to-string off) "))\n")))
    (when off
      (list (format "Turned off, as on every new machine: %s."
                    (string-join off ", "))
            "C-c n , m turns any of them on."))))

(defun my/host--other-hosts ()
  "Return the names of other machines that have a settings file."
  (when (file-directory-p my/hosts-directory)
    (seq-filter (lambda (name)
                  (and (not (equal name my/host-name))
                       (file-readable-p
                        (expand-file-name "custom.el"
                                          (expand-file-name name my/hosts-directory)))))
                (directory-files my/hosts-directory nil
                                 directory-files-no-dot-files-regexp t))))

(defun my/host--copy-hosts-from (old-hosts)
  "Copy every machine's folder in OLD-HOSTS that the settings folder lacks."
  (make-directory my/hosts-directory t)
  (dolist (name (directory-files old-hosts nil directory-files-no-dot-files-regexp t))
    (let ((from (expand-file-name name old-hosts))
          (to (expand-file-name name my/hosts-directory)))
      (when (and (file-directory-p from) (not (file-exists-p to)))
        (copy-directory from to t t t)))))

(defun my/host--backup-note ()
  "Return report lines on how the settings folder is backed up."
  (if (locate-dominating-file my/settings-directory ".git")
      (list "It is inside a git repository, so it is committed with it.")
    (list "It is in no git repository: nothing backs it up yet.  Either set"
          "\"Folder of these settings\" (C-c n , ,) to a folder in the notes"
          "repository, e.g. ~/notes/.mypks/, or run git init in it -- then the"
          "automatic commits include it.")))

(defun my/host--prepare ()
  "Make sure this machine's settings exist in the settings folder.  See above."
  (let* ((custom (expand-file-name "custom.el" my/host-directory))
         (state (expand-file-name "ui-state.el" my/host-directory))
         (local (my/local--read))
         (previous (plist-get local :previous))
         (previous-hosts (and previous (expand-file-name "hosts/" previous)))
         (repo-hosts (locate-user-emacs-file "hosts/"))
         (legacy-custom (locate-user-emacs-file "custom.el"))
         (legacy-state (locate-user-emacs-file "ui-state.el"))
         (short (abbreviate-file-name my/settings-directory))
         (from nil))
    (unless (file-exists-p custom)
      (cond
       ;; After a change of the settings folder: bring the settings along.
       ((and previous-hosts (file-directory-p previous-hosts)
             (not (equal (file-name-as-directory (expand-file-name previous))
                         my/settings-directory)))
        (my/host--copy-hosts-from previous-hosts)
        (setq from (abbreviate-file-name previous-hosts)))
       ;; From hosts/ in this repository, where they were first.
       ((file-directory-p repo-hosts)
        (my/host--copy-hosts-from repo-hosts)
        (setq from (abbreviate-file-name repo-hosts)))))
    (make-directory my/host-directory t)
    (cond
     ((file-exists-p custom)
      (when from
        (push (list 'done (format "Settings now in %s" short)
                    (append
                     (list (format "Copied from %s, which is no longer read and stays as it is." from))
                     (when (equal from (abbreviate-file-name repo-hosts))
                       (list "In ~/.emacs.d: git rm -r hosts custom.el ui-state.el, then commit,"
                             "once every machine has started once."))
                     (list "")
                     (my/host--backup-note)))
              my/host--reports)))
     ;; The move from the shared files, once per machine.
     ((file-readable-p legacy-custom)
      (copy-file legacy-custom custom)
      (push (list 'done (format "Settings of %s now in %s" my/host-name short)
                  (append
                   (list (format "Copied from %s, which is no longer read."
                                 (abbreviate-file-name legacy-custom))
                         "Customize saves to the new place from now on."
                         "")
                   (my/host--backup-note)))
            my/host--reports))
     ;; A new machine, other machines known: ask.
     ((and (my/host--other-hosts) (not noninteractive))
      (let* ((others (my/host--other-hosts))
             (defaults "start with the defaults")
             (answer (completing-read
                      (format "No settings for this machine (%s) yet.  Copy from: "
                              my/host-name)
                      (append (mapcar (lambda (h) (concat "copy from " h)) others)
                              (list defaults))
                      nil t nil nil defaults)))
        (if (string-prefix-p "copy from " answer)
            (let ((other (substring answer (length "copy from "))))
              (copy-file (expand-file-name "custom.el"
                                           (expand-file-name other my/hosts-directory))
                         custom)
              (push (list 'done (format "Settings of %s copied to %s" other my/host-name)
                          (list (format "%s now starts from %s's settings; from here on"
                                        (abbreviate-file-name my/host-directory) other)
                                "each machine changes only its own file."))
                    my/host--reports))
          (let ((off (my/host--write-new-settings custom)))
            (push (list 'done (format "%s starts with the default settings" my/host-name)
                        (append
                         (list (format "Settings saved in C-c n , , go to %scustom.el."
                                       (abbreviate-file-name my/host-directory)))
                         (when off (cons "" off))))
                  my/host--reports)))))
     ;; A first machine, or no one to ask.
     (t
      (let ((off (my/host--write-new-settings custom)))
        (push (list 'done (format "%s starts with the default settings" my/host-name)
                    (append
                     (list (format "Settings saved in C-c n , , go to %scustom.el."
                                   (abbreviate-file-name my/host-directory)))
                     (when off (cons "" off))
                     (list "")
                     (my/host--backup-note)))
              my/host--reports))))
    (when (and (not (file-exists-p state)) (file-readable-p legacy-state))
      (copy-file legacy-state state))
    (when previous
      (my/local--put :previous nil))
    (setq my/host--reports (nreverse my/host--reports))))

;; ============================================================
;; FILES EMACS WRITES WHILE IT WORKS: OUT OF ~/.emacs.d
;; ============================================================
;; Emacs and its packages keep state between sessions: recently opened
;; files, the place in each file, minibuffer history, the session
;; (desktop), undo history, Org's id locations and clock, the learning
;; data of org-drill, connection histories.  By default each picks its
;; own file in ~/.emacs.d, next to the code, and only .gitignore kept
;; them out of the repository.  They are personal and belong to one
;; machine, so they go into the settings folder instead:
;;
;;   <settings folder>/hosts/<host>/var/   state of this machine
;;   <settings folder>/etc/                configuration written by
;;                                         packages, shared by all
;;                                         machines (menu levels, abbrevs)
;;
;; no-littering (github.com/emacscollective/no-littering, MELPA) knows
;; the variables of several hundred packages and points each at one of
;; these two folders; it has to load before those packages do, so here,
;; before custom.el.  `my/var-file' and `my/etc-file' are for files this
;; configuration names itself.
;;
;; MOVING THE OLD FILES.  no-littering does not move existing files, so
;; at every start `my/var--move-old-files' looks for the old ones in
;; ~/.emacs.d (and ~/.emacs.keyfreq) and moves each whose new place is
;; still free.  When both exist -- an older version of this
;; configuration ran in between -- the old one stays and is reported, at
;; every start until one of them is removed by hand.
;;
;; GIT.  var/ changes all the time and holds what was typed (undo
;; history), so the settings folder's .gitignore leaves it out
;; (`my/var--ignore-in-git'); etc/ is committed with the settings.
;;
;; Without no-littering (not installed yet and no network at the first
;; start) the packages keep their old files; the ones named here with
;; `my/var-file' move anyway.

(defconst my/var-directory (expand-file-name "var/" my/host-directory)
  "State of this machine: <settings folder>/hosts/<host>/var/.")

(defconst my/etc-directory (expand-file-name "etc/" my/settings-directory)
  "Configuration written by packages, for every machine: <settings folder>/etc/.")

(defun my/var-file (name)
  "Return NAME expanded in `my/var-directory', state of this machine."
  (expand-file-name name my/var-directory))

(defun my/etc-file (name)
  "Return NAME expanded in `my/etc-directory', shared by all machines."
  (expand-file-name name my/etc-directory))

(defvar no-littering-etc-directory)
(defvar no-littering-var-directory)

(defvar my/var--no-littering-problems nil
  "What use-package said when no-littering did not load, for the report.")

(defun my/var--load-no-littering ()
  "Load no-littering with its folders in the settings folder.
Returns non-nil when it loaded; a failure is a warning, not a stop.
use-package reports a failure as a warning only, so its warnings about
no-littering are also kept in `my/var--no-littering-problems', for the
start-up report to say why."
  (setq no-littering-etc-directory my/etc-directory
        no-littering-var-directory my/var-directory)
  (let ((keep (lambda (_type message &rest _)
                (when (and (stringp message) (string-match-p "no-littering" message))
                  (push message my/var--no-littering-problems)))))
    (advice-add 'display-warning :before keep)
    (unwind-protect
        (use-package no-littering :demand t)
      (advice-remove 'display-warning keep)))
  (setq my/var--no-littering-problems (nreverse my/var--no-littering-problems))
  (featurep 'no-littering))

(defconst my/var--old-files
  '(;; Package files: the new place is the variable no-littering sets.
    ("recentf"               . recentf-save-file)
    ;; 101-ui.el names save-place's file itself, so it moves with or
    ;; without no-littering: listed with the packages until 2026-10-19s,
    ;; it stayed while 101-ui.el already wrote the new one.  Before
    ;; "places", Emacs's own name, so that the file in use is the one
    ;; moved.
    ("saveplace"             . "save-place.el")
    ("places"                . save-place-file)
    ("bookmarks"             . bookmark-default-file)
    ("history"               . savehist-file)
    (".org-id-locations"     . org-id-locations-file)
    ("org-clock-save.el"     . org-clock-persist-file)
    ("transient/history.el"  . transient-history-file)
    ("transient/levels.el"   . transient-levels-file)
    ("transient/values.el"   . transient-values-file)
    ("persist/"              . persist--directory-location)
    ("tramp"                 . tramp-persistency-file-name)
    ("url/"                  . url-configuration-directory)
    ("eshell/"               . eshell-directory-name)
    ("network-security.data" . nsm-settings-file)
    ("ielm-history.eld"      . ielm-history-file-name)
    ("nov-places"            . nov-save-place-file)
    ("request/"              . request-storage-directory)
    ("abbrev_defs"           . abbrev-file-name)
    ("projects"              . project-list-file)
    ("auto-save-list/"       . auto-save-list-file-prefix)
    ("~/.emacs.keyfreq"      . keyfreq-file)
    ;; Files this configuration names itself: the new place is a name
    ;; in var/, the same one no-littering would give where it has one.
    ("desktop/"              . "desktop/")
    ("undo-fu-session/"      . "undo-fu-session/")
    ("backups/"              . "backups/")
    ("autosaves/"            . "autosaves/")
    ("notes-root.eld"        . "notes-root.eld")
    ("keys"                  . "keys"))          ; 114-typing-analytics.el
  "Old file in ~/.emacs.d (or ~/) and where it goes.
A variable set by no-littering, or a name in `my/var-directory'.  A
name ending in / is a folder.  Where both are left -- \"places\" is
Emacs's own name for save-place's file, \"saveplace\" the one 101-ui.el
used until 2026-10 -- the report offers to move the old ones to the
trash.")

(defun my/var--empty-directory-p (dir)
  "Non-nil when DIR is a directory with nothing in it."
  (and (file-directory-p dir)
       (null (directory-files dir nil directory-files-no-dot-files-regexp t))))

(defun my/var--move-old-files ()
  "Move the files `my/var--old-files' names to their new places.
Returns (MOVED BOTH FAILED): MOVED and FAILED lists of strings for the
report, BOTH a list of (LINE . OLD-FILE)."
  (let ((with-packages (featurep 'no-littering))
        moved both failed)
    (pcase-dolist (`(,old . ,target) my/var--old-files)
      (let* ((folder (string-suffix-p "/" old))
             (from (directory-file-name (expand-file-name old user-emacs-directory)))
             (to (cond ((stringp target) (my/var-file target))
                       ((and with-packages (boundp target)) (symbol-value target))))
             (to (and to (directory-file-name (expand-file-name to)))))
        (when (and to (file-exists-p from) (not (equal from to)))
          (let ((line (format "%s  ->  %s" (abbreviate-file-name from)
                              (abbreviate-file-name to))))
            ;; A folder Emacs already made, still empty, counts as free.
            (when (and folder (my/var--empty-directory-p to))
              (delete-directory to))
            (if (file-exists-p to)
                (push (cons line from) both)
              (condition-case err
                  (progn
                    (make-directory (file-name-directory to) t)
                    (rename-file from to)
                    (push line moved))
                (error (push (format "%s: %s" line (error-message-string err))
                             failed))))))))
    (list (nreverse moved) (nreverse both) (nreverse failed))))

(defconst my/var--gitignore-line "/hosts/*/var/"
  "The line of the settings folder's .gitignore that leaves var/ out.")

(defun my/var--ignore-in-git ()
  "Add `my/var--gitignore-line' to the settings folder's .gitignore.
Returns non-nil when the line was added now."
  (let ((file (expand-file-name ".gitignore" my/settings-directory)))
    (unless (and (file-readable-p file)
                 (with-temp-buffer
                   (insert-file-contents file)
                   (re-search-forward
                    (concat "^" (regexp-quote my/var--gitignore-line) "[ \t]*$") nil t)))
      (make-directory my/settings-directory t)
      (with-temp-buffer
        (when (file-readable-p file)
          (insert-file-contents file)
          (goto-char (point-max))
          (unless (bolp) (insert "\n")))
        (insert "# State of each machine (recent files, history, undo, sessions):\n"
                "# per machine, changing all the time, and personal.  000-core.el.\n"
                my/var--gitignore-line "\n")
        (write-region (point-min) (point-max) file nil 'silent))
      t)))

(defun my/var--not-loaded-lines ()
  "Report lines on why no-littering did not load, and what to do."
  (append
   (or my/var--no-littering-problems
       (list "use-package gave no reason; *Warnings* may hold one."))
   (list ""
         "M-x package-install RET no-littering (it fetches a fresh list of"
         "packages first), or restart with a network; the files of packages"
         "move at the next start.")))

(defun my/var--trash-old (files)
  "Move FILES, old files left by `my/var--move-old-files', to the trash."
  (let ((delete-by-moving-to-trash t)
        trashed failed)
    (dolist (file files)
      (condition-case err
          (progn (move-file-to-trash file)
                 (push (abbreviate-file-name file) trashed))
        (error (push (format "%s: %s" (abbreviate-file-name file)
                             (error-message-string err))
                     failed))))
    (my/notes-report (if failed 'failed 'done)
                     (if failed "Some old files could not be moved to the trash"
                       "Old files moved to the trash")
                     (append (nreverse trashed) (when failed (cons "" (nreverse failed)))))))

(defun my/var--setup ()
  "Load no-littering, move the old files, keep var/ out of git; report."
  ;; Made here, not only by no-littering: without it (not installed, no
  ;; network) the files named with `my/var-file' still go there, and the
  ;; first write of one -- the notes root, at the first start -- failed.
  (ignore-errors (make-directory my/var-directory t))
  (let* ((loaded (condition-case err
                     (my/var--load-no-littering)
                   (error (display-warning 'no-littering (error-message-string err))
                          nil)))
         (result (my/var--move-old-files))
         (moved (nth 0 result))
         (both (nth 1 result))
         (failed (nth 2 result))
         (ignored (condition-case nil (my/var--ignore-in-git) (error nil)))
         reports)
    (when (or moved ignored)
      (push (list 'done (format "Files Emacs writes are now in %s"
                                (abbreviate-file-name my/var-directory))
                  (append
                   (when moved (cons "Moved from their old places:" moved))
                   (when ignored
                     (list "" (format "%s/.gitignore leaves var/ out of git."
                                      (abbreviate-file-name
                                       (directory-file-name my/settings-directory)))))))
            reports))
    ;; At every start until it loads: the files of packages stay in
    ;; ~/.emacs.d meanwhile, which is what this section is for.
    (unless loaded
      (push (list 'failed "no-littering did not load: packages still use their old files"
                  (my/var--not-loaded-lines))
            reports))
    (when both
      (push (list 'failed "Old files left where they were: the new ones exist too"
                  (append (mapcar #'car both)
                          (list ""
                                "The file on the right is the one in use.  The one on the left is"
                                "older: written before the move, by an older version of this"
                                "configuration, or before no-littering loaded."
                                ""
                                "t moves the old ones to the trash (they can be taken back from"
                                "there); k keeps them, and this report comes back at the next start."))
                  '((?t "trash the old ones" "Move the files on the left to the trash")
                    (?k "keep" "Leave them; ask again at the next start"))
                  (lambda (answer)
                    (when (eq answer ?t)
                      (my/var--trash-old (mapcar #'cdr both)))))
            reports))
    (when failed
      (push (list 'failed "Old files that could not be moved"
                  (append failed (list "" "They stay in use by nothing; move them by hand.")))
            reports))
    (setq my/host--reports (append my/host--reports (nreverse reports)))))

(defun my/host--load-settings ()
  "Prepare and load this machine's settings file; never stop start-up."
  (condition-case err
      (my/host--prepare)
    (error (push (list 'failed "Preparing this machine's settings failed"
                       (list (error-message-string err)
                             "Emacs starts with the defaults; nothing was removed."))
                 my/host--reports)))
  ;; Before custom.el: no-littering sets file names with setq, and a
  ;; value saved in Customize has to win over it.
  (my/var--setup)
  (setq custom-file (expand-file-name "custom.el" my/host-directory))
  (when (file-exists-p custom-file)
    (condition-case err
        (load custom-file nil t)
      (error (push (list 'failed (format "Reading %s failed" (abbreviate-file-name custom-file))
                         (list (error-message-string err)
                               "Settings saved there are not applied this session."
                               "M-x check-parens in that file finds an unbalanced parenthesis."))
                   my/host--reports)))))

(my/host--load-settings)

(defun my/host--show-reports ()
  "Show the reports collected while preparing this machine's settings.
A report is (KIND TITLE LINES [CHOICES [THEN]]): the first four go to
`my/notes-report', THEN is called with the key answered."
  (dolist (report my/host--reports)
    (let ((answer (apply #'my/notes-report (seq-take report 4)))
          (then (nth 4 report)))
      (when (and then answer)
        (funcall then answer))))
  (setq my/host--reports nil))

;; Committed with the other repositories when the settings folder is a
;; repository of its own; inside the notes repository it is committed
;; with the notes, and 207-git.el skips a folder that is no repository.
(defun my/settings--repository-directories ()
  "Return the settings folder, for 207-git.el's automatic commits."
  (list my/settings-directory))

(with-eval-after-load '207-git
  (add-hook 'my/auto-commit-repository-sources
            #'my/settings--repository-directories t)
  ;; And made one at start-up when it is not, unless it is inside the
  ;; notes repository (207-git.el, A LOCAL REPOSITORY, ALWAYS).
  (add-hook 'my/auto-commit-local-sources
            #'my/settings--repository-directories t)
  (add-hook 'my/auto-commit-role-functions #'my/settings--repository-role t))

(defun my/settings--repository-role (dir)
  "Say what DIR is for when it is the settings folder."
  (when (equal dir (file-name-as-directory (expand-file-name my/settings-directory)))
    "Settings of every machine (hosts/), dictionaries"))

;; ============================================================
;; SETTINGS MENU: one Customize tree for the whole configuration
;; ============================================================
;; Customize arranges options in groups, as folders.  Every module's
;; group hangs under one of the area groups below, and those under
;; `mypks', so `my/settings' (C-c n ,) opens one tree holding every
;; option of this configuration -- instead of options scattered under
;; Emacs's own `convenience', `org' and `faces' among thousands of
;; package options.
;;
;; Named MyPKS rather than PKS: pks/ is already the name of a silo.
;;
;; A module names its parent area with `:group' in its own `defgroup'.
;; Without this file the area group is merely undefined: Customize
;; records the membership and shows nothing, and the module works as
;; before.  Groups carry no values, so moving an option between groups
;; never touches a saved setting.
;;
;; THE TREE, in order of importance rather than of the alphabet:
;;
;;   MyPKS
;;   1. Notes and silos        notes folder and silos first, then tasks
;;                             and habits, then each notes module
;;   2. Writing                capture, export, writing projects, pages
;;   3. Interface and appearance
;;   4. Tools                  git, Hugo sites
;;
;; An area holds sub-areas, so a new module joins the branch it belongs
;; to -- a group of its own with `:group' naming that branch -- without
;; renaming anything above it.  Customize sorts the members of a group
;; alphabetically by symbol name by default
;; (`custom-buffer-sort-alphabetically'), which would put Git before
;; Notes; inside this tree the order of definition is kept instead, see
;; `my/settings--keep-order'.  Everywhere else Customize behaves as set.

(defgroup mypks nil
  "Settings of the MyPKS Emacs configuration: notes, writing, sites."
  :tag "MyPKS"
  :group 'emacs)

(defgroup mypks-notes nil
  "Notes and silos: the notes folder, silos, tasks, search, review, imports."
  :tag "Notes and silos"
  :group 'mypks)

(defgroup mypks-silos nil
  "The notes folder and the silos in it: where notes are, and which collections."
  :tag "Notes folder and silos"
  :group 'mypks-notes)

(defgroup mypks-tasks nil
  "Tasks, the planner and habits."
  :tag "Tasks and habits"
  :group 'mypks-notes)

(defgroup mypks-writing nil
  "Writing: capture, export, writing projects, standard pages."
  :tag "Writing"
  :group 'mypks)

(defgroup mypks-interface nil
  "Interface: theme, fonts, appearance, session."
  :tag "Interface and appearance"
  :group 'mypks)

(defgroup mypks-tools nil
  "Tools: automatic git commits and Hugo sites."
  :tag "Tools"
  :group 'mypks)

(defgroup mypks-git nil
  "Automatic commits of the notes, planner and project repositories."
  :tag "Git"
  :group 'mypks-tools)

(defgroup mypks-publishing nil
  "Hugo sites built from notes and from repositories."
  :tag "Hugo sites"
  :group 'mypks-tools)

(defun my/settings--tree-groups ()
  "Return every group in the MyPKS tree, `mypks' included."
  (let ((todo (list 'mypks)) groups)
    (while todo
      (let ((group (pop todo)))
        (unless (memq group groups)
          (push group groups)
          (dolist (member (get group 'custom-group))
            (when (eq (nth 1 member) 'custom-group)
              (push (car member) todo))))))
    groups))

;; Declared special so that the `let' below binds the real option even
;; though cus-edit.el, which defines it, loads only with Customize.
(defvar custom-buffer-sort-alphabetically)

(defun my/settings--keep-order (fn &optional group &rest args)
  "Around `customize-group': keep the MyPKS tree in definition order.
FN is the original command, GROUP and ARGS its arguments.  For a group
of the tree, `custom-buffer-sort-alphabetically' is nil while the buffer
is built, and stays nil in that buffer, where Customize redraws a group
after a change.  Any other group is shown exactly as before."
  (let* ((symbol (if (stringp group) (intern-soft group) group))
         (ours (and symbol (memq symbol (my/settings--tree-groups)))))
    (if (not ours)
        (apply fn group args)
      ;; Loaded first, so that the binding below is not the one cus-edit
      ;; finds when its `defcustom' runs.
      (require 'cus-edit)
      ;; The DEFAULT value, not a `let': a subgroup is opened from a
      ;; Custom buffer of the tree, where the option is buffer-local, and
      ;; a `let' there would bind only that buffer's value while the new
      ;; buffer reads the global one.
      (cl-letf (((default-value 'custom-buffer-sort-alphabetically) nil))
        (prog1 (apply fn group args)
          (when (derived-mode-p 'Custom-mode)
            (setq-local custom-buffer-sort-alphabetically nil)))))))

(advice-add 'customize-group :around #'my/settings--keep-order)

(defun my/settings ()
  "Open the settings of this configuration in Customize.
Every option of every loaded module, arranged by area in order of
importance.  Values saved with \"Apply and Save\" go to `custom-file'."
  (interactive)
  (customize-group 'mypks))

;; THE SETTINGS FOLDER AND THIS MACHINE'S FILE, FROM THE MENU (C-c n ,)

(defun my/settings--folder-set (symbol value)
  "Customize setter of `my/settings-folder': remember VALUE for the next start.
Stored in `my/local-file', with the folder now in use as :previous so
that the next start copies the settings over.  While a file loads
\(custom.el), nothing happens: the folder in use is decided before
custom.el is read, and the value there is only what was shown."
  (set-default-toplevel-value symbol value)
  (when (my/settings--live-p)
    (let ((new (file-name-as-directory (expand-file-name value))))
      (unless (equal new my/settings-directory)
        (my/local--put :directory (abbreviate-file-name new))
        (my/local--put :previous (abbreviate-file-name my/settings-directory))
        (my/notes-report
         'done (format "From the next start the settings are read from %s"
                       (abbreviate-file-name new))
         (append
          (list (format "At that start this machine's settings are copied there from %s,"
                        (abbreviate-file-name my/settings-directory))
                "which stays as it is.")
          (when (my/local--env "MYPKS_DIR")
            (list "" (format "But MYPKS_DIR=%s is set, and wins over this setting."
                             (getenv "MYPKS_DIR"))))))))))

(defcustom my/settings-folder my/settings-default-folder
  "Folder holding the settings of every machine: hosts/<host>/custom.el.
~/.config/mypks/ by default.  Inside the notes repository (for example
~/notes/.mypks/) the settings are committed and pushed with the notes.

Takes effect at the next start, which copies this machine's settings to
the new folder; the old folder is left as it is.  Kept outside
custom.el (in `my/local-file'), since custom.el lives in this folder.
The environment variable MYPKS_DIR overrides it."
  :type 'directory
  :tag "Folder of these settings"
  :get (lambda (_symbol) (abbreviate-file-name my/settings-directory))
  :set #'my/settings--folder-set
  :initialize #'custom-initialize-default
  :group 'mypks)

(defun my/host-settings-open ()
  "Open this machine's settings file."
  (interactive)
  (find-file custom-file))

(defun my/host--read-other (prompt)
  "Ask with PROMPT for another machine that has settings; return its name."
  (let ((others (my/host--other-hosts)))
    (unless others
      (user-error "No other machine has settings in %s"
                  (abbreviate-file-name my/hosts-directory)))
    (completing-read prompt others nil t)))

(defun my/host-settings-copy-from (host)
  "Copy the settings file of HOST over this machine's, and apply it.
This machine's file is replaced -- after a question.  Values HOST does
not set keep their current value until Emacs restarts."
  (interactive (list (my/host--read-other "Copy the settings of: ")))
  (let ((from (expand-file-name "custom.el" (expand-file-name host my/hosts-directory))))
    (when (yes-or-no-p (format "Replace this machine's settings (%s) with %s's? "
                               my/host-name host))
      (copy-file from custom-file t)
      (load custom-file nil t)
      (my/notes-report 'done (format "Settings of %s copied to %s" host my/host-name)
                       (list (format "%s now holds %s's settings, applied."
                                     (abbreviate-file-name custom-file) host)
                             "Values set before but not in that file are back to their"
                             "defaults after a restart.")))))

;; ------------------------------------------------------------
;; Settings from another machine, by group
;; ------------------------------------------------------------
;; `my/host-settings-copy-from' takes a whole file.  Most of a file is
;; this machine's own business, though -- its fonts, its folders, its
;; modules -- and what is worth taking from another machine is a
;; group: the project server, the remote format.  These commands show
;; what differs, group by group, and take only the groups chosen.
;;
;; Read from the other machine's custom.el (or a file exported here),
;; never evaluated as a whole: only the `custom-set-variables' entries
;; of options this Emacs knows are taken, each value evaluated as
;; Customize would.  An option marked `mypks-per-machine' (a list of
;; what this machine leaves out, say) is never taken.  Secrets are not
;; in a settings file -- tokens come from auth-source -- so nothing
;; secret travels; what a module needs besides is said by its function
;; on `my/host-settings-imported-functions'.

(defvar my/host-settings-imported-functions nil
  "Functions run after settings were taken from another machine or a file.
Each gets the list of options taken and where from (a host name or a
file name).  441-project-server.el tests the connection to the server
when its settings came.")

(defun my/host--settings-entries (file)
  "Return ((OPTION . VALUE-FORM) ...) of the `custom-set-variables' in FILE.
Read, not evaluated; nil when FILE is missing.  An unreadable rest of
the file ends the reading where it starts."
  (when (file-readable-p file)
    (with-temp-buffer
      (insert-file-contents file)
      (goto-char (point-min))
      (let (entries)
        (condition-case nil
            (while t
              (let ((form (read (current-buffer))))
                (when (eq (car-safe form) 'custom-set-variables)
                  (dolist (arg (cdr form))
                    (let ((spec (and (eq (car-safe arg) 'quote) (cadr arg))))
                      (when (and (consp spec) (symbolp (car spec)))
                        (push (cons (car spec) (cadr spec)) entries)))))))
          ((end-of-file invalid-read-syntax) nil))
        (nreverse entries)))))

(defun my/settings--group-of (option)
  "Return the customization group OPTION belongs to, or nil."
  (let (found)
    (mapatoms (lambda (group)
                (when (and (not found) (assq option (get group 'custom-group)))
                  (setq found group))))
    found))

(defun my/settings--group-label (group)
  "Return the name GROUP is shown with in Customize."
  (if group
      (or (get group 'custom-tag) (custom-unlispify-tag-name group))
    "No group"))

(defun my/host--value-text (value)
  "Return VALUE printed, cut to one short line."
  (truncate-string-to-width
   (replace-regexp-in-string "\n" " " (prin1-to-string value)) 70 nil nil "..."))

(defun my/host--import-plan (entries)
  "Sort ENTRIES, ((OPTION . VALUE-FORM) ...), by what taking them would do.
Return a plist: :changes, ((LABEL OPTION VALUE) ...) for the options
that differ here, LABEL being the group's name; :same, how many are
equal already; :absent, options this Emacs does not know (their module
is off here); :kept, options kept per machine; :broken, options whose
value could not be evaluated."
  (let (changes absent kept broken (same 0))
    (dolist (entry entries)
      (let ((option (car entry)))
        (cond
         ((not (custom-variable-p option)) (push option absent))
         ((get option 'mypks-per-machine) (push option kept))
         (t
          (condition-case nil
              (let ((value (eval (cdr entry) t)))
                (if (equal value (default-value option))
                    (setq same (1+ same))
                  (push (list (my/settings--group-label (my/settings--group-of option))
                              option value)
                        changes)))
            (error (push option broken)))))))
    (list :changes (nreverse changes) :same same :absent (nreverse absent)
          :kept (nreverse kept) :broken (nreverse broken))))

(defun my/host--import-lines (changes)
  "Lines showing CHANGES group by group: option, here, there."
  (let (lines last)
    (dolist (change (sort (copy-sequence changes)
                          (lambda (a b) (string< (car a) (car b)))))
      (pcase-let ((`(,label ,option ,value) change))
        (unless (equal label last)
          (setq lines (append lines (list "" label)) last label))
        (setq lines (append lines
                            (list (format "  %s" option)
                                  (format "      here   %s" (my/host--value-text
                                                              (default-value option)))
                                  (format "      there  %s" (my/host--value-text value)))))))
    lines))

(defun my/host--import (entries source &optional interactive groups)
  "Take settings from ENTRIES, read from SOURCE, group by group.
INTERACTIVE: show what differs, ask which groups (all offered, none
chosen in advance) and ask again before taking them.  From Lisp, GROUPS
names the groups to take, by the names Customize shows.  Each option
taken is set and saved in this machine's settings file, then
`my/host-settings-imported-functions' run.  One report.  Returns the
options taken."
  (let* ((plan (my/host--import-plan entries))
         (changes (plist-get plan :changes))
         (labels (delete-dups (mapcar #'car changes)))
         (notes (append
                 (when (plist-get plan :absent)
                   (list "" "Not taken: their module is off on this machine:"
                         (concat "  " (mapconcat #'symbol-name (plist-get plan :absent) ", "))))
                 (when (plist-get plan :kept)
                   (list "" "Not taken: each machine keeps its own:"
                         (concat "  " (mapconcat #'symbol-name (plist-get plan :kept) ", "))))
                 (when (plist-get plan :broken)
                   (list "" "Not taken: the value there could not be read:"
                         (concat "  " (mapconcat #'symbol-name (plist-get plan :broken) ", "))))))
         chosen taken)
    (if (null changes)
        (progn
          (my/notes-report 'done (format "Settings of %s: nothing differs" source)
                           (cons (format "%d setting(s) of %s are the same here."
                                         (plist-get plan :same) source)
                                 notes))
          nil)
      (setq chosen
            (if interactive
                (let ((buffer (get-buffer-create "*MyPKS settings to take*"))
                      (window nil))
                  (with-current-buffer buffer
                    (let ((inhibit-read-only t))
                      (erase-buffer)
                      (insert (format "Settings of %s that differ here, by group:\n" source)
                              (string-join (my/host--import-lines changes) "\n")
                              "\n" (string-join notes "\n") "\n"))
                    (special-mode))
                  (unless noninteractive
                    (setq window (display-buffer buffer '((display-buffer-pop-up-window
                                                           display-buffer-use-some-window)))))
                  (unwind-protect
                      (let ((picked (completing-read-multiple
                                     "Groups to take (comma between them; empty: none): "
                                     labels nil t)))
                        (and picked
                             (y-or-n-p (format "Take %d setting(s) of %s from %s? "
                                               (seq-count (lambda (c) (member (car c) picked))
                                                          changes)
                                               (string-join picked ", ") source))
                             picked))
                    (when (window-live-p window)
                      (quit-restore-window window 'bury))))
              groups))
      (if (null chosen)
          (progn (message "No settings taken") nil)
        (dolist (change changes)
          (pcase-let ((`(,label ,option ,value) change))
            (when (member label chosen)
              (customize-save-variable option value)
              (push change taken))))
        (setq taken (nreverse taken))
        (my/notes-report
         'done (format "Settings taken from %s" source)
         (append (list (format "Saved in %s:" (abbreviate-file-name custom-file)))
                 (my/host--import-lines taken)
                 (let ((left (seq-remove (lambda (c) (member (car c) chosen)) changes)))
                   (when left
                     (list "" (format "Left as they are here: %d setting(s) of %s."
                                      (length left)
                                      (string-join (delete-dups (mapcar #'car left)) ", ")))))
                 notes))
        (run-hook-with-args 'my/host-settings-imported-functions
                            (mapcar #'cadr taken) source)
        (mapcar #'cadr taken)))))

(defun my/host-settings-import (host &optional interactive)
  "Take settings of HOST, group by group, after showing what differs.
Read from HOST's custom.el in the settings folder.  Only the groups
chosen are taken; everything else here stays as it is.  A module that
needs more than settings (a token) says so afterwards.

INTERACTIVE is non-nil when called as a command (M-x, a key, a menu):
an argument rather than `called-interactively-p', which answers nil for
a command run from a transient menu."
  (interactive (list (my/host--read-other "Take settings from: ") t))
  (my/host--import (my/host--settings-entries
                    (expand-file-name "custom.el" (expand-file-name host my/hosts-directory)))
                   host interactive))

(defun my/host-settings-import-file (file &optional interactive)
  "Take settings from FILE, made by `my/host-settings-export', group by group.
For a machine that does not share the settings folder.  INTERACTIVE as
in `my/host-settings-import'."
  (interactive (list (read-file-name "Take settings from file: " nil nil t) t))
  (my/host--import (my/host--settings-entries file)
                   (abbreviate-file-name file) interactive))

(defun my/host-settings-export (file &optional groups interactive)
  "Write the saved settings of GROUPS on this machine to FILE.
GROUPS are names as Customize shows them; asked for when INTERACTIVE.
What this machine keeps for itself (`mypks-per-machine') is left out.
FILE is read by `my/host-settings-import-file' on another machine.
Settings files hold no secrets -- tokens are read through auth-source --
so neither does FILE."
  (interactive (list nil nil t))
  (let* ((entries (seq-remove (lambda (e) (get (car e) 'mypks-per-machine))
                              (my/host--settings-entries custom-file)))
         (labels (delete-dups
                  (mapcar (lambda (e) (my/settings--group-label (my/settings--group-of (car e))))
                          entries)))
         (groups (or groups
                     (and interactive
                          (completing-read-multiple "Groups to export (comma between them): "
                                                    labels nil t))))
         (chosen (seq-filter (lambda (e)
                               (member (my/settings--group-label (my/settings--group-of (car e)))
                                       groups))
                             entries))
         (file (or file
                   (and interactive
                        (read-file-name "Export to: " nil nil nil
                                        (format "mypks-settings-%s.el" my/host-name))))))
    (unless chosen
      (user-error "No saved setting in %s" (if groups (string-join groups ", ") "no group")))
    (with-temp-file file
      (insert (format ";; MyPKS settings of %s, groups: %s.\n"
                      my/host-name (string-join groups ", "))
              ";; Read with C-c n , I (my/host-settings-import-file) on another machine.\n"
              "(custom-set-variables\n")
      (dolist (entry chosen)
        (insert (format " '(%s %s)\n" (car entry) (prin1-to-string (cdr entry)))))
      (insert ")\n"))
    (my/notes-report 'done (format "Settings exported to %s" (abbreviate-file-name file))
                     (list (format "%d setting(s) of %s." (length chosen) (string-join groups ", "))
                           "On the other machine: C-c n , I, then this file."))
    file))

(defun my/host-settings-use (host)
  "Make this Emacs read and save HOST's settings, from the next start.
Kept in `my/local-file', not in git: the choice belongs to this
installation.  Choosing this machine's own name removes the choice.
The environment variable MYPKS_HOST overrides both."
  (interactive
   (list (completing-read "Use the settings of: "
                          (delete-dups (cons (my/host--system-name)
                                             (my/host--other-hosts)))
                          nil nil nil nil (my/host--system-name))))
  (unless (my/host--valid-name-p host)
    (user-error "%S cannot be a host name: one plain folder name, no / or \\, not . or .., not ~..."
                host))
  (my/local--put :host (unless (equal host (my/host--system-name)) host))
  (let ((old (locate-user-emacs-file "host")))
    (when (file-exists-p old) (delete-file old)))
  (my/notes-report 'done (format "From the next start this Emacs uses the settings of %s" host)
                   (list (format "Read from and saved to %s"
                                 (abbreviate-file-name
                                  (expand-file-name "custom.el"
                                                    (expand-file-name host my/hosts-directory)))))))

;; WHEN A CHANGE TAKES EFFECT
;; --------------------------
;; Most options are read when they are used, so a change made in
;; Customize works at once.  The ones a module reads only while it loads
;; -- a key binding, a timer, a capture template, a list derived from the
;; silos -- are given a setter that applies the new value immediately:
;;
;;   (defcustom my/x ... :set (my/settings-apply-on-set #'my/x--apply))
;;
;; The setter stores the value and, once Emacs is up, calls the module's
;; apply function.  While Emacs starts, `defcustom' itself calls the
;; setter; the module then applies its options once, at the end of its
;; own load, so nothing runs before the module is complete.
;;
;; Only the notes folder (`my-notes-dir') still needs a restart: changing
;; it means moving the notes, which is done at start-up, before anything
;; under the folder is opened.  Its setter says so.
;;
;; Options whose DEFAULT is computed from another option -- every list of
;; silo folders, the per-silo font styles -- are recomputed when that
;; other option changes, unless the user has set them explicitly; see
;; `my/settings-reevaluate-dependents'.

(defvar my/settings--theme-recalc nil
  "Non-nil while a theme is enabled or disabled.  See below.")

(defun my/settings--during-theme (function &rest args)
  "Call FUNCTION with ARGS with `my/settings--theme-recalc' set."
  (let ((my/settings--theme-recalc t))
    (apply function args)))

;; Enabling a theme ends with (enable-theme 'user), which hands every
;; option saved in Customize to its setter again, unchanged (custom.el,
;; `enable-theme' and `custom-theme-recalc-variable').  The theme loads
;; after init, so without this every setter took it for a change made by
;; hand: messages at start-up ("Silos applied", "... takes effect at the
;; next start"), the silos applied twice, and the same at every theme
;; toggle.  Seen 2026-10-19 in *Messages* after a restart.
(advice-add 'enable-theme :around #'my/settings--during-theme)
(advice-add 'disable-theme :around #'my/settings--during-theme)

(defun my/settings--live-p ()
  "Non-nil when a setter runs for a change made in a running Emacs.
Not during init, and not while a file loads: `defcustom' calls the
setter itself when its module is loaded, and that is no change at all.
Not while a theme is enabled or disabled either: that re-applies the
saved values (`my/settings--theme-recalc')."
  (and after-init-time (not load-file-name) (not my/settings--theme-recalc)))

(defun my/settings-apply-on-set (function)
  "Return a Customize setter that stores the value and calls FUNCTION.
FUNCTION, of no arguments, runs only for a change in a running Emacs
\(`my/settings--live-p'), and only when it is defined: during start-up
the module applies its options itself."
  (lambda (symbol value)
    (set-default-toplevel-value symbol value)
    (when (and (my/settings--live-p) (fboundp function))
      (funcall function))))

(defun my/settings-set-needs-restart (symbol value)
  "Customize setter for an option that cannot change while Emacs runs.
Sets SYMBOL to VALUE; when Emacs is already running, says that the
change takes effect at the next start rather than pretending otherwise."
  (set-default-toplevel-value symbol value)
  (when (my/settings--live-p)
    (message "%s: saved; takes effect at the next start of Emacs"
             (or (get symbol 'custom-tag) symbol))))

;; Two things modules set from options at load, given one helper each so
;; that a change can undo the previous value: a global key, and a
;; capture template.

(defvar my/settings--bound-keys nil
  "Alist of (COMMAND . KEY) bound by `my/settings-bind-key'.")

(defun my/settings-bind-key (command key)
  "Bind KEY, a `kbd' string or nil, globally to COMMAND.
The key COMMAND received from an earlier call is released first, if it
still runs COMMAND; a key rebound to something else since is left as
it is."
  (let ((old (alist-get command my/settings--bound-keys)))
    (when (and old (eq (global-key-binding (kbd old)) command))
      (global-unset-key (kbd old))))
  (when key
    (global-set-key (kbd key) command))
  (setf (alist-get command my/settings--bound-keys) key))

(defvar org-capture-templates)

(defun my/settings-capture-template (template)
  "Add TEMPLATE to `org-capture-templates', now or once Org capture loads.
An existing template with the same target (its fourth element, such as
\\='(function my/x--target)) is removed first, so a changed key replaces
the template instead of adding a second one."
  (with-eval-after-load 'org-capture
    (setq org-capture-templates
          (seq-remove (lambda (entry)
                        (and (consp entry) (equal (nth 3 entry) (nth 3 template))))
                      org-capture-templates))
    (add-to-list 'org-capture-templates template t)))

(defun my/settings-capture-template-remove (target)
  "Remove the template whose target (fourth element) is TARGET.
Now or once Org capture loads; the counterpart of
`my/settings-capture-template' for a module turned off.  TARGET is as
in the template, such as \='(function my/x--target)."
  (with-eval-after-load 'org-capture
    (setq org-capture-templates
          (seq-remove (lambda (entry)
                        (and (consp entry) (equal (nth 3 entry) target)))
                      org-capture-templates))))

;; Two more things the capture templates of several modules share
;; (306-capture, 437-tasks): text from outside a template taken
;; literally, and a link to the note a capture was started from.  Both
;; were in 437-tasks only until 2026-11-26, and 306-capture had its own
;; link, written into the template as `[[%(id)][%(title)]]': a title
;; ending in `]' broke it, and `%^{...}' in a title opened a prompt.

(declare-function org-link-make-string "ol" (link &optional description))
(declare-function org-collect-keywords "org" (keywords &optional unique directory))
(declare-function denote-retrieve-filename-identifier "denote" (file))
(declare-function denote-retrieve-title-or-filename "denote" (file type))
(declare-function denote-filetype-heuristics "denote" (file))

(defconst my/org-capture--escape-regexp
  (concat "\\(\\\\*\\)%"
          "\\(?:\\[.*\\]\\|(\\|:[-A-Za-z]\\|<[^>\n]+>"
          "\\|\\\\[1-9]\\|[aAcfFikKlLntTuUx^]\\)")
  "A `%' that org-capture would expand, with the backslashes before it.
The beginnings of Org's own escapes, as `org-capture-fill-template'
searches for them (Org 9.6 and 9.7): %[file], %(sexp), %:keyword,
%<time format>, %\\N, the letters, and %^ with whatever follows.")

(defun my/org-capture-literal (text)
  "Return TEXT with every `%' org-capture would expand escaped.
Org's own escape, a backslash before `%' (`org-capture-escaped-%').
Backslashes already before such a `%' are doubled first, so that they
stay as they were.

For a template string, or one a template function returns: Org
expands it after, so `%(...)', `%a' or `%^{...}' in a note's title or
a typed task would otherwise be evaluated or replaced.

Only a `%' that begins one of Org's escapes is escaped
\(`my/org-capture--escape-regexp').  Org removes the backslash only
where it finds an escape, so until 2026-12-12 a plain `%' -- \"50%
done\", \"Zasada 80%\" -- kept the backslash added before it and the
note read \"50\\% done\".  `%?' is left alone: Org finds it by a plain
search, which no backslash stops."
  (replace-regexp-in-string
   my/org-capture--escape-regexp
   (lambda (match)
     (let* ((percent (string-search "%" match))
            (backslashes (substring match 0 percent)))
       (concat backslashes backslashes "\\" (substring match percent))))
   text t t))

(defun my/org-capture-origin (&optional buffer)
  "Return (LINK . TITLE) for the file BUFFER visits, or nil.
BUFFER defaults to the current one.

A denote link when the file has a Denote identifier, a file link
otherwise, and nil for a buffer with no file: a link to nowhere is
worse than no link, because it looks like it should work.

TITLE is the `#+title:' of an Org buffer as it stands, unsaved edits
included; for other files Denote's title of the file (the front matter
of a Markdown or text note, else the title in its name), and the file's
name without its folder and extension when neither gives one.  Until
2026-11-26 a Markdown note was named by its whole file name."
  (with-current-buffer (or buffer (current-buffer))
    (when-let* ((file (buffer-file-name)))
      (let* ((id (when (fboundp 'denote-retrieve-filename-identifier)
                   (ignore-errors (denote-retrieve-filename-identifier file))))
             (nonempty (lambda (s) (and (stringp s) (not (string-empty-p (string-trim s)))
                                        (string-trim s))))
             (title (or (when (derived-mode-p 'org-mode)
                          (funcall nonempty
                                   (ignore-errors
                                     (cadar (org-collect-keywords '("title"))))))
                        (when (and (fboundp 'denote-retrieve-title-or-filename)
                                   (fboundp 'denote-filetype-heuristics))
                          (funcall nonempty
                                   (ignore-errors
                                     (denote-retrieve-title-or-filename
                                      file (denote-filetype-heuristics file)))))
                        (file-name-base file))))
        (cons (if id (format "denote:%s" id) (format "file:%s" file))
              title)))))

(declare-function org-capture "org-capture" (&optional goto keys))

(defvar my/capture-origin-window nil
  "Window selected when a capture was started by `my/org-capture-beside'.
306-capture.el reads it in `org-capture-mode-hook' to put the capture
buffer to the right of that window, and clears it.  Here, not in
306-capture.el, since 2026-11-26: 437-tasks and 438-habits set it too,
and they do not require that module.")

(defun my/org-capture-beside (key)
  "Run `org-capture' with the template of KEY, beside the selected window.
Records the window in `my/capture-origin-window' for 306-capture.el,
which opens the capture to its right; without that module org-capture
places its own window.

The record is cleared once `org-capture' returns, whichever way.  Until
2026-11-26 each caller set it and only 306-capture's hook cleared it,
so a capture that failed before its buffer opened -- a template gone
with its module turned off -- left it set, and the next capture of any
template closed the other windows (outside review of 2026-11-26, B6).

From a side window (a panel at the edge of the frame), the frame's main
window is selected first, the buffer that was current kept current for
Org, so that the link still names it.  Org closes the other windows of
the selected one before it shows a capture, and a side window cannot be
the only window: the capture stopped with \"Cannot make side window the
only window\" (B9).  The generic `org-capture' menu, which does not go
through here, still cannot start from a side window."
  (when (window-parameter (selected-window) 'window-side)
    (let ((buffer (current-buffer)))
      (select-window (window-main-window))
      ;; `set-buffer', not `with-current-buffer': the capture buffer
      ;; Org makes current must stay current after it returns.
      (set-buffer buffer)))
  (setq my/capture-origin-window (selected-window))
  (unwind-protect
      (org-capture nil key)
    (setq my/capture-origin-window nil)))

(defun my/completion-table-annotated (candidates annotations)
  "Return a completion table over CANDIDATES with ANNOTATIONS beside them.

Two pieces of metadata do the work.  `identity' as the sort function
keeps the given order; without it the completion frontend files the
candidates alphabetically.  The annotation function reads ANNOTATIONS,
a hash of candidate to text, and returns nil for candidates that have
none.  Moved from 333-denote-hubs.el on 2026-11-26, when the capture
prompt of 306-capture.el needed the same."
  (lambda (string predicate action)
    (if (eq action 'metadata)
        `(metadata
          (display-sort-function . identity)
          (cycle-sort-function . identity)
          (annotation-function
           . ,(lambda (candidate) (gethash candidate annotations))))
      (complete-with-action action candidates string predicate))))

(defun my/settings--tree-options ()
  "Return every option in the MyPKS tree."
  (let (options)
    (dolist (group (my/settings--tree-groups))
      (dolist (member (get group 'custom-group))
        (when (eq (nth 1 member) 'custom-variable)
          (push (car member) options))))
    (delete-dups options)))

(defun my/settings--form-mentions-p (form symbols)
  "Non-nil when FORM contains one of SYMBOLS anywhere."
  (cond ((symbolp form) (memq form symbols))
        ((consp form)
         (or (my/settings--form-mentions-p (car form) symbols)
             (my/settings--form-mentions-p (cdr form) symbols)))
        ((vectorp form)
         (seq-some (lambda (x) (my/settings--form-mentions-p x symbols)) form))))

(defun my/settings-reevaluate-dependents (symbols)
  "Recompute options whose default refers to one of SYMBOLS.
Only options of the MyPKS tree the user has not set (no saved and no
customized value): a value chosen by hand is never replaced.  The
option's own setter is used, so a dependent that applies itself does.
Returns the options recomputed."
  (let (done)
    (dolist (option (my/settings--tree-options))
      (let ((standard (car (get option 'standard-value))))
        (when (and standard
                   (not (get option 'saved-value))
                   (not (get option 'customized-value))
                   (my/settings--form-mentions-p standard symbols))
          (condition-case err
              (progn
                (funcall (or (get option 'custom-set) #'set-default)
                         option (eval standard t))
                (push option done))
            (error (message "MyPKS: could not recompute %s: %s"
                            option (error-message-string err)))))))
    (nreverse done)))

;; ============================================================
;; DELETION: always asked, unless switched off on purpose
;; ============================================================
;; Every command that can delete a note asks through
;; `my/confirm-deletion-p'.  Asking is the default and stays the default
;; after a restart.  It can be switched off for the rest of the session
;; (`my/confirm-deletion-toggle-session', asked itself) or for good
;; (`my/confirm-deletion' set to `never' in Customize, an explicit
;; choice).  While it is off, the mode line says so in red: deleting
;; without being asked is a state that must not be forgotten.

(defcustom my/confirm-deletion 'ask
  "Whether commands that delete notes ask before deleting.
`ask', the default, asks every time.  `never' deletes without asking,
in every session until changed back here.  To stop the questions only
until Emacs restarts, use `my/confirm-deletion-toggle-session' instead."
  :type '(choice (const :tag "Ask before every deletion (default)" ask)
                 (const :tag "Never ask -- deletes immediately" never))
  :tag "Ask before deleting notes"
  :group 'mypks-notes)

(defvar my/confirm-deletion--session-off nil
  "Non-nil while deletion questions are off for this session only.")

(defun my/confirm-deletion-active-p ()
  "Non-nil when deletions are confirmed by a question."
  (and (not (eq my/confirm-deletion 'never))
       (not my/confirm-deletion--session-off)))

(defun my/confirm-deletion-p (prompt)
  "Ask PROMPT with `yes-or-no-p' unless deletion questions are off.
Returns non-nil when the deletion may go ahead.  When the question is
skipped, *Messages* records what was deleted unasked, so the trail
exists even when the user did not see a prompt."
  (if (my/confirm-deletion-active-p)
      (yes-or-no-p prompt)
    (message "Deleting without confirmation (switched off): %s"
             (string-trim-right prompt "[ ?]+"))
    t))

(defun my/confirm-deletion-toggle-session ()
  "Switch deletion questions off until Emacs restarts, or back on.
Switching off is itself asked: it is the one moment the user can still
change their mind before deletions stop being asked."
  (interactive)
  (cond
   (my/confirm-deletion--session-off
    (setq my/confirm-deletion--session-off nil)
    (force-mode-line-update t)
    (message "Deletion questions are ON again"))
   ((eq my/confirm-deletion 'never)
    (message "Deletion questions are off for good (`my/confirm-deletion'); change it in C-c n ,"))
   ((yes-or-no-p "Delete notes WITHOUT asking until Emacs restarts? ")
    (setq my/confirm-deletion--session-off t)
    (force-mode-line-update t)
    (message "Deletion questions are OFF until restart (M-x my/confirm-deletion-toggle-session to turn back on)"))))

(defvar my/confirm-deletion-mode-line
  '(:eval (unless (my/confirm-deletion-active-p)
            (concat (propertize "!DEL" 'face 'error
                                'help-echo "Deletions are not confirmed: see my/confirm-deletion")
                    " ")))
  "Mode-line warning shown while deletions are not confirmed.")
(put 'my/confirm-deletion-mode-line 'risky-local-variable t)

;; The front seam of the mode line belongs to 101-ui.el, which loads
;; after this file; the symbol is added once init is complete.
(add-hook 'after-init-hook
          (lambda ()
            (when (boundp 'my/mode-line-front-segments)
              (add-to-list 'my/mode-line-front-segments
                           'my/confirm-deletion-mode-line))))

;; ============================================================
;; DATES: calendar days, in one place
;; ============================================================
;; A time value in Emacs is an instant, seconds since 1970, and a date
;; exists only through a time zone.  Adding 86400 seconds is adding a
;; day only on a day of 24 hours: in Central Europe the day summer time
;; ends has 25, the day it begins 23, and near midnight on them a step
;; of 86400 seconds lands on the same date or skips one (2026-10-25:
;; two tests failed at 23:23, and the search found the same step in
;; 438-habits and 428-writing-projects; 835-journal-gaps had skipped a day
;; the same way in the spring).  Every module that counts days does it
;; with these functions, so that the rule lives in one place and is
;; tested once (tests/test-dates.el; CHANGELOG.md, lesson L15).
;;
;; A date is a "YYYY-MM-DD" string.  Days are added by `encode-time'
;; with the day field out of range -- Emacs carries 32 October into
;; 1 November, a documented use -- at midday and with the daylight
;; saving flag left for Emacs to decide (-1), so that no transition can
;; move the result across midnight.  Differences are counted as
;; `time-to-days' day numbers.  A duration ("files changed in the last
;; seven days") is not a date and stays in seconds.

(require 'time-date)

(defun my/date-to-time (date)
  "Return DATE, a \"YYYY-MM-DD\" string, as a time value at midday.
Midday, so that a daylight saving transition cannot move it into the
previous or next day; for `format-time-string' with a date's own
fields (%u, %V, %G, %a)."
  (encode-time (list 0 0 12
                     (string-to-number (substring date 8 10))
                     (string-to-number (substring date 5 7))
                     (string-to-number (substring date 0 4))
                     nil -1 nil)))

(defun my/date-of (&optional time)
  "Return the date of TIME, or of now, as \"YYYY-MM-DD\", in the local zone."
  (format-time-string "%Y-%m-%d" time))

(defun my/date-add-days (date days)
  "Return the date DAYS calendar days after DATE (before it when negative).
DATE and the result are \"YYYY-MM-DD\" strings."
  (format-time-string
   "%Y-%m-%d"
   (encode-time (list 0 0 12
                      (+ (string-to-number (substring date 8 10)) days)
                      (string-to-number (substring date 5 7))
                      (string-to-number (substring date 0 4))
                      nil -1 nil))))

(defun my/date-day-number (date)
  "Return the day number of DATE: days since the start of year 1.
DATE is a \"YYYY-MM-DD\" string or a time value, which counts as the
date it falls on in the local zone."
  (time-to-days (if (stringp date) (my/date-to-time date) date)))

(defun my/date-days-between (from to)
  "Return the calendar days from FROM to TO, negative when TO is earlier.
Each is a \"YYYY-MM-DD\" string or a time value (`my/date-day-number')."
  (- (my/date-day-number to) (my/date-day-number from)))

(defun my/date-weekday (date)
  "Return the ISO weekday of DATE (\"YYYY-MM-DD\"): 1 for Monday, 7 for Sunday."
  (string-to-number (format-time-string "%u" (my/date-to-time date))))

;; ============================================================
;; CORE VARIABLES: Paths and directories
;; ============================================================

(require 'seq)
(require 'subr-x)

;; ONE ROOT, ONE REGISTRY
;; ----------------------
;; Every path under the notes is derived from `my-notes-dir', and every
;; silo is an entry of `my/silos'.  Changing the root moves the whole
;; tree in the configuration at once; renaming a silo's folder is one
;; field of one entry.  Modules ask for a silo by KEY (`my/silo-dir') or
;; by ROLE (`my/silo-dir-by-role'), never by spelling out a path.
;;
;; A key is the silo's stable name in the configuration, chosen once.
;; The folder, the Denote keyword its notes carry and its description
;; can all change without the key changing.  A role says what a silo is
;; FOR, so that a module written for "the journal" works with a silo the
;; user calls `diary':
;;   journal  daily notes (205-notes.el, journal metrics, gaps)
;;   notes    default silo of new notes (the knowledge base)
;;   docs     documentation, monospaced (503b-fonts.el, 510-visual-fill.el)
;;
;; A change of the root takes effect at the next start of Emacs, where
;; moving the notes is offered.  A change of the silos takes effect at
;; once (`my/silos-apply').

(defcustom my-notes-dir (expand-file-name "~/notes/")
  "Root of the notes: the folder holding every silo.
Everything under it -- silos with relative directories, captures,
exports, backups -- is derived from this value.

Takes effect at the next start of Emacs, which first offers to copy the
notes to the new folder; see `my/notes-check-root-move'."
  :type 'directory
  :set #'my/settings-set-needs-restart
  :tag "Notes folder"
  :group 'mypks-silos)

(defun my/silos--set (symbol value)
  "Customize setter of `my/silos': ask about removals, then apply.
At start-up only stores VALUE in SYMBOL.  Defined before the option,
which calls it when it is defined; the functions it calls once Emacs
is up are defined further down (removal question, `my/silos-apply')."
  (let* ((old (and (default-boundp symbol) (default-value symbol)))
         (live (my/settings--live-p))
         (adjusted (if (and live old)
                       (my/silos--confirm-removals old value)
                     value)))
    (set-default-toplevel-value symbol adjusted)
    (when live
      (my/silos-apply))
    (unless (equal adjusted value)
      (run-at-time 0 nil #'my/silos--sync-customize value adjusted))))

(defcustom my/silos
  '((journal :directory "journal/" :role journal :keyword "journal"
             :private t
             :description "Private daily entries.")
    (pks     :directory "pks/"     :role notes   :keyword nil
             :private nil
             :description "Personal knowledge system: regular notes.")
    (docu    :directory "docu/"    :role docs    :keyword "docu"
             :private nil
             :description "Documentation and technical notes."))
  "The silos: folders of Denote notes, each a separate collection.
In Denote terms a silo is a directory used as `denote-directory' for
its own notes, so that notes, identifiers and keywords of one silo do
not mix with another's.

Each entry is (KEY . PROPERTIES):
  KEY           stable name used by the configuration; never changes
  :directory    folder, relative to `my-notes-dir' or absolute
  :role         journal, notes, docs or nil; see the Commentary
  :keyword      Denote keyword every note of the silo carries, or nil
  :private      non-nil: never published to a site with a server
  :disabled     non-nil: switched off -- see below
  :description  free text, shown here

A disabled silo keeps its entry and its files.  It disappears from
every list of silos, from new-note prompts and from Denote's own
searches and link prompts (`denote-excluded-directories-regexp'), until
:disabled is cleared again.  Deleting an entry instead also leaves the
files alone, but then the folder is just a folder under the root that
Denote still sees; a start-up check reports such folders.

Order matters where a list of silos is shown or scanned.

Takes effect at once: lists of silos, Denote's hidden folders and the
options derived from the silos are recomputed (`my/silos-apply')."
  :type '(alist :key-type (symbol :tag "Key")
                :value-type
                (plist :tag "Properties"
                       :options
                       ((:directory (string :tag "Directory"))
                        (:role (choice (const :tag "None" nil)
                                       (const journal) (const notes)
                                       (const docs)))
                        (:keyword (choice (const :tag "None" nil) string))
                        (:private boolean)
                        (:disabled boolean)
                        (:description string))))
  :set #'my/silos--set
  :tag "Silos"
  :group 'mypks-silos)

(defun my/notes-path (relative)
  "Return RELATIVE expanded under `my-notes-dir'."
  (expand-file-name relative my-notes-dir))

(defun my/silo-get (key property)
  "Return PROPERTY of the silo KEY in `my/silos', or nil."
  (plist-get (cdr (assq key my/silos)) property))

(defun my/silo-dir (key)
  "Return the absolute directory of the silo KEY, or nil if there is none."
  (when-let* ((dir (my/silo-get key :directory)))
    (file-name-as-directory (expand-file-name dir my-notes-dir))))

(defun my/silo-enabled-p (key)
  "Non-nil when the silo KEY exists and is not disabled."
  (and (assq key my/silos) (not (my/silo-get key :disabled))))

(defun my/silo-keys (&optional predicate include-disabled)
  "Return the keys of the enabled silos, in `my/silos' order.
With PREDICATE, only those for which (PREDICATE KEY) is non-nil.  With
INCLUDE-DISABLED, disabled silos are listed too."
  (seq-filter (lambda (key)
                (and (or include-disabled (my/silo-enabled-p key))
                     (or (null predicate) (funcall predicate key))))
              (mapcar #'car my/silos)))

(defun my/silo-dirs (&optional predicate include-disabled)
  "Return the directories of the silos, filtered like `my/silo-keys'."
  (mapcar #'my/silo-dir (my/silo-keys predicate include-disabled)))

(defun my/silo-folder-name (key)
  "Return the folder of silo KEY relative to `my-notes-dir', without a slash.
Nil for a silo outside the root."
  (let ((dir (my/silo-dir key))
        (root (file-name-as-directory (expand-file-name my-notes-dir))))
    (when (and dir (string-prefix-p root dir) (not (equal dir root)))
      (directory-file-name (substring dir (length root))))))

(defun my/silo-by-role (role)
  "Return the key of the first enabled silo whose role is ROLE, or nil."
  (seq-find (lambda (key) (eq (my/silo-get key :role) role))
            (my/silo-keys)))

(defun my/silo-dir-by-role (role)
  "Return the directory of the silo with ROLE.
Without one, fall back to a folder named after the role under the
root, which is not created, and note it in *Messages*.  A configuration
without, say, a documentation silo is valid: modules that look for one
simply find no notes there.  A pop-up warning on every start would
call it an error."
  (or (when-let* ((key (my/silo-by-role role))) (my/silo-dir key))
      (let ((fallback (file-name-as-directory
                       (my/notes-path (format "%s/" role)))))
        (message "MyPKS: no silo has the role `%s'; modules asking for it use %s"
                 role fallback)
        fallback)))

(defun my/silo-of (file &optional include-disabled)
  "Return the key of the enabled silo FILE is in, or nil.
With INCLUDE-DISABLED, a disabled silo counts too -- for a caller that
must tell \"in a disabled silo\" from \"in no silo\"."
  (let ((path (expand-file-name file)))
    (seq-find (lambda (key) (string-prefix-p (my/silo-dir key) path))
              (my/silo-keys nil include-disabled))))

;; DENOTE'S EXCLUDED DIRECTORIES, SHARED
;; -------------------------------------
;; `denote-excluded-directories-regexp' is one variable, and more than
;; one module needs a folder hidden from Denote: the inbox and its
;; rejects (425-inbox-review.el), the attachments (331-org-images.el),
;; disabled silos (here).  A module that set the variable outright would
;; erase what another had set, so the regexp is always rebuilt from all
;; of them:
;;
;;   `my/denote-exclude-directory'            a folder, once
;;   `my/denote-excluded-directory-functions' a function returning folders,
;;                                            asked again on every rebuild,
;;                                            for folders that follow an
;;                                            option (the inbox, the silos)
;;
;; Folders are relative to `my-notes-dir' (= `denote-directory'); each
;; matches as a whole path component, so excluding pks does not exclude
;; pks-old.  A folder outside the root needs no hiding and is dropped.

(defvar denote-excluded-directories-regexp)

(defvar my/denote-excluded-directories nil
  "Folders under `my-notes-dir' hidden from Denote, relative, no slash.
Add with `my/denote-exclude-directory'; the regexp follows.")

(defvar my/denote-excluded-directory-functions nil
  "Functions of no arguments returning folders to hide from Denote.
Each returns a list of directories, absolute or relative to
`my-notes-dir'.  Called on every rebuild of the regexp, so a folder
that follows an option is hidden where the option points now.")

(defun my/notes-relative-folder (dir)
  "Return DIR relative to `my-notes-dir', without a trailing slash.
DIR may be absolute or already relative.  Nil when DIR is outside the
root or is the root itself."
  (let* ((root (file-name-as-directory (expand-file-name my-notes-dir)))
         (abs (file-name-as-directory (expand-file-name dir root))))
    (when (and (string-prefix-p root abs) (not (equal abs root)))
      (directory-file-name (substring abs (length root))))))

(defun my/denote-excluded-names ()
  "Return every folder hidden from Denote, relative to the root."
  (delete-dups
   (delq nil
         (mapcar #'my/notes-relative-folder
                 (append my/denote-excluded-directories
                         (seq-mapcat (lambda (fn)
                                       (condition-case nil (funcall fn)
                                         (error nil)))
                                     my/denote-excluded-directory-functions))))))

(defun my/denote-update-excluded-regexp ()
  "Set `denote-excluded-directories-regexp' from the excluded folders.
Each folder matches as a whole path component wherever Denote's version
applies the regexp: to a path relative to `denote-directory', as now,
or to a longer one."
  (let ((names (my/denote-excluded-names)))
    (setq denote-excluded-directories-regexp
          (when names
            (concat "\\(?:\\`\\|/\\)"
                    (regexp-opt names)
                    "\\(?:/\\|\\'\\)")))))

(defun my/denote-exclude-directory (relative)
  "Hide folder RELATIVE (to `my-notes-dir') from Denote's file operations."
  (let ((name (directory-file-name relative)))
    (unless (member name my/denote-excluded-directories)
      (push name my/denote-excluded-directories)
      (my/denote-update-excluded-regexp))))

(defun my/denote-exclude-directory-function (function)
  "Hide from Denote the folders FUNCTION returns, now and after changes.
FUNCTION takes no arguments; see `my/denote-excluded-directory-functions'."
  (add-hook 'my/denote-excluded-directory-functions function)
  (my/denote-update-excluded-regexp))

(defun my/silo--disabled-folders ()
  "Return the folders of the disabled silos."
  (mapcar #'my/silo-dir
          (my/silo-keys (lambda (k) (not (my/silo-enabled-p k))) t)))

;; Disabled silos inside the root are hidden from Denote.
(my/denote-exclude-directory-function #'my/silo--disabled-folders)

;; REPORTS, AND PROBLEMS THAT STAY UNTIL READ
;; ---------------------------------------------
;; A change of the notes folder or of the silos is made expecting a
;; result, and a failure in the background (a push the server refused,
;; a pull stopped on a conflict) is easy to miss.  Both are said in one
;; buffer, *MyPKS report*, not in *Messages* where a line scrolls away
;; among start-up messages.  Three outcomes, told apart in words and
;; colour:
;;
;;   DONE     what was asked happened
;;   REFUSED  a safeguard stopped it on purpose; nothing changed
;;   FAILED   something unexpected went wrong; nothing was removed
;;
;; and QUESTION, for a choice to be made before there is an outcome.
;;
;; The buffer keeps every report, newest first, each with its time, so
;; that a second report does not erase the first (`my/report-history').
;;
;; A report that only informs is shown without asking anything: the
;; window opens beside the one being typed in, and the keys go on
;; going there.  Until 2026-12-19 it waited for `o' in the minibuffer,
;; and a word typed at that moment answered it -- the report closed
;; unread, and the rest of the word went into the read-only buffer
;; ("Text is read-only", "o is undefined").  A report that asks a real
;; question (CHOICES) still waits for its answer.
;;
;; REFUSED and FAILED are problems: the mode line shows "MyPKS: N!"
;; (`my/report-mode-line', at the front, where it is never cut off)
;; until they are marked read with C-c C-c in the report buffer, or
;; until the module that raised one says it is gone
;; (`my/report-problem-clear').  Closing the window (q) hides the
;; report, not the mark.  C-c n , !, or a click on the mark, shows the
;; buffer again.
;;
;; Without a frame (batch, a daemon with no client frame) a report goes
;; to *Messages* as well, and a question's answer is nil, which every
;; caller treats as "change nothing".

(defconst my/notes-report-buffer "*MyPKS report*"
  "Buffer holding the reports: of the notes folder, the silos, git...")

(defcustom my/report-history 50
  "How many reports *MyPKS report* keeps, newest first."
  :type 'integer
  :group 'mypks-silos)

(defface my/notes-report-done '((t :inherit success :weight bold))
  "Heading of a report whose change was made."
  :group 'mypks-silos)

(defface my/notes-report-refused '((t :inherit warning :weight bold))
  "Heading of a report whose change a safeguard stopped."
  :group 'mypks-silos)

(defface my/notes-report-failed '((t :inherit error :weight bold))
  "Heading of a report whose change failed unexpectedly."
  :group 'mypks-silos)

(defvar my/report--entries nil
  "Reports shown, newest first: plists (:key :kind :title :lines :time).")

(defvar my/report--problems nil
  "Keys of the REFUSED and FAILED reports not yet marked read.")

(defvar my/report--counter 0
  "Makes the key of a report raised without one.")

(defvar my/report-mode-map
  (let ((map (make-sparse-keymap)))
    (define-key map (kbd "C-c C-c") #'my/report-mark-read)
    map)
  "Keys of *MyPKS report*: C-c C-c marks the problems read.
Two keys, so that no letter typed by accident can do it.")

(define-derived-mode my/report-mode special-mode "MyPKS report"
  "The reports of this configuration, newest first.
\\<my/report-mode-map>\\[my/report-mark-read] marks the problems read (the mark in the mode
line goes); \\<special-mode-map>\\[quit-window] closes the window, and the mark stays.")

(defun my/report--label (kind)
  "Return the word and the face of a report of KIND."
  (pcase kind
    ('done (cons "DONE" 'my/notes-report-done))
    ('refused (cons "REFUSED" 'my/notes-report-refused))
    ('question (cons "QUESTION" 'my/notes-report-done))
    (_ (cons "FAILED" 'my/notes-report-failed))))

(defun my/report--render ()
  "Write `my/report--entries' into the report buffer; return the buffer."
  (with-current-buffer (get-buffer-create my/notes-report-buffer)
    (let ((inhibit-read-only t))
      (unless (derived-mode-p 'my/report-mode) (my/report-mode))
      (erase-buffer)
      (insert (if my/report--problems
                  (propertize
                   (format "%d problem(s) not read.  C-c C-c: mark them read.  q: close the window.\n"
                           (length my/report--problems))
                   'face 'error)
                "No problem waiting.  q: close the window.\n")
              "Newest first.\n")
      (dolist (entry my/report--entries)
        (pcase-let* ((`(,word . ,face) (my/report--label (plist-get entry :kind)))
                     (open (member (plist-get entry :key) my/report--problems)))
          (insert "\n" (make-string 60 ?-) "\n"
                  (propertize (format "%s  %s" word (plist-get entry :title)) 'face face)
                  (format "   %s%s\n\n"
                          (format-time-string "%Y-%m-%d %H:%M" (plist-get entry :time))
                          (if (and (memq (plist-get entry :kind) '(refused failed))
                                   (not open))
                              ", read"
                            ""))
                  (string-join (plist-get entry :lines) "\n") "\n")
          (pcase (plist-get entry :kind)
            ('refused (insert "\nA safeguard, not an error: nothing was changed.\n"))
            ('failed (insert "\nNothing was removed.\n")))))
      (goto-char (point-min)))
    (current-buffer)))

(defun my/report--add (kind title lines &optional key)
  "Record a report of KIND with TITLE and LINES; return its key.
KEY names a problem a module can clear later; by default a new one.
REFUSED and FAILED become problems; a new report under the KEY of an
open problem replaces it."
  (let ((key (or key (list 'report (cl-incf my/report--counter)))))
    (setq my/report--entries
          (seq-take (cons (list :key key :kind kind :title title
                                :lines lines :time (current-time))
                          my/report--entries)
                    (max 1 my/report-history)))
    (when (memq kind '(refused failed))
      (unless (member key my/report--problems)
        (push key my/report--problems)))
    (my/report--render)
    (force-mode-line-update t)
    key))

(defun my/report--frame-p ()
  "Non-nil when there is a frame to show a report in."
  (not (or noninteractive
           ;; A daemon whose only frame is the initial, invisible one.
           (and (daemonp) (eq (selected-frame) terminal-frame)))))

(defun my/report--display ()
  "Show the report buffer beside the selected window, at its top.
Not selected: the keys typed go on going where they went."
  (let ((window (display-buffer (get-buffer my/notes-report-buffer)
                                '((display-buffer-reuse-window
                                   display-buffer-pop-up-window
                                   display-buffer-use-some-window)
                                  (inhibit-same-window . t)))))
    (when (window-live-p window)
      (set-window-point window 1)
      (set-window-start window 1))
    window))

(defun my/notes-report (kind title lines &optional choices)
  "Show a report of KIND with TITLE and LINES; return the answer's key.
KIND is `done', `refused', `failed', or `question' for one that reports
nothing and only asks, with CHOICES.  The report is added to
`my/notes-report-buffer', newest first.

Without CHOICES the report only informs: its window opens beside the
selected one, nothing is asked, and ?o is returned at once.  A REFUSED
or FAILED one stays a problem, marked in the mode line, until it is
marked read (C-c C-c in the report buffer).

CHOICES is a list for `read-multiple-choice': a real question, which
waits for its answer; the answer is returned, and the report is not
left as a problem -- answering it was reading it.

Returns nil when there is no frame to show it in; the report then goes
to *Messages* too."
  (let ((key (my/report--add kind title lines)))
    (cond
     ((not (my/report--frame-p))
      (message "MyPKS %s: %s -- %s" (car (my/report--label kind)) title
               (string-join lines " "))
      nil)
     ((null choices)
      (my/report--display)
      ?o)
     (t
      (setq my/report--problems (delete key my/report--problems))
      (my/report--render)
      (force-mode-line-update t)
      (let ((window (my/report--display)))
        (unwind-protect
            (progn
              (redisplay t)
              (car (read-multiple-choice
                    (format "%s: %s" (car (my/report--label kind)) title)
                    choices)))
          (when (window-live-p window)
            (quit-restore-window window 'bury))))))))

(defun my/report-problem (key kind title lines)
  "Report a problem under KEY: KIND (`refused' or `failed'), TITLE, LINES.
For a module that can tell when the problem is gone and then calls
`my/report-problem-clear' with the same KEY.  A problem still open
under KEY is not shown again; a new one is shown as `my/notes-report'
shows a report that only informs."
  (unless (member key my/report--problems)
    (my/report--add kind title lines key)
    (if (my/report--frame-p)
        (my/report--display)
      (message "MyPKS %s: %s -- %s" (car (my/report--label kind)) title
               (string-join lines " ")))))

(defun my/report-problem-clear (key)
  "The problem under KEY is gone: its mark leaves the mode line."
  (when (member key my/report--problems)
    (setq my/report--problems (delete key my/report--problems))
    (my/report--render)
    (force-mode-line-update t)))

(defun my/report-mark-read ()
  "Mark every problem in the report buffer read; the mode-line mark goes."
  (interactive)
  (setq my/report--problems nil)
  (my/report--render)
  (force-mode-line-update t)
  (message "Problems marked read; they stay in the report"))

(defun my/report-show ()
  "Show *MyPKS report*, with every report kept, and select it."
  (interactive)
  (pop-to-buffer (my/report--render)))

(defvar my/report-mode-line
  '(:eval (when my/report--problems
            (propertize (format " MyPKS: %d! " (length my/report--problems))
                        'face 'error
                        'mouse-face 'mode-line-highlight
                        'help-echo "Problems not read: mouse-1 or C-c n , ! shows them"
                        'local-map (make-mode-line-mouse-map 'mouse-1 #'my/report-show))))
  "Mode-line construct: the number of problems not read, when any.")
(put 'my/report-mode-line 'risky-local-variable t)

;; At the front of the mode line, 101-ui.el's seam for state that must
;; never be cut off.  Without 101-ui the mode line is Emacs's own, and
;; the mark goes where every package puts one, `global-mode-string'.
(with-eval-after-load '101-ui
  (add-to-list 'my/mode-line-front-segments 'my/report-mode-line))
(add-hook 'after-init-hook
          (lambda ()
            (unless (featurep '101-ui)
              (add-to-list 'global-mode-string 'my/report-mode-line t))))

(defun my/notes-open-silo-settings ()
  "Open the settings of the notes folder and the silos."
  (interactive)
  (customize-group 'mypks-silos))

;; FOLDERS WITH NOTES THAT ARE NOT SILOS
;; -------------------------------------
;; A silo whose entry was deleted rather than disabled is still a folder
;; of notes under the root, and Denote, rooted there, still shows them.
;; Shortly after start-up each such folder is shown in a report that
;; waits for an answer: add it back as a disabled silo (hidden, nothing
;; lost), add it as a silo, ask again next time, or never ask about it.
;; Only top-level folders, only files named the Denote way and ending in
;; .org or .md: attachments carry Denote-like names too, and a deep scan
;; of the whole tree at every start would be slow.

(defconst my/silo--denote-note-regexp
  "\\`[0-9]\\{8\\}T[0-9]\\{6\\}.*\\.\\(?:org\\|md\\)\\'"
  "File names counted as Denote notes by the orphan check.")

(defcustom my/silo-orphans-ignored nil
  "Folders under the notes folder that hold notes and are deliberately not silos.
Names relative to `my-notes-dir', without a slash.  Not reported at
start-up.  Filled by the answer \"never ask\" of that report."
  :type '(repeat string)
  :tag "Folders with notes that are not silos"
  :group 'mypks-silos)

(defun my/silo-orphans ()
  "Return top-level folders under `my-notes-dir' holding notes but no silo.
Folders in `my/silos' (disabled ones included), folders hidden from
Denote, `my/silo-orphans-ignored' and dot folders are not reported."
  (let* ((root (file-name-as-directory (expand-file-name my-notes-dir)))
         (known (append (delq nil (mapcar #'my/silo-folder-name
                                          (my/silo-keys nil t)))
                        (my/denote-excluded-names)
                        my/silo-orphans-ignored)))
    (when (file-directory-p root)
      (seq-filter
       (lambda (name)
         (and (not (string-prefix-p "." name))
              (not (member name known))
              (file-directory-p (expand-file-name name root))
              (directory-files (expand-file-name name root) nil
                               my/silo--denote-note-regexp t 1)))
       (directory-files root nil directory-files-no-dot-files-regexp t)))))

(defun my/silo--new-key (name)
  "Return a key for a silo in folder NAME, not yet used in `my/silos'."
  (let* ((base (intern (replace-regexp-in-string "[^[:alnum:]-]" "-" name)))
         (key base) (n 1))
    (while (assq key my/silos)
      (setq n (1+ n) key (intern (format "%s-%d" base n))))
    key))

(defun my/silo--add-folder (name disabled)
  "Add folder NAME as a silo, DISABLED or not, and save `my/silos'."
  (customize-save-variable
   'my/silos
   (append my/silos
           (list (list (my/silo--new-key name)
                       :directory (concat name "/") :role nil :keyword nil
                       :private nil :disabled disabled
                       :description "Added from a folder with notes that was not a silo.")))))

(defun my/silo-report-orphans (&optional interactive)
  "Ask about each folder under the root that holds notes but is not a silo.
With none, say so when INTERACTIVE.
INTERACTIVE is non-nil when called as a command (M-x, a key, a menu):
an argument rather than `called-interactively-p', which answers nil for
a command run from a transient menu."
  (interactive (list t))
  (let ((orphans (my/silo-orphans)))
    (if (null orphans)
        (when interactive
          (message "MyPKS: every folder with notes is a silo"))
      (dolist (name orphans)
        (pcase (my/notes-report
                'refused
                (format "Folder %s/ holds notes but is not a silo" name)
                (list (format "Folder: %s" (expand-file-name name my-notes-dir))
                      "Its entry in the silos was deleted, or it was made by hand."
                      "Denote still shows its notes in searches and link prompts."
                      ""
                      "  d  add it as a DISABLED silo: hidden, nothing lost, one checkbox to bring back"
                      "  a  add it as a silo: its notes are used like any other"
                      "  l  ask me again at the next start"
                      "  n  never ask about this folder (my/silo-orphans-ignored)")
                '((?d "disabled silo" "Add as a disabled silo: hidden, nothing lost")
                  (?a "add as silo" "Add as an enabled silo")
                  (?l "later" "Ask again at the next start")
                  (?n "never ask" "Do not report this folder again")))
          (?d (my/silo--add-folder name t))
          (?a (my/silo--add-folder name nil))
          (?n (customize-save-variable 'my/silo-orphans-ignored
                                       (append my/silo-orphans-ignored (list name))))
          (_ nil))))))

;; Shortly after start-up rather than at load: it reads the disk, and
;; the frame should be drawn before a question appears in it.
(defun my/silo--report-orphans-soon ()
  "Run `my/silo-report-orphans' once Emacs is idle after start-up."
  (run-with-idle-timer 1 nil #'my/silo-report-orphans))

(add-hook 'emacs-startup-hook #'my/silo--report-orphans-soon)

;; REMOVING A SILO IN CUSTOMIZE
;; ----------------------------
;; Deleting an entry from `my/silos' leaves its folder alone, but the
;; folder then becomes an unregistered folder of notes.  When the folder
;; holds anything, the change is asked about before it is made: keep the
;; silo as disabled (the default answer), remove the entry, or cancel.
;; The answer is written back to Customize, so that the value shown --
;; and saved, when "Apply and Save" was used -- is the one in effect.

(defun my/silos--holds-files-p (key value)
  "Non-nil when the folder of silo KEY in VALUE exists and is not empty."
  (when-let* ((dir (plist-get (cdr (assq key value)) :directory))
              (abs (expand-file-name dir my-notes-dir)))
    (and (file-directory-p abs)
         (directory-files abs nil directory-files-no-dot-files-regexp t 1))))

(defun my/silos--confirm-removals (old new)
  "Return NEW, adjusted by the answers about silos of OLD missing from it.
A silo counts as removed when neither its key nor its folder is in NEW
-- renaming a key keeps the folder -- and is asked about only when its
folder holds files."
  (let ((result new))
    (dolist (entry old)
      (let* ((key (car entry))
             (dir (plist-get (cdr entry) :directory)))
        (unless (or (assq key new)
                    (seq-find (lambda (e) (equal (plist-get (cdr e) :directory) dir))
                              new)
                    (not (my/silos--holds-files-p key old)))
          (pcase (my/notes-report
                  'refused
                  (format "Silo %s removed from the list" key)
                  (list (format "Its folder %s still holds files; nothing deletes them."
                                (expand-file-name dir my-notes-dir))
                        ""
                        "  d  keep the silo, DISABLED: hidden everywhere, nothing lost (recommended)"
                        "  r  remove the entry: the folder stays, Denote still shows its notes,"
                        "     and the start-up check will ask about it"
                        "  c  cancel: keep the silo as it was")
                  '((?d "disable" "Keep it as a disabled silo")
                    (?r "remove" "Remove the entry; the folder stays")
                    (?c "cancel" "Keep the silo unchanged")))
            (?r nil)
            (?c (setq result (append result (list entry))))
            ;; ?d, and no answer at all: nothing is lost either way.
            (_ (setq result (append result
                                    (list (cons key (plist-put (copy-sequence (cdr entry))
                                                               :disabled t))))))))))
    result))

(declare-function custom-redraw "cus-edit" (widget))
(declare-function custom-variable-state-set-and-redraw "cus-edit" (widget))
(defvar custom-options)

(defun my/silos--sync-customize (asked adjusted)
  "Make Customize hold ADJUSTED where the user had set ASKED.
Runs after the Customize command that set `my/silos' has finished: a
saved value equal to ASKED is saved again as ADJUSTED, a customized one
set again, and open Custom buffers are redrawn."
  (cond
   ((and (get 'my/silos 'saved-value)
         (equal (ignore-errors (eval (car (get 'my/silos 'saved-value)) t)) asked))
    (customize-save-variable 'my/silos adjusted))
   ((get 'my/silos 'customized-value)
    (customize-set-variable 'my/silos adjusted)))
  (dolist (buffer (buffer-list))
    (with-current-buffer buffer
      (when (and (derived-mode-p 'Custom-mode) (boundp 'custom-options))
        (dolist (widget custom-options)
          (when (eq (widget-value widget) 'my/silos)
            (custom-redraw widget)
            (custom-variable-state-set-and-redraw widget)))))))

;; MOVING THE NOTES TO A NEW ROOT
;; ------------------------------
;; The root that was used last is kept in `my/notes-root-state-file'.
;; When `my-notes-dir' differs from it at start-up -- changed in
;; Customize, or by hand in the custom file -- the user is asked, before
;; anything is created at the new root:
;;
;;   Copy        copy the old root to the new one (cp -a, a reflink on
;;               btrfs), compare file count and total size, and only then
;;               switch.  The old root is never touched.
;;   Skip        switch without copying: "I will move my files myself".
;;   Ask later   keep using the old root for this session.
;;
;; No question when the new root already holds the notes and the old
;; one does not (a second machine, files moved by hand) -- the switch is
;; simply made -- or when the old root no longer exists.  When BOTH hold
;; notes (switching back after a test copy) the two may have diverged,
;; so the switch is asked, and nothing is copied either way.
;; A new root that is not empty with something else, or that lies
;; inside the old one or around it, is refused.  Without a terminal or
;; frame to ask in (batch, daemon start) the old root is kept for the
;; session and the question waits for the next start.
;;
;; Every outcome is shown by `my/notes-report' and waits for an answer:
;; DONE (switched, copied), REFUSED (a safeguard), FAILED (the copy, or
;; an unexpected error -- which keeps the old root and never stops the
;; rest of Emacs from starting).
;;
;; Deleting the old root is a separate command, `my/notes-delete-old-root',
;; and does nothing until `my/notes-allow-delete-old-root' is turned on.

(defcustom my/notes-allow-delete-old-root nil
  "Non-nil enables `my/notes-delete-old-root'.  Off by default, on purpose.
The command moves the PREVIOUS notes root to the trash after a copy.
Until this is turned on it only says that it is disabled."
  :type 'boolean
  :tag "Allow deleting the old notes folder"
  :group 'mypks-silos)

(defconst my/notes-root-state-file (my/var-file "notes-root.eld")
  "Where the notes root used last, and the one before it, are kept.
Machine state, not configuration: in var/ of this machine.")

(defun my/notes--read-root-state ()
  "Return the plist in `my/notes-root-state-file', or nil."
  (when (file-readable-p my/notes-root-state-file)
    (ignore-errors
      (with-temp-buffer
        (insert-file-contents my/notes-root-state-file)
        (read (current-buffer))))))

(defun my/notes--write-root-state (root &optional previous)
  "Record ROOT as the notes root in use, and PREVIOUS as the one before."
  (with-temp-file my/notes-root-state-file
    (insert ";; Written by 000-core.el: the notes root used last.\n")
    (prin1 (list :root root :previous previous) (current-buffer))
    (insert "\n")))

(defun my/notes--same-dir-p (a b)
  "Non-nil when directory names A and B name the same directory."
  (equal (file-name-as-directory (expand-file-name a))
         (file-name-as-directory (expand-file-name b))))

(defun my/notes--tree-stats (dir)
  "Return (FILES . BYTES) for every non-directory entry under DIR.
Dot files and .git included; symbolic links count as files of size 0,
so the comparison does not depend on what they point to."
  (let ((files 0) (bytes 0))
    (dolist (file (directory-files-recursively dir "" nil nil nil))
      (let ((attrs (file-attributes file)))
        (setq files (1+ files))
        (unless (stringp (file-attribute-type attrs))
          (setq bytes (+ bytes (or (file-attribute-size attrs) 0))))))
    (cons files bytes)))

(defun my/notes--holds-notes-p (dir)
  "Non-nil when DIR contains a silo folder of `my/silos' with notes in it."
  (seq-some (lambda (key)
              (let ((rel (my/silo-get key :directory)))
                (and rel (not (file-name-absolute-p rel))
                     (let ((silo (expand-file-name rel dir)))
                       (and (file-directory-p silo)
                            (directory-files silo nil
                                             my/silo--denote-note-regexp t 1))))))
            (my/silo-keys nil t)))

(defun my/notes--empty-dir-p (dir)
  "Non-nil when DIR does not exist or holds nothing but this system's own.
The backup and autosave folders Emacs creates in a notes folder do not
make it someone else's: switching back to a new, still empty notes
folder must not be refused because of them."
  (or (not (file-exists-p dir))
      (null (seq-remove (lambda (name) (member name '(".backups" ".autosaves")))
                        (directory-files dir nil directory-files-no-dot-files-regexp t)))))

(defun my/notes--copy-tree (old new)
  "Copy the contents of OLD into NEW.  Return nil on success, else a message.
cp -a keeps modes, times and links; --reflink=auto makes it a
copy-on-write clone where the file system allows (btrfs), nearly
instant and taking no space until a file changes."
  (make-directory new t)
  (if (executable-find "cp")
      (with-temp-buffer
        (let ((status (call-process "cp" nil t nil "-a" "--reflink=auto"
                                    (concat (file-name-as-directory old) ".")
                                    (file-name-as-directory new))))
          (unless (eq status 0)
            (format "cp failed (%s): %s" status (string-trim (buffer-string))))))
    (condition-case err
        (progn (copy-directory old new t t t) nil)
      (error (error-message-string err)))))

(defun my/notes--custom-file-references (old)
  "Return lines of `custom-file' that mention the root OLD."
  (when (and custom-file (file-readable-p custom-file))
    (let ((forms (delete-dups (list (directory-file-name (expand-file-name old))
                                    (directory-file-name (abbreviate-file-name
                                                          (expand-file-name old))))))
          lines)
      (with-temp-buffer
        (insert-file-contents custom-file)
        (dolist (line (split-string (buffer-string) "\n"))
          (when (seq-some (lambda (f) (string-search f line)) forms)
            (push (string-trim line) lines))))
      (nreverse lines))))

(defun my/notes--old-root-lines (old)
  "Return report lines about saved settings that still name OLD."
  (when-let* ((refs (my/notes--custom-file-references old)))
    (cons "\nSaved settings still pointing at the old folder (change them in C-c n ,):"
          refs)))

(defun my/notes--refuse-move (old new reason)
  "Keep OLD as the root for this session and report the refusal of NEW.
REASON is one line.  The answer may open the settings once Emacs is up."
  (setq my-notes-dir old)
  (when (eq (my/notes-report
             'refused
             (format "Notes folder NOT changed to %s" (abbreviate-file-name new))
             (list reason
                   (format "Still using %s for this session." (abbreviate-file-name old))
                   "The setting stays as saved; this check runs again at the next start.")
             '((?o "ok, keep the old folder" "Keep working in the old folder")
               (?s "open settings" "Choose another folder once Emacs has started")))
            ?s)
    (add-hook 'emacs-startup-hook #'my/notes-open-silo-settings)))

(defun my/notes--ask-move (old new)
  "Ask what to do about the root change from OLD to NEW.  Return ?c, ?s or ?l."
  (car (read-multiple-choice
        (format "Notes root changed: %s -> %s" (abbreviate-file-name old)
                (abbreviate-file-name new))
        '((?c "copy" "Copy the notes to the new root, verify, switch; the old root is kept")
          (?s "skip, I will move my files myself" "Switch to the new root without copying")
          (?l "ask me next time" "Keep the old root for this session")))))

;; THE FIRST START: WHERE THE NOTES ARE KEPT
;; -----------------------------------------
;; On a machine where no notes folder was ever used the folder is asked
;; for, before anything is created: the default, one that exists, or a
;; new one elsewhere.  Whoever has notes already would otherwise get an
;; empty ~/notes/ beside them, made a git repository, and would have to
;; find the setting first.
;;
;; No question when a folder is saved in the settings, or when the
;; default folder holds notes: a second machine, the notes copied there
;; before the first start.  Without a frame to ask in, or after C-g, the
;; default is used for the session and nothing is recorded, so that the
;; next start asks.
;;
;; The chosen folder becomes a git repository with everything in it
;; (207-git.el).  Two safeguards follow from that: a folder with files in
;; it is taken only after a yes, and a folder holding the home folder or
;; this configuration is refused.

(defun my/notes--first-start-p ()
  "Non-nil when no notes folder has been used or chosen on this machine."
  (and (null (plist-get (my/notes--read-root-state) :root))
       (null (get 'my-notes-dir 'saved-value))
       (my/notes--same-dir-p my-notes-dir
                             (eval (car (get 'my-notes-dir 'standard-value)) t))
       (not (my/notes--holds-notes-p my-notes-dir))))

(defun my/notes--root-refusal (dir)
  "Return why DIR cannot be the notes folder, in one line, or nil."
  (let ((name (abbreviate-file-name dir))
        (existing (locate-dominating-file dir #'file-exists-p)))
    (cond
     ((file-in-directory-p "~/" dir)
      (format "%s holds your whole home folder; choose a folder inside it" name))
     ((or (file-in-directory-p user-emacs-directory dir)
          (file-in-directory-p dir user-emacs-directory)
          (file-in-directory-p dir my/settings-directory))
      (format "%s belongs to this configuration; choose another folder" name))
     ((and (file-exists-p (directory-file-name dir)) (not (file-directory-p dir)))
      (format "%s is a file, not a folder" (directory-file-name name)))
     ((not (and existing (file-writable-p existing)))
      (format "%s cannot be written to" name)))))

(defun my/notes--accept-root-p (dir)
  "Non-nil when DIR may become a git repository with all it holds.
Asked only about a folder that has files in it and is in no repository."
  (or (my/notes--empty-dir-p dir)
      (locate-dominating-file dir ".git")
      (y-or-n-p (format (concat "%s has files in it: all of them go into the first commit "
                                "of a git repository made there.  Use it? ")
                        (abbreviate-file-name dir)))))

(defun my/notes--ask-first-root (&optional problem)
  "Ask where the notes are to be kept; return the folder.
PROBLEM says why the folder named before was not taken."
  (let* ((default (file-name-as-directory (expand-file-name my-notes-dir)))
         (name (abbreviate-file-name default))
         (answer
          (my/notes-report
           'question (or problem "Where are the notes to be kept?")
           (list "This is the first start on this machine, and nothing has been made yet."
                 ""
                 (format "  d  %s, the usual place" name)
                 "  e  a folder you already have, with notes in it"
                 "  n  a new folder somewhere else"
                 ""
                 "Notes go into folders inside it (journal/, pks/, docu/), each made with"
                 "its first note.  What is in the folder already stays where it is."
                 ""
                 "The folder becomes a git repository, so that a note deleted or"
                 "overwritten by mistake can be brought back.  Everything in it goes into"
                 "the first commit; nothing is sent anywhere."
                 ""
                 "The folder can be changed later: C-c n , n.")
           `((?d ,name "Use the usual place")
             (?e "existing folder" "Choose a folder that has your notes")
             (?n "new folder" "Name a folder to be made"))))
         (dir (file-name-as-directory
               (expand-file-name
                (pcase answer
                  (?d default)
                  (?e (read-directory-name "Folder with the notes: " "~/" nil t))
                  (_ (read-directory-name "New folder for the notes: " "~/"))))))
         (refusal (my/notes--root-refusal dir)))
    (cond
     (refusal (my/notes--ask-first-root refusal))
     ((my/notes--accept-root-p dir) dir)
     (t (my/notes--ask-first-root (format "%s not used; choose again"
                                          (abbreviate-file-name dir)))))))

(defun my/notes--choose-first-root ()
  "Ask for the notes folder on the first start, and use it from now on.
A folder other than the default is saved in the settings."
  (let ((dir (and (my/report--frame-p)
                  (condition-case nil
                      (my/notes--ask-first-root)
                    (quit nil)))))
    (if (not dir)
        (message "MyPKS: no notes folder chosen; using %s, asking again at the next start"
                 (abbreviate-file-name my-notes-dir))
      (unless (my/notes--same-dir-p dir my-notes-dir)
        (customize-save-variable 'my-notes-dir (abbreviate-file-name dir)))
      (my/notes--write-root-state dir)
      (my/notes-report 'done (format "The notes are kept in %s" (abbreviate-file-name dir))
                       (list "C-c n , n changes the folder; the next start then offers to copy"
                             "the notes to the new one.")))))

(defun my/notes-check-root-move ()
  "Handle a change of `my-notes-dir' since the last start.  See above.
On the first start the folder is asked for (`my/notes--choose-first-root').
Runs at load time of 000-core.el, before any path under the root is
derived or created.  May set `my-notes-dir' back to the old root for
this session; never changes the saved option."
  (let* ((state (my/notes--read-root-state))
         (old (plist-get state :root))
         (new (file-name-as-directory (expand-file-name my-notes-dir))))
    (cond
     ((my/notes--first-start-p)
      (my/notes--choose-first-root))
     ;; Nothing changed, or a folder in use before it was recorded.
     ((or (null old) (my/notes--same-dir-p old new))
      (unless (equal old new)
        (my/notes--write-root-state new (plist-get state :previous))))
     ;; The old root is gone: nothing to copy.
     ((not (file-directory-p old))
      (my/notes--write-root-state new old)
      (my/notes-report 'done (format "Notes folder is now %s" (abbreviate-file-name new))
                       (list (format "The old folder %s no longer exists, so nothing was copied."
                                     (abbreviate-file-name old)))))
     ;; The new root already holds the notes, and the old one does not
     ;; (any more): a second machine, or files moved by hand.  Switch.
     ((and (my/notes--holds-notes-p new) (not (my/notes--holds-notes-p old)))
      (my/notes--write-root-state new old)
      (my/notes-report 'done (format "Notes folder is now %s" (abbreviate-file-name new))
                       (list "The notes were already there; nothing was copied."
                             (format "%s holds no notes and was left as it is."
                                     (abbreviate-file-name old)))))
     ;; Both hold notes -- typically switching back after a test copy.
     ;; The two may have diverged, so nothing happens without a yes.
     ((my/notes--holds-notes-p new)
      (if (and (not noninteractive) (not (daemonp))
               (eq (car (read-multiple-choice
                         (format "Both %s and %s hold notes, possibly different ones."
                                 (abbreviate-file-name old) (abbreviate-file-name new))
                         '((?s "switch" "Use the new root as it is; nothing is copied either way")
                           (?l "ask me next time" "Keep the old root for this session"))))
                   ?s))
          (progn (my/notes--write-root-state new old)
                 (my/notes-report 'done (format "Notes folder is now %s" (abbreviate-file-name new))
                                  (list (format "Nothing was copied; %s was left as it is."
                                                (abbreviate-file-name old)))))
        (setq my-notes-dir old)
        (message "MyPKS: still using %s this session" old)))
     ;; Nested roots: refuse, keep the old one.
     ((or (file-in-directory-p new old) (file-in-directory-p old new))
      (my/notes--refuse-move
       old new (format "%s and %s lie inside one another: a copy would copy itself."
                       (abbreviate-file-name old) (abbreviate-file-name new))))
     ;; Something else is already there: refuse.
     ((not (my/notes--empty-dir-p new))
      (my/notes--refuse-move
       old new (format "%s is not empty and holds no silos: its files are not notes of this system."
                       (abbreviate-file-name new))))
     ;; Nobody to ask: keep the old root, ask next time.
     ((or noninteractive (daemonp))
      (setq my-notes-dir old)
      (message "MyPKS: notes root change to %s postponed: no frame to ask in" new))
     (t
      (pcase (my/notes--ask-move old new)
        (?l (setq my-notes-dir old)
            (message "MyPKS: still using %s this session; asking again next time" old))
        (?s (my/notes--write-root-state new old)
            (my/notes-report
             'done (format "Notes folder is now %s" (abbreviate-file-name new))
             (append
              (list "Switched without copying, as asked."
                    (format "Move your files from %s yourself." (abbreviate-file-name old)))
              (my/notes--old-root-lines old))))
        (?c (message "MyPKS: copying %s to %s..." old new)
            (let* ((failure (my/notes--copy-tree old new))
                   (before (and (not failure) (my/notes--tree-stats old)))
                   (after (and (not failure) (my/notes--tree-stats new))))
              (if (or failure (not (equal before after)))
                  (progn
                    (setq my-notes-dir old)
                    (my/notes-report
                     'failed (format "Copy to %s failed or is incomplete" (abbreviate-file-name new))
                     (list (or failure
                               (format "Old: %d files, %d bytes.  New: %d files, %d bytes."
                                       (car before) (cdr before) (car after) (cdr after)))
                           (format "Still using %s.  The partial copy is in %s."
                                   (abbreviate-file-name old) (abbreviate-file-name new)))))
                (my/notes--write-root-state new old)
                (my/notes-report
                 'done (format "Notes copied; the notes folder is now %s" (abbreviate-file-name new))
                 (append
                  (list (format "Copied %s to %s: %d files, %d bytes, identical counts."
                                old new (car after) (cdr after))
                        (format "The old folder %s is untouched." (abbreviate-file-name old)))
                  (my/notes--old-root-lines old)
                  (list "\nAlso check: Hugo sites (re-export), desktop session and recent files,"
                        "bookmarks, Syncthing folders, and anything outside Emacs using the old path.")))
                ;; Off for the copy only: a global switch outlived the
                ;; test and stopped every push once the original folder
                ;; was back (2026-10-16).
                (when (and (file-directory-p (expand-file-name ".git" new))
                           (eq (car (read-multiple-choice
                                     "The copy has its own git history with the same remote."
                                     '((?k "keep pushing" "Automatic commits keep pushing from the new root")
                                       (?o "don't push this copy" "Commit it, never push it (my/auto-commit-no-push-directories)"))))
                               ?o))
                  (customize-save-variable
                   'my/auto-commit-no-push-directories
                   (cons (abbreviate-file-name (file-name-as-directory new))
                         (and (boundp 'my/auto-commit-no-push-directories)
                              my/auto-commit-no-push-directories)))
                  (message "MyPKS: %s is committed but never pushed (my/auto-commit-no-push-directories)"
                           (abbreviate-file-name new)))))))))))

(defun my/notes--check-root-move-safely ()
  "Run `my/notes-check-root-move'; on an unexpected error keep the old root.
An error here must not stop Emacs from starting: every module loads
after this, and none would load at all."
  (condition-case err
      (my/notes-check-root-move)
    (error
     (let ((old (plist-get (my/notes--read-root-state) :root)))
       (when old (setq my-notes-dir old))
       ;; The report itself must not be what stops start-up either.
       (condition-case nil
           (my/notes-report
            'failed "Checking the notes folder failed"
            (list (format "Unexpected error: %s" (error-message-string err))
                  (format "Using %s for this session." my-notes-dir)))
         (error (message "MyPKS: checking the notes folder failed: %s; using %s"
                         (error-message-string err) my-notes-dir)))))))

(defun my/notes-delete-old-root ()
  "Move the PREVIOUS notes root to the trash, after a move to a new root.
Disabled until `my/notes-allow-delete-old-root' is turned on, and then
asked twice whatever `my/confirm-deletion' says: it removes every note."
  (interactive)
  (let* ((state (my/notes--read-root-state))
         (previous (plist-get state :previous)))
    (cond
     ((not my/notes-allow-delete-old-root)
      (message "Disabled.  Turn on `my/notes-allow-delete-old-root' in C-c n , to use it"))
     ((or (null previous) (not (file-directory-p previous)))
      (message "No previous notes root to delete"))
     ((my/notes--same-dir-p previous my-notes-dir)
      (message "The previous root is the current one; refusing"))
     ;; One inside the other: trashing the previous root would take the
     ;; current notes with it, or a part of them.  Not made by a move
     ;; (nested roots are refused there), but a state file edited or
     ;; restored by hand could say so (outside audits, 2026-10-24).
     ((or (file-in-directory-p my-notes-dir previous)
          (file-in-directory-p previous my-notes-dir))
      (message "The previous root %s and the current one %s lie inside one another; refusing"
               previous my-notes-dir))
     ((and (yes-or-no-p (format "Move the OLD notes root %s to the trash? " previous))
           (yes-or-no-p (format "Every note under %s goes to the trash.  Really? " previous)))
      (let ((delete-by-moving-to-trash t))
        (delete-directory previous t t))
      (my/notes--write-root-state (plist-get state :root) nil)
      (message "Moved %s to the trash" previous)))))

;; Reports about this machine's settings first: they say which settings
;; the rest of start-up uses.
(my/host--show-reports)

;; Must run before anything below derives a path from the root.
(my/notes--check-root-move-safely)

;; The variables every module has used so far, now derived.  Kept so
;; that modules work unchanged while they move to the functions above;
;; they follow the ROLE, not the key.  Set by `my/silos--derive-variables'
;; below, again whenever `my/silos' changes.
(defvar my-notes-journal nil
  "Directory of the journal silo (role `journal' in `my/silos').")

(defvar my-notes-pks nil
  "Directory of the default notes silo (role `notes' in `my/silos').")

(defvar my-notes-docu nil
  "Directory of the documentation silo (role `docs' in `my/silos').")

;; Capture file
(defvar my-journal-captures nil
  "Ideas capture file - thoughts and ideas worth developing later.
Use C-c n c i to add entries, C-c n c m to promote to full Denote note.")

;; JOURNAL METRICS: names shared by 205-notes.el and 405b-journal-metrics.el.
;; They live here so that the journal template does not depend on the
;; optional metrics module: 405b-journal-metrics.el can be deleted and the
;; journal generator still works.
(defvar my-journal-metrics-heading "Metryki"
  "Name of the schema 1 metrics headline.
No longer written: metrics are front-matter keywords as of schema 2.
The name is kept so that 405b-journal-metrics.el and 821-dashboards.el can
still recognise and convert the files that briefly used it.")

(defvar my-journal-schema-version 2
  "Value written as #+schema: into new notes.
  0  no keyword: pre-2026-08 journal, :well-being: in a drawer below the
     front matter, which Org never parsed as properties at all.
  1  metrics in a property drawer under a `my-journal-metrics-heading\='
     headline.  Short-lived; a second drawer in a file that already had
     one under * Uzupełnienie, which proved ambiguous in practice.
  2  metrics as front-matter keywords.  Current.
All three are readable; only 2 is written.")

;; Agenda scans every silo + captures file
(defvar my-tasks-agenda-dirs nil
  "Every enabled silo and the captures file: \"all notes\" for scans.")

(defun my/silos--derive-variables ()
  "Set the variables derived from `my/silos' and the root."
  (setq my-notes-journal (my/silo-dir-by-role 'journal)
        my-notes-pks (my/silo-dir-by-role 'notes)
        my-notes-docu (my/silo-dir-by-role 'docs)
        my-journal-captures (expand-file-name "captures.org" my-notes-journal)
        my-tasks-agenda-dirs (append (my/silo-dirs) (list my-journal-captures))))

(my/silos--derive-variables)

(defconst my/silos--dependency-symbols
  '(my/silos my-notes-journal my-notes-pks my-notes-docu my-journal-captures
    my-tasks-agenda-dirs my/silo-dir my/silo-dirs my/silo-keys
    my/silo-dir-by-role my/silo-by-role)
  "Symbols whose presence in an option's default makes it follow the silos.")

(defvar my/silos-changed-hook nil
  "Hook run after `my/silos' changed and was applied while Emacs runs.
For a module that keeps something derived from the silos outside an
option -- an option's default is recomputed without it.")

(defun my/silos-apply ()
  "Apply a changed `my/silos' at once.
Derived variables, Denote's hidden folders and every option whose
default is computed from the silos (unless set by hand) follow; then
`my/silos-changed-hook' runs.  No folder is created: a silo's folder
appears with its first note."
  (my/silos--derive-variables)
  (my/denote-update-excluded-regexp)
  (let ((recomputed (my/settings-reevaluate-dependents
                     my/silos--dependency-symbols)))
    (run-hooks 'my/silos-changed-hook)
    (message "Silos applied: %s%s"
             (mapconcat #'symbol-name (my/silo-keys) ", ")
             (if recomputed
                 (format "; recomputed %d dependent option(s)" (length recomputed))
               ""))))

;; Backup directories
(defvar my-notes-backups (my/notes-path ".backups/")
  "Backup directory for note files.")

(defvar my-notes-autosaves (my/notes-path ".autosaves/")
  "Autosave directory for note files.")

;; Emacs configuration directories
(defvar my-emacs-backups (my/var-file "backups/")
  "Backup directory for other files.")

(defvar my-emacs-autosaves (my/var-file "autosaves/")
  "Autosave directory for other files.")

;; TEXT WRAPPING: Fill column for normal notes
(defvar my-fill-column 95
  "Default text wrapping column for notes.
Notes tagged `:docu:' use `my/fill-column-docu' (510-visual-fill.el).

The unit is CHARACTERS of the buffer's default face, not pixels.  A
silo whose body font is proportional (see `my/font-silo-styles' in
503b-fonts.el) renders the same number narrower than a monospaced one,
so pks and docu at the same value do not produce the same column.
Raised from 80 for that reason.")

;; DENOTE KEYWORDS: Base list (Denote will add more automatically)
(defcustom my-denote-keywords
  '("journal" "docu" "wellbeing" "esej" "philosophy"
    "zettel" "osoba" "projekt" "lektura" "filozof"
    "skroty")
  "Keywords Denote offers before any note uses them.
Passed to `denote-known-keywords'.  With `denote-infer-keywords'
enabled, Denote also offers every keyword found in the file names of
existing notes, so the list matters mostly for a new notes folder.

A keyword added here is offered at once; a removed one stays offered
until the next start, and longer if a note still carries it."
  :type '(repeat (string :tag "Keyword"))
  :tag "Starting keywords"
  :group 'mypks-notes
  :set (lambda (symbol value)
         (set-default symbol value)
         (when (and (my/settings--live-p)
                    (boundp 'denote-known-keywords))
           (setq denote-known-keywords
                 (delete-dups (append value denote-known-keywords))))))

;; FOLDERS ARE CREATED WHEN SOMETHING GOES INTO THEM
;; -------------------------------------------------
;; At start-up only the notes folder itself and the backup and autosave
;; folders are created.  A silo's folder appears with its first note: a
;; new, empty notes folder -- a separate collection, kept apart from the
;; main one on disk like a second Obsidian vault -- stays empty until
;; something is written, instead of filling with journal/, pks/ and
;; docu/ it may never use.
;;
;; Three helpers make that safe for the modules:
;;   `my/notes--create-missing-directory'  on `before-save-hook': saving a
;;                                         file under the notes folder
;;                                         creates its folder (a new note,
;;                                         a capture, the first journal)
;;   `my/notes-ensure-directory-of'        for code writing a file without
;;                                         a buffer (`with-temp-file',
;;                                         `rename-file')
;;   `my/notes-files'                      lists a folder that may not
;;                                         exist yet, as empty; dot
;;                                         folders and dot files left out
;;   `my/notes-hidden-p'                   the same rule for one file
;; Denote creates the folder it is let-bound to by itself.

(defun my/notes-ensure-directories ()
  "Create the notes root and the backup and autosave folders if missing.
Silo folders are not created here; see the commentary above."
  (dolist (dir (list my-notes-dir
                     my-notes-backups
                     my-notes-autosaves
                     my-emacs-backups
                     my-emacs-autosaves))
    (unless (file-exists-p dir)
      (make-directory dir t))))

(my/notes-ensure-directories)

(defun my/notes-ensure-directory-of (file)
  "Create the folder FILE goes into, when FILE is under the notes folder.
Returns FILE.  Outside the notes folder nothing is created: Emacs's own
question about a missing folder stays where it is."
  (let ((dir (file-name-directory (expand-file-name file))))
    (when (and dir
               (not (file-directory-p dir))
               (file-in-directory-p dir (expand-file-name my-notes-dir)))
      (make-directory dir t)))
  file)

(defun my/notes--create-missing-directory ()
  "Before saving a file under the notes folder, create its folder if missing."
  (when buffer-file-name
    (my/notes-ensure-directory-of buffer-file-name)))

(add-hook 'before-save-hook #'my/notes--create-missing-directory)

;; DOT FOLDERS AND DOT FILES.  A folder whose name starts with a dot
;; is never part of the collection: .git, .backups, .autosaves, and
;; above all .snapshots (btrfs) and .stversions (Syncthing), which hold
;; whole old copies of the tree -- counted, they made 728,000 notes of a
;; few thousand, and every note a duplicate of itself.  A file whose
;; name starts with a dot is no note either: .#note.org is Emacs's lock
;; of note.org, a link to nowhere.  The rule is the convention, not a
;; list, so the next tool that keeps its state in a dot folder is left
;; out too.  Until 2026-10-28 nine modules walked the tree each in its
;; own way: five without the rule, two matching it against the whole
;; path (so a notes folder under ~/.local/share/ came out empty), two
;; right; they all use these now.

(defun my/notes--visible-name-p (file)
  "Non-nil when the last part of FILE does not start with a dot."
  (not (string-prefix-p "." (file-name-nondirectory (directory-file-name file)))))

(defun my/notes-files (dir regexp &optional recursive)
  "Return the files in DIR whose names match REGEXP, as absolute names.
With RECURSIVE, the files in its sub-folders too, except in folders
whose name starts with a dot; a file whose name starts with a dot is
never returned (see the commentary above).  Only the names below DIR
are tested, so DIR itself may be anywhere, ~/.local/share/notes/ too.
A folder that does not exist -- a silo without its first note -- has
no files, rather than signalling an error."
  (when (and dir (file-directory-p dir))
    (seq-filter #'my/notes--visible-name-p
                (if recursive
                    (directory-files-recursively dir regexp nil
                                                 #'my/notes--visible-name-p)
                  (directory-files dir t regexp)))))

(defun my/notes-hidden-p (file &optional root)
  "Non-nil when FILE lies in a dot folder, or is a dot file, below ROOT.
ROOT defaults to `my-notes-dir'; only the part of FILE below it is
tested, the rule of `my/notes-files' for one file.  A FILE outside ROOT
is tested whole."
  (let* ((root (file-name-as-directory (expand-file-name (or root my-notes-dir))))
         (file (expand-file-name file))
         (below (if (string-prefix-p root file) (substring file (length root)) file)))
    (seq-some (lambda (part) (string-prefix-p "." part))
              (split-string below "/" t))))

;; ============================================================
;; FILE HANDLING: Backups and autosaves
;; ============================================================

;; Separate backups and autosaves by location (notes vs other files).
;; Both alists hold REGEXPS matched against the absolute file name, so
;; the notes folder goes in expanded, with a slash, and quoted.  The
;; option itself may hold "~/notes" -- Customize saves what was typed --
;; and a key of "~/notes/" never matched "/home/<user>/notes/...": notes
;; were then backed up and autosaved under ~/.emacs.d/ instead.
(defun my/notes--root-regexp ()
  "Return a regexp matching file names under the notes folder."
  (concat "\\`" (regexp-quote (file-name-as-directory (expand-file-name my-notes-dir)))))

(setq backup-directory-alist
      `((,(my/notes--root-regexp) . ,my-notes-backups)
        (".*" . ,my-emacs-backups)))

(setq auto-save-file-name-transforms
      `((,(concat (my/notes--root-regexp) ".*") ,my-notes-autosaves t)
        (".*" ,my-emacs-autosaves t)))

;; Backup settings (keep more versions for safety)
(setq version-control t)
(setq kept-new-versions 10)
(setq kept-old-versions 5)
(setq delete-old-versions t)
(setq create-lockfiles nil)  ; Don't create .# lock files

;; A NOTE REWRITTEN FROM A TEMPORARY BUFFER: IN ONE STEP
;; -----------------------------------------------------
;; Commands that change notes Emacs is not visiting (renaming a keyword,
;; a citation key or an identifier across the notes, migrating front
;; matter) read the note into a temporary buffer, edit it there and
;; write it back.  `write-region' writes over the file in place: a write
;; cut short -- a full disk, a crash, the power -- leaves the note
;; truncated.  `my/write-region-atomically' writes the new text to a
;; temporary file next to the note and renames it over the note, which
;; the file system does in one step: afterwards the note is either the
;; old text or the new, whole.  Emacs has no such write of its own:
;; `file-precious-flag' does this for `save-buffer' only.

(defun my/write-region-atomically (file)
  "Replace FILE with the whole current buffer, in one step.
The text goes to a temporary file in FILE's folder, flushed to disk,
and is then renamed over FILE: a failure at any point before the rename
leaves FILE as it was, and the temporary file is removed.  FILE keeps
its permissions; a symbolic link stays a link and its target is
replaced.  The buffer is written as `write-region' writes it (same
coding system), without visiting FILE and without a message.

A hard link to FILE is not updated: the rename gives FILE a new inode.
Notes have no hard links."
  (let* ((target (file-truename (expand-file-name file)))
         (temp (make-temp-file (expand-file-name ".mypks-write-"
                                                 (file-name-directory target)))))
    (unwind-protect
        (progn
          ;; Flushed before the rename, so that after a crash the name
          ;; cannot point at text not yet on disk.
          (let ((write-region-inhibit-fsync nil))
            (write-region nil nil temp nil 'silent))
          (when (file-exists-p target)
            (set-file-modes temp (file-modes target)))
          (rename-file temp target t))
      (when (file-exists-p temp)
        (delete-file temp)))))

;; A LIST IN THE SETTINGS FOLDER THAT TWO MACHINES ADD TO
;; ------------------------------------------------------
;; The settings folder is shared through git.  A file of one entry per
;; line (the personal dictionary, the abbreviations of
;; 304-sentence-capitals.el) gets lines added on two machines between
;; two synchronisations; git's own `merge=union' driver
;; (gitattributes(5)) keeps the lines of both sides instead of stopping
;; with a conflict.  The attribute is written once, into .gitattributes
;; next to the file.

(defun my/git-merge-by-union (file &optional writer)
  "Make git merge FILE by keeping the lines of both sides (merge=union).
Creates or extends .gitattributes in the folder of FILE; WRITER, a
module name, goes into the comment that starts a new .gitattributes.  A
file name with whitespace would need quoting there and is left alone."
  (let* ((name (file-name-nondirectory file))
         (attributes (expand-file-name ".gitattributes" (file-name-directory file)))
         (line (format "%s merge=union" name)))
    (unless (or (string-match-p "[ \t]" name)
                (and (file-readable-p attributes)
                     (with-temp-buffer
                       (insert-file-contents attributes)
                       (re-search-forward
                        (concat "^" (regexp-quote line) "[ \t]*$") nil t))))
      (make-directory (file-name-directory attributes) t)
      (with-temp-buffer
        (if (file-readable-p attributes)
            (progn
              (insert-file-contents attributes)
              (goto-char (point-max))
              (unless (bolp) (insert "\n")))
          (insert (format "# Written by %s: lines added on two machines are both kept.\n"
                          (or writer "MyPKS"))))
        (insert line "\n")
        (my/write-region-atomically attributes)))))

;; ============================================================
;; BASIC EMACS SETTINGS
;; ============================================================

;; UTF-8 everywhere
(prefer-coding-system 'utf-8)
(set-default-coding-systems 'utf-8)
(set-terminal-coding-system 'utf-8)
(set-keyboard-coding-system 'utf-8)

;; Better defaults
(setq-default indent-tabs-mode nil)  ; Use spaces, not tabs
(setq-default tab-width 4)
(setq require-final-newline t)       ; Always end files with newline

;; ============================================================
;; RECENTF: Remember recent files
;; ============================================================

(use-package recentf
  :ensure nil
  :init
  (recentf-mode 1)
  :config
  (setq recentf-max-saved-items 100)
  (setq recentf-auto-cleanup 'never)
  (setq recentf-exclude `("\\.git/"
                          "COMMIT_EDITMSG"
                          "\\.elc$"
                          "/elpa/"
                          ;; The files of `my/var-directory' and
                          ;; `my/etc-directory' are no one's reading.
                          ,(concat "\\`" (regexp-quote (expand-file-name my/var-directory)))
                          ,(concat "\\`" (regexp-quote (expand-file-name my/etc-directory)))
                          "^/tmp/"
                          "^#.*#$"
                          "^\\.#")))

;; ============================================================
;; LOAD PREFER NEWER: Always load newest files
;; ============================================================

(setq load-prefer-newer t)

;; ============================================================
;; UI STATE: settings that must outlive a restart
;; ============================================================
;; A plist in one small file.  Used for choices made interactively --
;; the active theme, the base font size, the default text width --
;; which belong to the session rather than to the configuration.
;;
;; NOT `custom-set-variables', which would write custom.el.  That file
;; was emptied on purpose (see the note at its top) and reintroducing
;; machine-written settings there is how the theme became unfixable
;; the first time.  NOT the desktop either: this has to work when no
;; session is restored.
;;
;; Read once at startup, written on every change.  The file is tiny
;; and the writes are rare, so no batching is worth the complexity.

(defconst my/ui-state-file (expand-file-name "ui-state.el" my/host-directory)
  "File holding interactively chosen UI settings, per machine.
In hosts/<host>/, next to that machine's custom.el, so that a reinstall
finds them again.  Safe to delete: every reader falls back to a
compiled-in default.")

(defvar my/ui-state nil
  "Plist of persisted UI settings.  See `my/ui-state-file'.")

(defun my/ui-state-load ()
  "Read `my/ui-state-file' into `my/ui-state'.
Returns nil and leaves the state empty when the file is missing,
empty or corrupt.  A UI preference is never worth aborting init for."
  (setq my/ui-state
        (when (file-readable-p my/ui-state-file)
          (with-temp-buffer
            (insert-file-contents my/ui-state-file)
            (let ((data (ignore-errors (read (current-buffer)))))
              (and (listp data) data))))))

(my/ui-state-load)

(defun my/ui-state-get (key &optional default)
  "Return the stored value for KEY, or DEFAULT when there is none."
  (if (plist-member my/ui-state key)
      (plist-get my/ui-state key)
    default))

(defun my/ui-state-set (key value)
  "Store VALUE under KEY and write the state file."
  (setq my/ui-state (plist-put my/ui-state key value))
  (with-temp-file my/ui-state-file
    (insert ";; Written by Emacs.  Interactively chosen UI settings.\n")
    (prin1 my/ui-state (current-buffer))
    (insert "\n"))
  value)

;; ============================================================
;; NOTE KEYWORDS: reading and writing #+key: value front matter
;; ============================================================
;; Denote front matter is a run of `#+keyword:' lines at the top of the
;; file, and this configuration already uses it to carry per-note facts
;; (`#+schema:', `#+project:', `#+wellbeing:').  Per-note appearance
;; settings use the same channel, so a note that should be read wide or
;; large says so in the note itself and travels with it through
;; Syncthing, git and any other editor.
;;
;; Deliberately a regexp scan of the first few kilobytes rather than
;; `org-collect-keywords': these run from `org-mode-hook', before Org
;; has finished setting the buffer up, and must not depend on Org
;; internals being ready.  510-visual-fill.el already scans for
;; `#+filetags:' the same way.

(defconst my/note-front-matter-limit 4096
  "How far into a file to look for `#+keyword:' lines, in characters.")

(defconst my/note-front-matter-column 14
  "Column at which Denote aligns the values of its front matter.
Handed to `my/note-keyword-set' as COLUMN by a caller writing a keyword
into the front matter a reader sees, so that the new line stands with
`#+title:' and `#+identifier:' rather than beside them.  Without it a
value follows a single space, which is what the per-note appearance
settings have always written and what their notes still hold.")

(defun my/note-keyword (name)
  "Return the value of the file keyword NAME, or nil.
NAME is given without the `#+' and the colon, e.g. \"text_width\".
An empty value counts as absent."
  (save-excursion
    (goto-char (point-min))
    (when (re-search-forward
           (format "^#\\+%s:[ \t]*\\(.*\\)$" (regexp-quote name))
           (min (point-max) my/note-front-matter-limit) t)
      (let ((value (string-trim (match-string-no-properties 1))))
        (unless (string-empty-p value) value)))))

(defun my/note-keyword-number (name)
  "Return the value of file keyword NAME as a number, or nil.
Returns nil rather than signalling when the value is not a number, so
a typo in a note degrades to the default instead of breaking the
buffer."
  (when-let* ((value (my/note-keyword name)))
    (let ((n (string-to-number value)))
      ;; `string-to-number' returns 0 for junk, so an explicit 0 has to
      ;; be told apart from a failed parse.
      (if (and (= n 0) (not (string-match-p "\\`[+-]?0*\\(\\.0*\\)?\\'" value)))
          nil
        n))))

(defun my/note-keyword--line (name value &optional column)
  "Return the front-matter line for NAME and VALUE, without the newline.
With COLUMN, the value starts there; without it, one space after the
colon.  At least one space in either case: a keyword longer than COLUMN
must not end up welded to its value."
  (let* ((prefix (format "#+%s:" name))
         (pad (if column (max 1 (- column (length prefix))) 1)))
    (concat prefix (make-string pad ?\s) (format "%s" value))))

(defun my/note-keyword-set (name value &optional column)
  "Set file keyword NAME to VALUE in the current buffer.
Replaces an existing line, or inserts one after the last front-matter
keyword.  With COLUMN, the value is aligned there, the way Denote writes
its own front matter -- see `my/note-front-matter-column'.  Does not save
the buffer."
  (save-excursion
    (goto-char (point-min))
    (if (re-search-forward (format "^#\\+%s:.*$" (regexp-quote name))
                           (min (point-max) my/note-front-matter-limit) t)
        (replace-match (my/note-keyword--line name value column) t t)
      ;; No such line yet: walk the opening run of `#+keyword:' lines
      ;; and insert after it, so the new key joins the front matter
      ;; rather than landing in the prose.
      (goto-char (point-min))
      (let ((insert-at (point-min)))
        (while (looking-at "^#\\+[a-zA-Z_]+:")
          (forward-line 1)
          (setq insert-at (point)))
        (goto-char insert-at)
        (insert (my/note-keyword--line name value column) "\n")))))

(defun my/note-keyword-remove (name)
  "Remove the line defining file keyword NAME in the current buffer.
Returns non-nil when a line was removed.  Not the same as setting an
empty value: `my/note-keyword' reads an empty value as absent, but the
line would stay in the file, in every diff and in anything reading the
front matter by eye.  Does not save the buffer."
  (save-excursion
    (goto-char (point-min))
    (when (re-search-forward (format "^#\\+%s:.*\n?" (regexp-quote name))
                             (min (point-max) my/note-front-matter-limit) t)
      (replace-match "")
      t)))

;; THE LANGUAGE OF A NOTE: A TWO-LETTER CODE
;; -----------------------------------------
;; Org reads `#+language:' as the note's language for export -- its
;; words ("Contents", "Figure"), the citation locale of citeproc, the
;; hyphenation of LaTeX -- and expects a code: "pl", "en".  Languages
;; reach notes under other names: BibLaTeX's langid as a bibliographic
;; note's template fills it ("polish", "ngerman"), Zotero's Language
;; field ("pol", "Polish", "pl-PL", "polski").  With such a name Org
;; finds no translation and citeproc falls back to en-US.
;; `my/language-code' turns any of them into the code; the names Org's
;; LaTeX export knows (`org-latex-language-alist': babel, polyglossia and
;; English names of about 90 languages) are read from there, the few
;; others from `my/language--other-names'.

(defconst my/language--other-names
  '(;; ISO 639-2, as library catalogues and Zotero's Language field have it.
    ("pol" . "pl") ("eng" . "en") ("ger" . "de") ("deu" . "de")
    ("fre" . "fr") ("fra" . "fr") ("ita" . "it") ("spa" . "es")
    ("rus" . "ru") ("ukr" . "uk") ("cze" . "cs") ("ces" . "cs")
    ("lat" . "la") ("grc" . "el") ("gre" . "el") ("ell" . "el")
    ("por" . "pt") ("dut" . "nl") ("nld" . "nl")
    ;; The names of languages in Polish and in the languages themselves.
    ("polski" . "pl") ("angielski" . "en") ("niemiecki" . "de")
    ("francuski" . "fr") ("włoski" . "it") ("hiszpański" . "es")
    ("rosyjski" . "ru") ("ukraiński" . "uk") ("czeski" . "cs")
    ("łaciński" . "la") ("łacina" . "la") ("grecki" . "el")
    ("deutsch" . "de") ("français" . "fr") ("italiano" . "it")
    ("español" . "es") ("русский" . "ru") ("українська" . "uk")
    ("čeština" . "cs"))
  "Names of languages Org's table lacks, lower case, with their codes.")

(defvar org-latex-language-alist)

(defun my/language-code (value)
  "Return the two-letter language code for VALUE, or nil.
VALUE may be a code with or without a region (\"pl\", \"pl-PL\",
\"pl_PL\", \"en-GB\": the language part, lower case), an ISO 639-2 code
(\"pol\"), a babel or polyglossia name (\"polish\", \"ngerman\"), an
English name (\"Polish\") or a name in Polish or in the language itself
(\"polski\", \"Deutsch\").  Nil for anything else, and for an empty
VALUE: the caller keeps what it had."
  (let ((name (downcase (string-trim (or value "")))))
    (cond
     ((string-empty-p name) nil)
     ((string-match "\\`\\([a-z][a-z]\\)\\(?:[-_][a-z0-9]+\\)*\\'" name)
      (match-string 1 name))
     ((cdr (assoc name my/language--other-names)))
     ((and (require 'ox-latex nil t) (boundp 'org-latex-language-alist))
      (seq-some (lambda (entry)
                  (let ((props (cdr entry)))
                    (when (member name (mapcar #'downcase
                                               (delq nil (list (plist-get props :babel)
                                                               (plist-get props :babel-ini-alt)
                                                               (plist-get props :polyglossia)
                                                               (plist-get props :lang-name)))))
                      (substring (car entry) 0 2))))
                org-latex-language-alist)))))

;; ============================================================
;; A MODULE'S OWN SWITCH: ITS KEYS
;; ============================================================
;; A module that can be turned on and off while Emacs runs has a global
;; minor mode, `my/<name>-mode' -- a switch with a function that runs at
;; every change of position.  Everything the module does by itself
;; (keys, menu entries, hooks, timers) is started when the switch goes
;; on and undone when it goes off; its commands stay defined either way,
;; since Emacs cannot unload code reliably.  The switch is an option, so
;; Customize saves its position in this machine's custom.el.  Rule 12 of
;; the module contract (function_helper.org, #module-contract-rules).
;;
;; Keys are the one part every such module shares, so the helper is
;; here; menu entries go through `my/transient-entries' (212-transient.el).

(defun my/module-keys (on bindings)
  "Bind BINDINGS globally when ON is non-nil, release them otherwise.
BINDINGS is a list of (KEY . COMMAND), KEY a string for `kbd'.  A key
is released only while it still runs COMMAND: if something else has
been bound there since, that binding is left alone."
  (dolist (binding bindings)
    (let ((key (kbd (car binding)))
          (command (cdr binding)))
      (if on
          (global-set-key key command)
        (when (eq (global-key-binding key) command)
          (global-unset-key key))))))

;; ============================================================
;; THE LOADER: WHICH MODULES THIS MACHINE LOADS
;; ============================================================
;; init.el names every module once, in load order, and hands the list
;; to `my/modules-load'.  Each module says about itself, in its header
;; (read with lisp-mnt, Emacs's own reader of library headers, without
;; loading the file):
;;
;;   ;; MyPKS-Requires: 205-notes 227-denote-identifiers   modules it needs
;;   ;; MyPKS-Optional: yes                               may be left out
;;   ;; MyPKS-Switch: my/readwise-mode                    its on/off switch
;;   ;; MyPKS-Provides: spelling                          a slot it fills
;;
;; A SLOT is a place one module fills and another could fill instead
;; (spell checking: 303-spelling with flyspell, or a module built on
;; jinx), as Doom's completion modules are alternatives.  Two modules
;; providing one slot are never loaded together: at start-up the first
;; in init.el's order loads and the other is left out and reported;
;; turning one on with `my/modules-toggle' turns the other off, after a
;; question.  The pre-commit check `loader' allows at most one module
;; per slot to start on a new machine (the others say MyPKS-Default:
;; off).
;;
;; For each module in the list:
;;   - core (Optional: no): loaded, and an error stops start-up as
;;     before -- the configuration cannot work without it;
;;   - optional, listed in `my/modules-off': not loaded;
;;   - optional, needing a module that is not loaded at this start
;;     (turned off, missing, or itself left out): not loaded, and
;;     reported;
;;   - optional otherwise: loaded, and an error inside it is caught,
;;     reported after start-up, and start-up goes on with the next
;;     module -- one broken module no longer leaves Emacs half started.
;;
;; `my/modules-off' is an option, so it is saved in this machine's
;; custom.el, which this file has read before init.el calls the loader.
;; `my/modules-toggle' (C-c n , m) changes it with the dependencies
;; checked, and turns a module's switch at once where it has one.
;;
;; MyPKS-Requires is what a module uses while it runs, not what must be
;; loaded before it: 208-keybindings needs the menus of 212-transient,
;; which loads later.  So the loader first decides which modules this
;; start loads at all (`my/modules--plan'), then loads them in the order
;; of init.el.

(require 'lisp-mnt)

(defcustom my/modules-off nil
  "Optional modules not loaded on this machine, by file name without .el.
For example (\"424-readwise\" \"443-drill\").  Takes effect at the next
start; `my/modules-toggle' (C-c n , m) also checks what depends on
what, and turns a module's switch at once where it has one.  Core
modules cannot be turned off."
  :type '(repeat string)
  :tag "Modules turned off on this machine"
  :set #'my/settings-set-needs-restart
  :group 'mypks)

(defconst my/modules-directory
  (file-name-as-directory (locate-user-emacs-file "modules/"))
  "Folder of the modules.")

(defvar my/modules-order nil
  "Every module init.el names, in load order: what `my/modules-load' got.")

(defvar my/modules-loaded nil
  "Modules loaded this session, in load order.")

(defvar my/modules--skipped nil
  "Modules not loaded this session: alist of (NAME . REASON).
REASON is `off', (needs . MODULES), (slot SLOT . HOLDER) or
\(failed . MESSAGE).")

(defvar my/modules--info-cache (make-hash-table :test #'equal)
  "NAME -> plist read from the module's header.")

(defun my/module-file (name)
  "Return the file of module NAME, or nil when there is none.
Modules live in a folder per group of MODULES.org
\(modules/200-foundation/205-notes.el, since 2026-10-26c); a file
directly in modules/ is found too."
  (let ((flat (expand-file-name (concat name ".el") my/modules-directory)))
    (if (file-readable-p flat)
        flat
      (car (file-expand-wildcards
            (expand-file-name (concat "*/" name ".el") my/modules-directory))))))

(defun my/module-info (name)
  "Return what the header of module NAME says, as a plist.
:summary (the first line's description), :requires (list of module
names), :optional (non-nil when it may be left out), :switch (the symbol
of its switch, or nil), :provides (list of the slots it fills), :file.
Nil when there is no such file."
  (or (gethash name my/modules--info-cache)
      (let ((file (my/module-file name)))
        (when (and file (file-readable-p file))
          (puthash name
                   (with-temp-buffer
                     ;; The header is at the top; the rest of the file is
                     ;; not read.
                     (insert-file-contents file nil 0 4000)
                     (let ((requires (lm-header "MyPKS-Requires"))
                           (switch (lm-header "MyPKS-Switch"))
                           (provides (lm-header "MyPKS-Provides")))
                       (list :file file
                             :summary (lm-summary)
                             :requires (and requires (split-string requires))
                             :optional (equal (lm-header "MyPKS-Optional") "yes")
                             :switch (and switch (not (string-empty-p switch))
                                          (intern switch))
                             :provides (and provides (split-string provides)))))
                   my/modules--info-cache)))))

(defun my/modules--plan (names)
  "Return the modules among NAMES this start leaves out: alist (NAME . REASON).
Optional modules in `my/modules-off', modules without a file, a module
providing a slot an earlier module of NAMES already fills (see the
commentary above), and, repeatedly, optional modules needing one of
those or one not in NAMES at all.  Core modules are never left out
here: a core module that cannot load stops start-up when it is loaded."
  (let ((out nil) (changed t))
    (dolist (name names)
      (let ((info (my/module-info name)))
        (cond ((null info) (push (cons name '(failed . "no such file")) out))
              ((and (plist-get info :optional) (member name my/modules-off))
               (push (cons name 'off) out)))))
    ;; One module per slot: the first in NAMES that is not left out.
    (let ((holders nil))
      (dolist (name names)
        (unless (assoc name out)
          (dolist (slot (plist-get (my/module-info name) :provides))
            (let ((holder (cdr (assoc slot holders))))
              (cond ((null holder) (push (cons slot name) holders))
                    ((plist-get (my/module-info name) :optional)
                     (unless (assoc name out)
                       (push (cons name (cons 'slot (cons slot holder))) out)))))))))
    (while changed
      (setq changed nil)
      (dolist (name names)
        (let ((info (my/module-info name)))
          (when (and info (plist-get info :optional) (not (assoc name out)))
            (let ((missing (seq-filter (lambda (r) (or (assoc r out)
                                                       (not (member r names))))
                                       (plist-get info :requires))))
              (when missing
                (push (cons name (cons 'needs missing)) out)
                (setq changed t)))))))
    out))

(defun my/modules--load-one (name &optional left-out)
  "Load module NAME as `my/modules-load' describes; record the outcome.
LEFT-OUT is the plan of `my/modules--plan' at start-up.  Without it
\(loading a module later, from `my/modules-toggle'), every module NAME
requires must already be loaded."
  (let* ((info (my/module-info name))
         (planned (cdr (assoc name left-out)))
         (missing (and (not left-out)
                       (seq-remove (lambda (m) (member m my/modules-loaded))
                                   (plist-get info :requires)))))
    (cond
     (planned
      (my/modules--skip name planned))
     ((null info)
      (my/modules--skip name '(failed . "no such file")))
     ((not (plist-get info :optional))
      ;; Core: loaded as before; an error stops start-up.
      (load (plist-get info :file) nil t)
      (my/modules--loaded name))
     ((member name my/modules-off)
      (my/modules--skip name 'off))
     (missing
      (my/modules--skip name (cons 'needs missing)))
     (t
      (condition-case-unless-debug err
          (progn
            (load (plist-get info :file) nil t)
            (my/modules--loaded name))
        (error
         (my/modules--skip name (cons 'failed (error-message-string err)))))))))

(defun my/modules--loaded (name)
  "Record that NAME is loaded, last in load order; forget an earlier skip."
  (setq my/modules--skipped (assoc-delete-all name my/modules--skipped))
  (setq my/modules-loaded (append my/modules-loaded (list name))))

(defun my/modules--skip (name reason)
  "Record that NAME was not loaded, for REASON."
  (setq my/modules--skipped
        (append (assoc-delete-all name my/modules--skipped)
                (list (cons name reason)))))

(defconst my/modules-renamed
  '(("01b-frame-chrome" . "501b-frame-bars")   ; 2026-10-25zf
    ;; 2026-10-25zg: the menu merged into 417-bibliography.  Dropped,
    ;; not renamed: what it held is part of citing now, and 417c-zotero
    ;; holds what was always on.
    ("18-zotero-transient")
    ;; 2026-10-26c: every module into the folder of its group, its
    ;; number led by the group's digit (MODULES.org, The move).
    ("00-core" . "000-core")
    ("01-ui" . "101-ui")
    ("01b-frame-bars" . "501b-frame-bars")
    ("02-editing" . "102-editing")
    ("02b-bold-marker" . "302b-bold-marker")
    ("03-spelling" . "303-spelling")
    ("03b-fonts" . "503b-fonts")
    ("04-denote" . "204-denote")
    ("05-notes" . "205-notes")
    ("05b-journal-metrics" . "405b-journal-metrics")
    ("06-capture" . "306-capture")
    ("07-git" . "207-git")
    ("08-keybindings" . "208-keybindings")
    ("09-theme" . "509-theme")
    ("10-visual-fill" . "510-visual-fill")
    ("11-org-appearance" . "511-org-appearance")
    ("12-transient" . "212-transient")
    ("13-centered-writing" . "313-centered-writing")
    ("14-typing-analytics" . "114-typing-analytics")
    ("15-workspace" . "815-workspace")
    ("16-org-export" . "716-org-export")
    ("17-bibliography" . "417-bibliography")
    ("17b-document-viewers" . "117b-document-viewers")
    ("17c-zotero" . "417c-zotero")
    ("19-philosophy-notes" . "419-philosophy-notes")
    ("20-transclusion" . "420-transclusion")
    ("21-dashboards" . "821-dashboards")
    ("22-zettelkasten" . "422-zettelkasten")
    ("23-fixed-tabs" . "323-fixed-tabs")
    ("24-readwise" . "424-readwise")
    ("25-inbox-review" . "425-inbox-review")
    ("26-maintenance" . "826-maintenance")
    ("26b-maintenance-repairs" . "826b-maintenance-repairs")
    ("27-denote-identifiers" . "227-denote-identifiers")
    ("28-writing-projects" . "428-writing-projects")
    ("29-writing-export" . "729-writing-export")
    ("30-link-tooltips" . "630-link-tooltips")
    ("31-org-images" . "331-org-images")
    ("32-web-links" . "332-web-links")
    ("33-denote-hubs" . "333-denote-hubs")
    ("34-appearance" . "534-appearance")
    ("35-journal-gaps" . "835-journal-gaps")
    ("36-notes-stats" . "836-notes-stats")
    ("37-tasks" . "437-tasks")
    ("38-habits" . "438-habits")
    ("39-project-git" . "439-project-git")
    ("40-markdown" . "440-markdown")
    ("41-notes-search" . "341-notes-search")
    ("42-obsidian-import" . "442-obsidian-import")
    ("43-drill" . "443-drill")
    ("44-image-display" . "644-image-display")
    ("45-standard-pages" . "645-standard-pages")
    ("46-blog" . "746-blog")
    ("47-repo-docs" . "747-repo-docs")
    ("48-settings-tools" . "148-settings-tools")
    ("49-packages" . "149-packages")
    ("50-cite-preview" . "450-cite-preview"))
  "Modules renamed or removed: alist of (OLD . NEW), NEW nil for removed.
A machine's `my/modules-off' names modules by file name, so a module
that is renamed would come back on there, and one merged into another
would turn nothing off.  `my/modules-load' reads the list through this
table at every start: OLD stands for NEW, and a removed name is
dropped.  The saved setting is rewritten the next time it is saved
\(`my/modules-toggle').  A rename never takes an entry out: a machine
may start a version written before it.")

(defun my/modules--renamed-off (names)
  "Return NAMES with the renames of `my/modules-renamed' applied.
A chain of renames is followed to its end; a removed name is dropped,
and so is a second entry for one module."
  (let ((out nil))
    (dolist (name names)
      (let ((seen nil))
        (while (and name (assoc name my/modules-renamed) (not (member name seen)))
          (push name seen)
          (setq name (cdr (assoc name my/modules-renamed)))))
      (when (and name (not (member name out)))
        (push name out)))
    (nreverse out)))

(defun my/modules-load (names)
  "Load the modules NAMES, in this order; see the commentary above.
000-core.el, which defines this, counts as loaded.  `my/modules-off' is
first read through `my/modules-renamed'."
  (setq my/modules-off (my/modules--renamed-off my/modules-off))
  (setq my/modules-order (cons "000-core" names))
  (unless (member "000-core" my/modules-loaded)
    (my/modules--loaded "000-core"))
  ;; A non-nil plan marks the start-up path in `my/modules--load-one',
  ;; hence the placeholder entry when nothing is left out.
  (let ((left-out (or (my/modules--plan names) '((nil . nil)))))
    (dolist (name names)
      (my/modules--load-one name left-out))))

(defun my/modules--skip-line (entry)
  "Return a line describing the skipped module ENTRY, (NAME . REASON)."
  (let ((name (car entry)) (reason (cdr entry)))
    (pcase reason
      ('off (format "%s: turned off on this machine" name))
      (`(needs . ,missing) (format "%s: not loaded, needs %s, which was not loaded"
                                   name (string-join missing ", ")))
      (`(slot ,slot . ,holder)
       (format "%s: not loaded, provides %s, which %s already provides -- turn one off (C-c n , m)"
               name slot holder))
      (`(failed . ,msg) (format "%s: FAILED while loading -- %s" name msg)))))

(defun my/modules--warn ()
  "After start-up, say how many modules loaded; warn about those that failed.
A module turned off on purpose is counted, not warned about.  The
modules themselves load without a \"Loading ...\" line each (only
000-core.el, loaded by init.el, shows one), so this line in *Messages*
is where a start says what it loaded (asked 2026-10-22)."
  (message "Modules: %d loaded, %d off on this machine, %d not loaded -- C-c n , m lists them"
           (length my/modules-loaded)
           (seq-count (lambda (e) (eq (cdr e) 'off)) my/modules--skipped)
           (seq-count (lambda (e) (not (eq (cdr e) 'off))) my/modules--skipped))
  (let ((problems (seq-remove (lambda (e) (eq (cdr e) 'off)) my/modules--skipped)))
    (when problems
      (display-warning
       'modules
       (concat "Modules not loaded:\n\n"
               (mapconcat #'my/modules--skip-line problems "\n")
               "\n\nThe rest of the configuration is loaded.  A failed module: the "
               "error above, and *Messages*; start Emacs with --debug-init for a "
               "backtrace.  C-c n , m lists every module.")
       :warning))))

(add-hook 'emacs-startup-hook #'my/modules--warn)

;; TURNING MODULES ON AND OFF (C-c n , m)

(defun my/modules--dependants (name names)
  "Return the modules among NAMES that require NAME, directly or not."
  (let ((found nil) (todo (list name)))
    (while todo
      (let ((current (pop todo)))
        (dolist (other names)
          (when (and (not (member other found))
                     (member current (plist-get (my/module-info other) :requires)))
            (push other found)
            (push other todo)))))
    (nreverse found)))

(defun my/modules--requirements (name)
  "Return every module NAME requires, directly or not."
  (let ((found nil) (todo (plist-get (my/module-info name) :requires)))
    (while todo
      (let ((current (pop todo)))
        (unless (member current found)
          (push current found)
          (setq todo (append todo (plist-get (my/module-info current) :requires))))))
    (nreverse found)))

(defun my/modules--state (name)
  "Return a short description of NAME's state on this machine."
  (let* ((info (my/module-info name))
         (switch (plist-get info :switch))
         (skipped (cdr (assoc name my/modules--skipped)))
         (loaded (member name my/modules-loaded)))
    (cond
     ((not (plist-get info :optional)) "core")
     ((and (member name my/modules-off) loaded) "off from the next start")
     ((member name my/modules-off) "off")
     ((consp skipped) (pcase (car skipped)
                        ('needs "not loaded: needs a module that is off")
                        ('slot (format "not loaded: %s is %s's" (cadr skipped) (cddr skipped)))
                        (_ "FAILED at start-up")))
     ((not loaded) "on from the next start")
     ((and switch (boundp switch) (not (symbol-value switch))) "loaded, switched off")
     (t "on"))))

(defun my/modules--on-p (name)
  "Non-nil when NAME is on: not turned off, not left out for want of a
module it needs, and its switch, if loaded, on.  What choosing NAME in
`my/modules-toggle' turns off; anything else it turns on."
  (let ((switch (plist-get (my/module-info name) :switch))
        (skipped (cdr (assoc name my/modules--skipped))))
    (and (not (member name my/modules-off))
         (not (memq (car-safe skipped) '(needs slot)))
         (not (and switch (boundp switch) (member name my/modules-loaded)
                   (not (symbol-value switch)))))))

(defun my/modules--slot-rivals (name names)
  "Return the modules among NAMES, on now, that fill a slot NAME provides."
  (let ((slots (plist-get (my/module-info name) :provides)))
    (and slots
         (seq-filter (lambda (other)
                       (and (not (equal other name))
                            (my/modules--on-p other)
                            (seq-intersection slots (plist-get (my/module-info other) :provides))))
                     names))))

(defun my/modules--set-off (names off)
  "Add NAMES to `my/modules-off' when OFF, else remove them; save it."
  (let ((value (if off
                   (seq-uniq (append my/modules-off names))
                 (seq-remove (lambda (n) (member n names)) my/modules-off))))
    ;; Bound so that the setter's "takes effect at the next start" is
    ;; not shown: the command says what happens itself.
    (let ((load-file-name "my/modules-toggle"))
      (customize-save-variable 'my/modules-off value))))

(defun my/modules--switch (name on)
  "Turn the switch of NAME on or off now, if it has one and is loaded.
Turning it on also saves it on, in case it was saved off in Customize."
  (let ((switch (plist-get (my/module-info name) :switch)))
    (when (and switch (fboundp switch) (member name my/modules-loaded))
      (funcall switch (if on 1 -1))
      (when (and on (get switch 'saved-value)
                 (not (eval (car (get switch 'saved-value)) t)))
        (customize-save-variable switch t)))))

(defun my/modules-toggle (name)
  "Turn the optional module NAME on or off on this machine.
Turning off a module others need offers to turn those off too; turning
one on turns on what it needs.  Saved in `my/modules-off', in this
machine's settings.  A module with a switch changes at once; one without
changes at the next start.  A module turned on that is not loaded can
be loaded at once."
  (interactive
   (let* ((names (seq-remove (lambda (n) (equal n "000-core")) my/modules-order))
          (table (mapcar (lambda (n)
                           (cons (format "%-24s %-26s %s" n (my/modules--state n)
                                         (or (plist-get (my/module-info n) :summary) ""))
                                 n))
                         names))
          (choice (completing-read "Module (on/off on this machine): " table nil t)))
     (list (cdr (assoc choice table)))))
  (let* ((info (my/module-info name))
         (names my/modules-order))
    (unless (plist-get info :optional)
      (user-error "%s is a core module and cannot be turned off" name))
    (if (my/modules--on-p name)
        ;; ---- turning off
        (let* ((dependants (seq-filter (lambda (d) (not (member d my/modules-off)))
                                       (my/modules--dependants name names)))
               (core-dependants (seq-remove (lambda (d) (plist-get (my/module-info d) :optional))
                                            dependants)))
          (when core-dependants
            (user-error "%s is needed by the core module %s" name
                        (string-join core-dependants ", ")))
          (when (and dependants
                     (not (yes-or-no-p (format "%s is needed by %s.  Turn %s off? "
                                               name (string-join dependants ", ")
                                               (if (cdr dependants) "all of them" "both")))))
            (user-error "Nothing changed"))
          (let ((all (cons name dependants)))
            (my/modules--set-off all t)
            (dolist (n all) (my/modules--switch n nil))
            (message "Off on this machine: %s.  %s"
                     (string-join all ", ")
                     (if (seq-every-p (lambda (n) (plist-get (my/module-info n) :switch)) all)
                         "Switched off now; not loaded from the next start."
                       "Gone from the next start; modules with a switch are off now."))))
      ;; ---- turning on
      ;; A module filling the same slot is turned off first, with what
      ;; needs it (`my/modules--slot-rivals').
      (let ((rivals (my/modules--slot-rivals name names)))
        (when rivals
          (unless (yes-or-no-p (format "%s fills the same place as %s.  Turn %s off? "
                                       name (string-join rivals ", ")
                                       (string-join rivals ", ")))
            (user-error "Nothing changed"))
          (dolist (rival rivals)
            (my/modules-toggle rival))
          ;; Its slot is free now: no longer "left out for the slot".
          (when (eq (car-safe (cdr (assoc name my/modules--skipped))) 'slot)
            (setq my/modules--skipped (assoc-delete-all name my/modules--skipped)))))
      ;; Every requirement that is off, or not loaded -- also one left
      ;; out at start-up only because it needed another module that was
      ;; off.
      (let* ((needed (seq-filter (lambda (r) (or (member r my/modules-off)
                                                 (not (member r my/modules-loaded))))
                                 (my/modules--requirements name)))
             (all (append needed (list name))))
        (my/modules--set-off all nil)
        (dolist (n all) (my/modules--switch n t))
        (let ((unloaded (seq-remove (lambda (n) (member n my/modules-loaded))
                                    ;; In load order, so a requirement loads first.
                                    (seq-filter (lambda (n) (member n all)) names))))
          (if (and unloaded
                   (y-or-n-p (format "Load %s now (y), or from the next start (n)? "
                                     (string-join unloaded ", "))))
              (progn
                (dolist (n unloaded) (my/modules--load-one n))
                (let ((failed (seq-filter (lambda (e) (member (car e) unloaded))
                                          my/modules--skipped)))
                  (if failed
                      (message "%s" (mapconcat #'my/modules--skip-line failed "; "))
                    (message "On and loaded: %s.  What a module does only at start-up follows at the next start."
                             (string-join unloaded ", ")))))
            (message "On on this machine: %s%s" (string-join all ", ")
                     (if unloaded " (loaded from the next start)" ""))))))))

;; ============================================================
;; DOWNLOADS CHECKED AGAINST A KNOWN DIGEST
;; ============================================================
;; A theme or tool downloaded by a module is checked against the
;; SHA-256 recorded with its URL before anything is unpacked.  HTTPS
;; only says the file came from that server; the digest says it is the
;; file that was looked at when the URL was pinned -- a changed release
;; or a replaced archive stops the install instead of changing the
;; site unseen.  Used by 746-blog.el and 747-repo-docs.el.

(defun my/file-sha256 (file)
  "Return the SHA-256 of the bytes of FILE, in lower-case hex."
  (with-temp-buffer
    (set-buffer-multibyte nil)
    (insert-file-contents-literally file)
    (secure-hash 'sha256 (current-buffer))))

(defun my/check-sha256 (file expected what)
  "Signal an error unless the SHA-256 of FILE is EXPECTED.
WHAT names the download in the message.  EXPECTED nil means no digest
is recorded: nothing is checked and nil is returned; otherwise t."
  (when expected
    (let ((actual (my/file-sha256 file)))
      (unless (string= (downcase expected) actual)
        (error "%s: SHA-256 is %s, expected %s -- not unpacked"
               what actual (downcase expected))))
    t))

;; ============================================================
;; A HUGO SERVER THAT STOPPED
;; ============================================================
;; 746-blog.el and 747-repo-docs.el start `hugo server' with
;; `make-process'.  A server whose first build fails exits within a
;; second, with the reason in its buffer, and until 2026-10-28 nothing
;; read that buffer: Emacs said "starting on http://localhost:1315/"
;; and the browser said the connection was refused (the owner's docs
;; site, a relref Hugo could not resolve).  The sentinel of each server
;; now says what Hugo said.
;;
;; Only a server that stopped by itself is reported.  Until 2026-11-22
;; every end was: `delete-process' kills the server with SIGKILL, which
;; the sentinel saw as "exit 9", so turning the blog off, `s' in its
;; menu or a theme reinstalled raised a warning -- with the deprecation
;; lines of an earlier run of the same buffer as if they were the
;; reason.  A stop asked for goes through `my/hugo-server-stop', which
;; marks the process first; a server whose buffer was killed was closed
;; by hand too.  Each start empties the buffer (`my/hugo-server-buffer'),
;; so the lines quoted are those of the run that stopped.

(defun my/hugo-escape-shortcodes (text)
  "Return TEXT with every Hugo shortcode call escaped, to show as written.
Hugo runs shortcodes anywhere in a page, in code too: a document that
writes about one -- `{{< relref \"x\" >}}' as an example -- fails the
build when the page is unknown, or shows its output.  Hugo's escape,
{{</* ... */>}}, prints the call as it was written; one already escaped
stays so.  Used by 746-blog.el for code and verbatim text, and by
747-repo-docs.el for whole documents."
  (replace-regexp-in-string
   "{{\\([<%]\\)\\(?:/\\*\\)?\\(.*?\\)\\(?:\\*/\\)?\\([>%]\\)}}" "{{\\1/*\\2*/\\3}}"
   text t))

;; ONE ANCHOR PER HEADING.  ox-hugo makes a heading's anchor from its
;; title alone, so two headings "Installation" of one note get the same
;; one, and an entry of the table of contents leads to the first of them.
;; The exporters of 746-blog.el and 747-repo-docs.el bind
;; `org-hugo-anchor-functions' to the list below.

(defvar my/hugo--anchor-tables (make-hash-table :test #'eq :weakness 'key)
  "Parse tree of an export -> hash table of its headings' anchors.")

(defvar org-hugo-anchor-functions)

(defun my/hugo--anchor-table (tree info functions)
  "Return heading -> anchor for every heading of TREE, each anchor once.
The anchor is what the first of FUNCTIONS to answer makes of a heading
\(`org-hugo-anchor-functions'), INFO being the export's plist.  A repeated
one gets -1, -2, ... in the order of the page, as on GitHub; the first
keeps its own, so links to it from elsewhere still hold."
  (let ((table (make-hash-table :test #'eq))
        (names (make-hash-table :test #'eq))
        (used (make-hash-table :test #'equal))
        (headings (org-element-map tree 'headline #'identity)))
    (dolist (heading headings)
      (let ((name (or (seq-some (lambda (fn) (funcall fn heading info)) functions) "")))
        (puthash heading name names)
        ;; Every anchor as made is taken from the start: a repeated
        ;; "x" must not become the "x-1" of a heading further down.
        (puthash name nil used)))
    (dolist (heading headings)
      (let* ((name (gethash heading names))
             (unique name)
             (n 0))
        (when (gethash name used)
          (while (progn
                   (setq n (1+ n)
                         unique (format "%s-%d" name n))
                   (not (eq (gethash unique used 'free) 'free)))))
        (puthash unique t used)
        (puthash heading unique table)))
    table))

(defun my/hugo-unique-anchor-functions ()
  "Return `org-hugo-anchor-functions' with one in front that repeats no anchor.
For a `let' around an ox-hugo export, after ox-hugo is loaded.  A heading
that is not of the exported tree is left to ox-hugo's own functions."
  (let ((functions org-hugo-anchor-functions))
    (cons (lambda (heading info)
            (when-let* ((tree (plist-get info :parse-tree)))
              (gethash heading
                       (or (gethash tree my/hugo--anchor-tables)
                           (puthash tree (my/hugo--anchor-table tree info functions)
                                    my/hugo--anchor-tables)))))
          functions)))

;; MACROS THAT RUN CODE, IN EXPORTS NOBODY STARTED.  Org evaluates a
;; macro defined as `#+macro: name (eval ...)' at every export, and
;; `org-export-use-babel' does not reach it.  The exports of 746-blog
;; and 747-repo-docs start on their own, and notes also arrive from
;; outside -- a Readwise highlight is someone else's text, and a line
;; `#+macro:' inside its quote block is a macro to Org.  So they bind
;; `my/org-export-block-eval-macros', and while it is non-nil the value
;; of such a macro is taken as plain text: the page shows the
;; definition, nothing runs.  Every definition -- the note's, an
;; included file's, a #+SETUPFILE's, the global ones -- passes through
;; `org-macro--set-templates', which is where Org turns "(eval" into
;; code (Org 9.6 to 9.7).  An internal function: test-safety runs a
;; real macro, so a rename in Org fails that test instead of letting
;; code through.  Not Emacs's `eval' in .dir-locals.el, which is no
;; macro and which an export never reads.  Since 2026-10-29.

(defvar my/org-export-block-eval-macros nil
  "Non-nil: `#+macro:' values of the form (eval ...) are kept as text.
Bound by the exporters of 746-blog.el and 747-repo-docs.el.")

(defun my/org-macro--disarm-eval (templates)
  "Return TEMPLATES with every (eval ...) value turned into plain text.
TEMPLATES is the argument list of `org-macro--set-templates'."
  (if (not my/org-export-block-eval-macros)
      templates
    (list (mapcar (lambda (template)
                    (let ((value (cdr template)))
                      (if (and (stringp value) (string-match-p "\\`[ \t]*(eval\\>" value))
                          ;; A leading space: Org evaluates only a value
                          ;; that starts with "(eval".
                          (cons (car template) (concat " " (string-trim-left value)))
                        template)))
                  (car templates)))))

(with-eval-after-load 'org-macro
  (if (fboundp 'org-macro--set-templates)
      (advice-add 'org-macro--set-templates :filter-args #'my/org-macro--disarm-eval)
    (display-warning
     'org-macro
     "org-macro--set-templates is gone from this Org: macros of the form (eval ...) are NOT blocked in site exports (000-core.el)"
     :warning)))

(defun my/hugo-server-buffer (name)
  "Return the buffer NAME, emptied, for the output of a new `hugo server'.
The buffer is kept between runs of the same site; without emptying, the
lines `my/hugo-server-report-exit' quotes could be an earlier run's."
  (let ((buffer (get-buffer-create name)))
    (with-current-buffer buffer
      (let ((inhibit-read-only t))
        (erase-buffer)))
    buffer))

(defun my/hugo-server-stop (process)
  "Stop the `hugo server' PROCESS on purpose, without a warning.
The mark makes `my/hugo-server-report-exit' leave the end unreported:
`delete-process' kills the server with SIGKILL, which its sentinel
would otherwise take for a failure."
  (when (processp process)
    (process-put process 'my/hugo-stopped-on-purpose t)
    (delete-process process)))

(defun my/hugo-server-report-exit (process what buffer)
  "Warn that the `hugo server' PROCESS stopped, with its last lines.
WHAT names the server; BUFFER is where its output is.  Silent for a
server stopped with `my/hugo-server-stop' and for one whose buffer was
killed: both ends were asked for."
  (unless (or (process-get process 'my/hugo-stopped-on-purpose)
              (not (buffer-live-p (process-buffer process))))
    (let* ((status (process-exit-status process))
           (lines (and (buffer-live-p (get-buffer buffer))
                       (with-current-buffer buffer
                         (seq-filter (lambda (l) (string-match-p "\\`\\(ERROR\\|Error\\|WARN\\)" l))
                                     (split-string (buffer-string) "\n" t)))))
           (said (string-join (seq-take (last lines 4) 4) "\n")))
      (display-warning
       'hugo
       (format "%s stopped (%s).%s\n\nThe whole output is in %s."
               what
               ;; For a process ended by a signal, the status is the
               ;; signal's number, not an exit code.
               (if (eq (process-status process) 'signal)
                   (format "killed by signal %s" status)
                 (format "exit %s" status))
               (if (string-empty-p said) "" (concat "\n\n" said))
               buffer)
       :warning))))

;; ============================================================
;; UPLOADS MIRRORED WITH RSYNC
;; ============================================================
;; A site is published by mirroring its build to a server with rsync
;; --delete.  Which destinations that may never be: one rule, used by
;; 746-blog.el and 747-repo-docs.el (SAFETY.org 1.5, finding F2).

(defconst my/upload--home-marker "/~HOME"
  "Stands for the login user's home on the server while a path is checked.")

(defun my/upload--split (remote)
  "Return (KIND HOST PATH) for the rsync destination REMOTE.
KIND is `daemon' (rsync:// or HOST::MODULE), `remote' (HOST:PATH, HOST
possibly user@host or a bracketed IPv6 address) or `local'."
  (cond
   ((string-match "\\`rsync://\\([^/]*\\)\\(.*\\)\\'" remote)
    (list 'daemon (match-string 1 remote) (match-string 2 remote)))
   ((string-match "\\`\\(\\(?:[^/:@]+@\\)?\\(?:\\[[^]]*\\]\\|[^/:[]+\\)\\)::\\(.*\\)\\'" remote)
    (list 'daemon (match-string 1 remote) (match-string 2 remote)))
   ((string-match "\\`\\(\\(?:[^/:@]+@\\)?\\(?:\\[[^]]*\\]\\|[^/:[]+\\)\\):\\(.*\\)\\'" remote)
    (list 'remote (match-string 1 remote) (match-string 2 remote)))
   (t (list 'local nil remote))))

(defun my/upload-destination-problem (remote)
  "Return why REMOTE must not receive an upload, or nil when it may.
The upload mirrors the build with rsync --delete, so the destination
folder ends up holding the build and nothing else (SAFETY.org, finding
F2).  Refused: a home folder or the root -- an empty path after the host
\(\"user@server:\" is the home folder there), ~ or ~user, /, /root,
/home/NAME, /Users/NAME, the folder of all homes -- or, on this machine,
this machine's home folder.  The path is normalised first, so spellings
such as \"~/.\", \"/home/NAME/www/..\" or \"/home//NAME\" are the folders
they name (outside review 2026-10-27).  A relative path on the server
is taken as relative to the home there, as rsync does; one that leaves
the home through \"..\" is refused.  A character the remote shell would
expand ($, a backquote, a newline) is refused; so is a local path that is
not absolute.  A daemon destination (rsync:// or HOST::MODULE) names a
module, not a folder, and is accepted when the module is named.  The
rights of the user rsync logs in as limit what it can delete on the
server; within that user's own home they limit nothing."
  (pcase-let ((`(,kind ,_host ,path) (my/upload--split (or remote ""))))
    (cond
     ((or (null remote) (string-empty-p remote))
      "no destination is set")
     ((string-match-p "[$`\n]" remote)
      "it holds a character the shell would expand")
     ((eq kind 'daemon)
      (when (string-match-p "\\`/*\\'" path)
        "that names no module"))
     ((eq kind 'remote)
      ;; ~ and ~user, and a relative path, mean the home there.
      (let* ((rooted (cond ((string-match "\\`~[^/]*\\(/.*\\)?\\'" path)
                            (concat my/upload--home-marker (or (match-string 1 path) "")))
                           ((string-prefix-p "/" path) path)
                           (t (concat my/upload--home-marker "/" path))))
             (bare (directory-file-name (expand-file-name rooted "/"))))
        (cond
         ((equal bare my/upload--home-marker)
          "that is a home folder or the root")
         ((and (string-prefix-p "/~" rooted)
               (not (string-prefix-p (concat my/upload--home-marker "/") bare)))
          "that leaves the home folder")
         ((my/upload--home-or-root-p bare)
          "that is a home folder or the root"))))
     (t
      (if (not (file-name-absolute-p path))
          "a local destination must be an absolute path"
        (let ((bare (directory-file-name (expand-file-name path))))
          (cond
           ((my/upload--home-or-root-p bare)
            "that is a home folder or the root")
           ((equal bare (directory-file-name (expand-file-name "~")))
            "that is this machine's home folder"))))))))

(defun my/upload--home-or-root-p (bare)
  "Non-nil when the normalised absolute path BARE is the root or a home."
  (or (member bare '("" "/" "/root" "/home" "/Users"))
      (string-match-p "\\`/\\(home\\|Users\\)/[^/]+\\'" bare)))

(provide '000-core)
;;; 000-core.el ends here
