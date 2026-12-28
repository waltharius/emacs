;;; 253-menu-search.el --- Find a menu entry by words and run it -*- lexical-binding: t; -*-

;; MyPKS-Requires: 212-transient
;; MyPKS-Optional: yes
;; MyPKS-Switch: my/menu-search-mode
;; Docs: ~/.emacs.d/function_helper.org::#menu-search

;;; Commentary:
;; For a command used rarely, whose place in the menus is forgotten.
;; `my/menu-search' (C-c n /) lists every entry of the notes menu and of
;; the menus under it, one line each:
;;
;;     C-c n d c   Document › File: Change silo   Move the current Denote note to another silo.
;;
;; Words typed in any order narrow the list; RET runs the entry.
;;
;; Everything searched is on the line: keys, menu, column, label, first
;; line of the command's documentation.  There is no list of keywords to
;; keep beside the menus: the lines are read from the menus as they are
;; at that moment, so a module that adds or removes an entry with
;; `my/transient-entries' needs to do nothing here.  What it must have is
;; a command whose documentation says in its first line what it does;
;; tests/test-menu-search.el checks that for every module.
;;
;; A menu opened by a command that first prepares something, instead of
;; being the entry's command itself, is found when that command names it:
;;
;;     (put 'my/pdf-settings 'my/menu-opens 'my/pdf-settings-menu)
;;
;; Its entries then open that menu, since run alone they would miss what
;; the command prepares.

;;; Code:

(require 'seq)
(require 'subr-x)

(declare-function my/transient-menu-entries "212-transient" (prefix))

(defgroup my-menu-search nil
  "Finding an entry of the menus by words."
  :tag "Menu search"
  :group 'mypks-interface)

(defcustom my/menu-search-keywords nil
  "Words of one's own by which entries are found, each with its command.
For a word that comes to mind and is not on the entry's line, in any
language: `my/denote-move-to-silo' with \"przenieś relocate\".  The words
are shown at the end of the line."
  :type '(alist :key-type (symbol :tag "Command")
                :value-type (string :tag "Words"))
  :tag "Additional words"
  :group 'my-menu-search)

(defvar my/menu-search-history nil
  "Entries chosen in `my/menu-search'.")

(defun my/menu-search--doc (command)
  "Return the first line of COMMAND's documentation, or its name."
  (let ((doc (ignore-errors (documentation command))))
    (if (or (null doc) (string-empty-p (string-trim doc)))
        (symbol-name command)
      (car (split-string (string-trim doc) "\n")))))

(defun my/menu-search--label (entry)
  "Return the label ENTRY has in its menu, or nil.
A label computed by a function is computed here too."
  (let* ((label (plist-get entry :label))
         (text (if (functionp label) (ignore-errors (funcall label)) label)))
    ;; A computed label is padded to line its value up in its own menu.
    (and (stringp text)
         (replace-regexp-in-string "  +" "  " (substring-no-properties text)))))

(defun my/menu-search--entries (root)
  "Return the entries of the menu ROOT and of every menu under it.
Each is a plist: :keys (a list, from ROOT down), :path (the labels of
the menus above), :heading, :label, :command, and :run, the command to
call.  A menu reached twice is listed once, where it takes fewer keys."
  (let ((queue (list (list root nil nil nil)))
        (seen (list root))
        (found nil))
    (while queue
      (pcase-let ((`(,menu ,keys ,path ,opener) (pop queue)))
        (dolist (entry (my/transient-menu-entries menu))
          (let* ((command (plist-get entry :command))
                 (label (or (my/menu-search--label entry) (symbol-name command)))
                 (here (append keys (list (plist-get entry :key))))
                 (opens (get command 'my/menu-opens))
                 (submenu (if (get command 'transient--layout) command opens)))
            (unless (or (eq command 'transient-quit-one)
                        (not (seq-every-p (lambda (p) (ignore-errors (funcall p)))
                                          (plist-get entry :if))))
              (push (list :keys here :path path :label label :command command
                          :heading (plist-get entry :heading)
                          :run (or opener command))
                    found)
              (when (and submenu (not (memq submenu seen)))
                (push submenu seen)
                (setq queue
                      (append queue
                              (list (list submenu here
                                          (append path (list (car (split-string label " →"))))
                                          (or opener (and opens command))))))))))))
    (nreverse found)))

(defun my/menu-search--line (entry prefix)
  "Return the line for ENTRY; PREFIX is the key of the first menu."
  (let* ((path (plist-get entry :path))
         (heading (plist-get entry :heading))
         (command (plist-get entry :command))
         (words (alist-get command my/menu-search-keywords)))
    (concat
     (propertize (format "%-14s " (string-join (cons prefix (plist-get entry :keys)) " "))
                 'face 'transient-key)
     (format "%-56s  "
             (concat (and path (concat (string-join path " › ") " › "))
                     ;; The heading of a column tells "This note" of one
                     ;; column from "This note" of another.
                     (and path heading (not (equal heading (car (last path))))
                          (concat heading ": "))
                     (plist-get entry :label)))
     (propertize (concat (my/menu-search--doc command)
                         (and words (format " [%s]" words)))
                 'face 'completions-annotations))))

(defun my/menu-search--lines (root)
  "Return an alist of the lines for the menu ROOT, each with its entry."
  (let ((prefix (if-let* ((key (where-is-internal root global-map t)))
                    (key-description key)
                  "")))
    (mapcar (lambda (entry) (cons (my/menu-search--line entry prefix) entry))
            (my/menu-search--entries root))))

;;;###autoload
(defun my/menu-search ()
  "Find an entry of the notes menus by words, and run it.
Every entry is offered with its keys, so its place is seen as well."
  (interactive)
  (let* ((lines (my/menu-search--lines 'my/notes-menu))
         (choice (completing-read
                  "Menu entry (words): "
                  (lambda (string predicate action)
                    (if (eq action 'metadata)
                        ;; In the order of the menus, not by length.
                        '(metadata (category . my-menu-entry)
                                   (display-sort-function . identity)
                                   (cycle-sort-function . identity))
                      (complete-with-action action lines string predicate)))
                  nil t nil 'my/menu-search-history))
         (command (plist-get (cdr (assoc choice lines)) :run)))
    (when command
      (setq this-command command)
      (command-execute command))))

;; ============================================================
;; ON AND OFF
;; ============================================================

(defconst my/menu-search--menu-entries
  '((insert my/notes-menu "h" ("/" "Search the menus" my/menu-search)))
  "Menu entries of this module, for `my/transient-entries'.")

(define-minor-mode my/menu-search-mode
  "Search of the menus as a module, switched on and off.
On: / in the notes menu (C-c n).  Off: the entry is gone and the command
remains for M-x.  Customize saves the position in this machine's
settings."
  :global t
  :init-value t
  :group 'my-menu-search
  (with-eval-after-load '212-transient
    (when (fboundp 'my/transient-entries)
      (my/transient-entries my/menu-search-mode my/menu-search--menu-entries))))

(my/menu-search-mode (if my/menu-search-mode 1 -1))

(provide '253-menu-search)
;;; 253-menu-search.el ends here
