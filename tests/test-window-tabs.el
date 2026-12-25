;;; test-window-tabs.el --- ERT tests for 103-window-tabs -*- lexical-binding: t; -*-

;; Tests: 101-ui 103-window-tabs

;;; Commentary:

;; 103-window-tabs turns the built-in tab line on, hides it in side
;; windows, filters it per tab-bar tab, marks and redirects buffers that
;; have their own tab-bar tab, and makes the x close the buffer.
;; Tested: the state after load (tab line on in an ordinary buffer, the
;; key bound, Emacs's tab-line options inside the module's settings
;; group); a side window gets the window parameter
;; `tab-line-format' set to `none' while an ordinary window keeps none;
;; a parameter set by something else is left alone; the switch off
;; turns the tab line, the key, the menu entry and the hidden side
;; windows back, and on brings them again.  The hiding is called
;; directly: `window-buffer-change-functions' runs at redisplay, which a
;; batch Emacs does not do.  The filter itself is tested as a function;
;; that Emacs calls it is tested only where its option exists (Emacs 31).
;;
;;   emacs -Q --batch --eval '(package-initialize)' -l ert \
;;     -l tests/test-window-tabs.el -f ert-run-tests-batch-and-exit
;;
;; or all tests at once: hooks/check-all.

;; The buffers kept open: the trim of 101-ui.el is run over a tab with more
;; journal notes than it keeps, seen from that tab, from another one, and
;; from a tab as a restart leaves it (buffer names only).

;;; Code:

(require 'ert)
(require 'cl-lib)

(load (expand-file-name "helper" (file-name-directory (or load-file-name buffer-file-name)))
      nil t)
(my/test-load-modules "101-ui" "204-denote" "205-notes" "212-transient" "103-window-tabs")

(defmacro my/wt-test--with-side-window (var &rest body)
  "Run BODY with VAR a side window on the right, deleted afterwards."
  (declare (indent 1))
  `(let* ((buffer (get-buffer-create "*wt-test-side*"))
          (,var (display-buffer-in-side-window buffer '((side . right) (slot . 0)))))
     (unwind-protect
         (progn ,@body)
       (when (window-live-p ,var) (delete-window ,var))
       (kill-buffer buffer))))

(ert-deftest my/wt-test-state-after-load ()
  "After load the tab line is on in an ordinary buffer and C-c u l is bound."
  (should my/window-tabs-mode)
  (should global-tab-line-mode)
  (with-temp-buffer
    (rename-buffer "wt-test-ordinary" t)
    (fundamental-mode)
    (tab-line-mode--turn-on)
    (should tab-line-mode))
  (should (eq (global-key-binding (kbd "C-c u l")) 'global-tab-line-mode)))

(ert-deftest my/wt-test-hook-installed ()
  "The side-window hiding runs on buffer changes of every frame."
  (should (memq 'my/window-tabs--hide-in-side-windows
                (default-value 'window-buffer-change-functions))))

(ert-deftest my/wt-test-options-in-settings ()
  "Emacs's tab-line options are reachable from the module's group."
  (should (assq 'tab-line (get 'my-window-tabs 'custom-group))))

(ert-deftest my/wt-test-side-window-hidden ()
  "A side window gets `tab-line-format' `none'; the main window does not."
  (my/wt-test--with-side-window side
    (my/window-tabs--hide-in-side-windows (selected-frame))
    (should (eq (window-parameter side 'tab-line-format) 'none))
    (should (window-parameter side 'my/window-tabs-hidden))
    (should-not (window-parameter (frame-root-window) 'tab-line-format))
    (should-not (window-parameter (selected-window) 'tab-line-format))))

(ert-deftest my/wt-test-foreign-parameter-kept ()
  "A `tab-line-format' set by something else is neither replaced nor
cleared by the switch."
  (my/wt-test--with-side-window side
    (set-window-parameter side 'tab-line-format '("custom"))
    (my/window-tabs--hide-in-side-windows (selected-frame))
    (should (equal (window-parameter side 'tab-line-format) '("custom")))
    (my/window-tabs--show-in-side-windows)
    (should (equal (window-parameter side 'tab-line-format) '("custom")))))

(ert-deftest my/wt-test-switch ()
  "Off: no tab line, no key, no entry, side windows restored.  On: back."
  (skip-unless (fboundp 'my/notes-view-menu))
  (my/wt-test--with-side-window side
    (unwind-protect
        (progn
          (my/window-tabs--hide-in-side-windows (selected-frame))
          (my/window-tabs-mode -1)
          (should-not global-tab-line-mode)
          (should-not (eq (global-key-binding (kbd "C-c u l")) 'global-tab-line-mode))
          (should-not (memq 'my/window-tabs--hide-in-side-windows
                            (default-value 'window-buffer-change-functions)))
          (should-not (window-parameter side 'tab-line-format))
          (should-not (ignore-errors (transient-get-suffix 'my/notes-view-menu "l")))
          (my/window-tabs-mode 1)
          (should global-tab-line-mode)
          (should (eq (global-key-binding (kbd "C-c u l")) 'global-tab-line-mode))
          (should (eq (window-parameter side 'tab-line-format) 'none))
          (should (ignore-errors (transient-get-suffix 'my/notes-view-menu "l"))))
      (my/window-tabs-mode 1))))

;; ------------------------------------------------------------
;; Per tab-bar tab filter
;; ------------------------------------------------------------

(defmacro my/wt-test--with-tab (name &rest body)
  "Run BODY in a new tab-bar tab called NAME, closed afterwards."
  (declare (indent 1))
  `(progn
     (tab-bar-new-tab)
     (tab-bar-rename-tab ,name)
     (unwind-protect (progn ,@body)
       (tab-bar-close-tab))))

(defun my/wt-test--file-buffer (name)
  "A buffer visiting a (not existing) file called NAME, not saved."
  (let ((buffer (generate-new-buffer name)))
    (with-current-buffer buffer
      (setq buffer-file-name (expand-file-name name temporary-file-directory)))
    buffer))

(ert-deftest my/wt-test-journal-buffer-p ()
  "Journal notes by the keyword in the file name; buffers without a file not."
  (let ((journal (my/wt-test--file-buffer "20261214T080000--dzien__journal.org"))
        (note (my/wt-test--file-buffer "20261214T090000--notatka__pks.org"))
        (plain (generate-new-buffer "wt-plain")))
    (unwind-protect
        (progn
          (should (my/window-tabs-journal-buffer-p journal))
          (should-not (my/window-tabs-journal-buffer-p note))
          (should-not (my/window-tabs-journal-buffer-p plain)))
      (mapc #'kill-buffer (list journal note plain)))))

(ert-deftest my/wt-test-filter-in-journal-tab ()
  "In Journal: journal buffers and the shown one.  Elsewhere: all."
  (let ((journal (my/wt-test--file-buffer "20261214T080000--dzien__journal.org"))
        (note (my/wt-test--file-buffer "20261214T090000--notatka__pks.org"))
        (shown (generate-new-buffer "wt-shown")))
    (unwind-protect
        (progn
          (my/wt-test--with-tab "Journal"
            (switch-to-buffer shown)
            (should (equal (my/window-tabs--filter #'identity (list journal note shown))
                           (list journal shown))))
          (my/wt-test--with-tab "Other"
            (switch-to-buffer shown)
            (should (equal (my/window-tabs--filter #'identity (list journal note shown))
                           (list journal note shown)))))
      (mapc #'kill-buffer (list journal note shown)))))

(ert-deftest my/wt-test-filter-chains ()
  "The previous filter runs after this one; a broken test admits all."
  (let ((a (generate-new-buffer "wt-a")) (b (generate-new-buffer "wt-b"))
        (my/window-tabs-tab-filters '(("Odd" . not-a-function-at-all))))
    (unwind-protect
        (my/wt-test--with-tab "Odd"
          (should (equal (my/window-tabs--filter #'reverse (list a b))
                         (list b a))))
      (mapc #'kill-buffer (list a b)))))

;; The per-tab filter needs `tab-line-tabs-window-buffers-filter-function',
;; new in Emacs 31.  On an older Emacs these tests check what the
;; documentation promises there -- nothing installed, every buffer in the
;; tab line -- instead of skipping: a skip fails the strict run of the
;; CI on Emacs 29 and 30.

(ert-deftest my/wt-test-filter-installed ()
  "Emacs 31: the filter is part of Emacs's filter option, and goes with
the switch.  Older: the switch works and installs nothing."
  (if (not (boundp 'tab-line-tabs-window-buffers-filter-function))
      (unwind-protect
          (progn
            (my/window-tabs-mode -1)
            (my/window-tabs-mode 1)
            (should-not (boundp 'tab-line-tabs-window-buffers-filter-function)))
        (my/window-tabs-mode 1))
    (should (advice-function-member-p #'my/window-tabs--filter
                                      tab-line-tabs-window-buffers-filter-function))
    (unwind-protect
        (progn
          (my/window-tabs-mode -1)
          (should-not (advice-function-member-p
                       #'my/window-tabs--filter
                       tab-line-tabs-window-buffers-filter-function)))
      (my/window-tabs-mode 1))))

(ert-deftest my/wt-test-filter-drives-tab-line ()
  "Emacs 31: in Journal the tab line of a window lists only journal
notes.  Older: the option has no effect, every buffer is listed."
  (let ((journal (my/wt-test--file-buffer "20261214T080000--dzien__journal.org"))
        (note (my/wt-test--file-buffer "20261214T090000--notatka__pks.org"))
        (day2 (my/wt-test--file-buffer "20261213T080000--dzien__journal.org")))
    (unwind-protect
        (my/wt-test--with-tab "Journal"
          (switch-to-buffer journal)
          (switch-to-buffer note)
          (switch-to-buffer day2)
          (let ((tabs (funcall tab-line-tabs-function)))
            (should (memq journal tabs))
            (should (memq day2 tabs))
            (if (boundp 'tab-line-tabs-window-buffers-filter-function)
                (should-not (memq note tabs))
              (should (memq note tabs)))))
      (mapc #'kill-buffer (list journal note day2)))))

;; ------------------------------------------------------------
;; Buffers with their own tab-bar tab; the x
;; ------------------------------------------------------------

(ert-deftest my/wt-test-elsewhere-face-and-click ()
  "A buffer shown in another tab-bar tab: marked; a click goes there
and takes it out of this window's tab line, without killing it."
  (let ((own (generate-new-buffer "wt-own"))
        (here (generate-new-buffer "wt-here")))
    (unwind-protect
        (progn
          (my/wt-test--with-tab "Own"
            (switch-to-buffer own)
            (my/wt-test--with-tab "Here"
              (switch-to-buffer own)
              (switch-to-buffer here)
              (let ((window (selected-window)))
                (should (my/window-tabs--elsewhere-tab own))
                (should-not (my/window-tabs--elsewhere-tab here))
                (should (equal (my/window-tabs--face-elsewhere own nil 'tab-line-tab t nil)
                               '(my/window-tabs-elsewhere tab-line-tab)))
                (should (eq (my/window-tabs--face-elsewhere here nil 'tab-line-tab t t)
                            'tab-line-tab))
                ;; The click, through Emacs's own command path.
                (tab-line-select-tab-buffer own window)
                (should (equal (alist-get 'name (tab-bar--current-tab)) "Own"))
                (should (eq (window-buffer (selected-window)) own))
                (should (buffer-live-p own))
                (tab-bar-switch-to-tab "Here")
                (should-not (assq own (window-prev-buffers window)))
                (should-not (memq own (window-next-buffers window)))))))
      (mapc (lambda (b) (when (buffer-live-p b) (kill-buffer b))) (list own here)))))

(ert-deftest my/wt-test-elsewhere-drawn ()
  "The drawn tab line carries the face on the tab of a buffer with its
own tab-bar tab, and drops it when that tab no longer shows the buffer."
  (let ((own (generate-new-buffer "wt-own"))
        (here (generate-new-buffer "wt-here"))
        (other (generate-new-buffer "wt-other")))
    (cl-flet ((faces-of (name)
                ;; The strings `tab-line-format' returns, joined with
                ;; their properties (a batch `format-mode-line' is empty).
                (let* ((line (mapconcat (lambda (x) (if (stringp x) x ""))
                                        (tab-line-format) ""))
                       (pos (string-search name line)))
                  (and pos (ensure-list (get-text-property pos 'face line))))))
      (unwind-protect
          (my/wt-test--with-tab "Own"
            (switch-to-buffer own)
            (my/wt-test--with-tab "Here"
              (switch-to-buffer own)
              (switch-to-buffer here)
              (tab-line-mode 1)
              (should (memq 'my/window-tabs-elsewhere (flatten-tree (faces-of "wt-own"))))
              (should-not (memq 'my/window-tabs-elsewhere (flatten-tree (faces-of "wt-here"))))
              ;; The Own tab shows another buffer: the mark goes.
              (tab-bar-switch-to-tab "Own")
              (switch-to-buffer other)
              (tab-bar-switch-to-tab "Here")
              (should-not (memq 'my/window-tabs-elsewhere
                                (flatten-tree (faces-of "wt-own"))))))
        (mapc #'kill-buffer (list own here other))))))

(ert-deftest my/wt-test-click-ordinary-tab ()
  "A buffer without its own tab-bar tab is shown in the clicked window."
  (let ((a (generate-new-buffer "wt-a")) (b (generate-new-buffer "wt-b")))
    (unwind-protect
        (my/wt-test--with-tab "Solo"
          (switch-to-buffer a)
          (switch-to-buffer b)
          (tab-line-select-tab-buffer a (selected-window))
          (should (equal (alist-get 'name (tab-bar--current-tab)) "Solo"))
          (should (eq (window-buffer) a)))
      (mapc #'kill-buffer (list a b)))))

(ert-deftest my/wt-test-close ()
  "The x kills an ordinary buffer; a buffer with its own tab-bar tab
only leaves this tab line."
  (should (eq tab-line-close-tab-function #'my/window-tabs-close))
  (let ((own (generate-new-buffer "wt-own"))
        (plain (generate-new-buffer "wt-plain"))
        (here (generate-new-buffer "wt-here")))
    (unwind-protect
        (my/wt-test--with-tab "Own"
          (switch-to-buffer own)
          (my/wt-test--with-tab "Here"
            (switch-to-buffer own)
            (switch-to-buffer plain)
            (switch-to-buffer here)
            (my/window-tabs-close plain)
            (should-not (buffer-live-p plain))
            (my/window-tabs-close own)
            (should (buffer-live-p own))
            (should-not (assq own (window-prev-buffers)))))
      (mapc (lambda (b) (when (buffer-live-p b) (kill-buffer b))) (list own plain here)))))

(ert-deftest my/wt-test-close-respects-customize ()
  "Off puts Emacs's default back; a value saved in Customize is never touched."
  (unwind-protect
      (progn
        (my/window-tabs-mode -1)
        (should (eq tab-line-close-tab-function 'bury-buffer))
        (should-not (memq 'my/window-tabs--face-elsewhere tab-line-tab-face-functions))
        (should-not (advice-member-p #'my/window-tabs--select 'tab-line-select-tab-buffer))
        (put 'tab-line-close-tab-function 'saved-value '('kill-buffer))
        (setq tab-line-close-tab-function 'kill-buffer)
        (my/window-tabs-mode 1)
        (should (eq tab-line-close-tab-function 'kill-buffer))
        (my/window-tabs-mode -1)
        (should (eq tab-line-close-tab-function 'kill-buffer)))
    (put 'tab-line-close-tab-function 'saved-value nil)
    (setq tab-line-close-tab-function 'bury-buffer)
    (my/window-tabs-mode 1)))

;; ------------------------------------------------------------
;; Tabs that keep their buffers open
;; ------------------------------------------------------------

(defun my/wt-test--trim-fixture (body)
  "Call BODY with 16 journal notes and one other note shown in \"Journal\".
BODY gets the journal buffers, oldest first, and the other buffer; the
other one is the least recently used of all."
  (let* ((dir (make-temp-file "mypks-keep-" t))
         (make (lambda (name)
                 (let ((file (expand-file-name name dir)))
                   (with-temp-file file (insert "#+title: x\n"))
                   (find-file-noselect file))))
         (other (funcall make "20260101T000000--other__pks.org"))
         (notes (mapcar (lambda (i)
                          (funcall make (format "202601%02dT000000--day__journal.org" i)))
                        (number-sequence 1 16))))
    (unwind-protect
        (my/wt-test--with-tab "Journal"
          (switch-to-buffer other)
          (mapc #'switch-to-buffer notes)
          (funcall body notes other))
      (mapc (lambda (b) (when (buffer-live-p b) (kill-buffer b))) (cons other notes))
      (delete-directory dir t))))

(ert-deftest my/wt-test-kept-in-current-tab ()
  "In the Journal tab the trim closes no journal note; the note the
filter leaves out of the line is not kept by it."
  (my/wt-test--trim-fixture
   (lambda (notes other)
     (let ((kept (my/window-tabs-kept-buffers)))
       (should-not (seq-difference notes kept))
       (if (boundp 'tab-line-tabs-window-buffers-filter-function)
           (should-not (memq other kept))
         (should (memq other kept))))
     (my/desktop-trim-buffers)
     (should (seq-every-p #'buffer-live-p notes)))))

(ert-deftest my/wt-test-kept-from-another-tab ()
  "Seen from another tab, and with the Journal tab as a restart leaves
it -- its window state only, buffers by name -- no journal note is closed."
  (my/wt-test--trim-fixture
   (lambda (notes _other)
     (my/wt-test--with-tab "Elsewhere"
       (switch-to-buffer (get-buffer-create "*scratch*"))
       (let ((journal (seq-find (lambda (tab) (equal (alist-get 'name tab) "Journal"))
                                (funcall tab-bar-tabs-function))))
         (dolist (key '(wc wc-point wc-bl wc-bbl))
           (setf (alist-get key (cdr journal) nil 'remove) nil))
         (my/desktop-trim-buffers)
         (should (seq-every-p #'buffer-live-p notes)))))))

(ert-deftest my/wt-test-kept-only-in-named-tabs ()
  "Without the tab's name in the option, or with the module off, the trim
closes old notes as before."
  (my/wt-test--trim-fixture
   (lambda (notes _other)
     (let ((my/window-tabs-keep-open nil))
       (should-not (my/window-tabs-kept-buffers)))
     (unwind-protect
         (progn
           (my/window-tabs-mode -1)
           (should-not (memq #'my/window-tabs-kept-buffers my/desktop-protect-functions))
           (my/desktop-trim-buffers)
           (should-not (seq-every-p #'buffer-live-p notes)))
       (my/window-tabs-mode 1))
     (should (memq #'my/window-tabs-kept-buffers my/desktop-protect-functions)))))

(provide 'test-window-tabs)
;;; test-window-tabs.el ends here
