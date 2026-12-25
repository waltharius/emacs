;;; test-session.el --- ERT tests for what a restart brings back -*- lexical-binding: t; -*-

;; Tests: 000-core 101-ui

;;; Commentary:

;; Three things seen after a restart on 2026-10-19:
;;
;; - a split showing " *Old buffer *Warnings**": Emacs 30 puts a
;;   placeholder in a tab's window whose buffer was killed;
;;   `my/tab-bar-restore-windows' (101-ui.el) closes such a window unless
;;   the buffer visited a file;
;; - setters of saved options run again when a theme loads, as if
;;   changed by hand; `my/settings--live-p' (000-core.el) is nil while a
;;   theme is enabled;
;; - old files left in ~/.emacs.d next to their new copies;
;;   `my/var--trash-old' moves them to the trash.
;;
;;   emacs -Q --batch --eval '(package-initialize)' -l ert \
;;     -l tests/test-session.el -f ert-run-tests-batch-and-exit
;;
;; or all tests at once: hooks/check-all.

;;; Code:

(require 'ert)
(require 'cl-lib)

;; An Emacs built without graphical support has no scroll bars; 101-ui.el
;; turns them off at load.
(unless (fboundp 'scroll-bar-mode)
  (defalias 'scroll-bar-mode #'ignore))

(load (expand-file-name "helper" (file-name-directory (or load-file-name buffer-file-name)))
      nil t)
(my/test-load-modules "101-ui")

;; ============================================================
;; WINDOWS OF KILLED BUFFERS
;; ============================================================

(ert-deftest my/session-test-killed-buffer-window-closed ()
  "The window of a killed buffer that visited no file is closed."
  (delete-other-windows)
  (let* ((window (split-window))
         (buffer (get-buffer-create "*Warnings-test*")))
    (set-window-buffer window buffer)
    (kill-buffer buffer)
    (my/tab-bar-restore-windows (selected-frame) (list (list window buffer 1 1 nil nil)) nil)
    (should-not (window-live-p window))
    (should (one-window-p t))))

(ert-deftest my/session-test-file-window-kept ()
  "The window of a killed file buffer stays, for Emacs's [Restore]."
  (delete-other-windows)
  (let* ((file (make-temp-file "mypks-session-"))
         (window (split-window))
         (buffer (find-file-noselect file)))
    (set-window-buffer window buffer)
    ;; Emacs's own placeholder (Emacs 30) is not what is tested here.
    (cl-letf (((symbol-function 'tab-bar-select-restore-windows) #'ignore))
      (my/tab-bar-restore-windows (selected-frame) (list (list window buffer 1 1 nil nil)) nil))
    (should (window-live-p window))
    (kill-buffer buffer)
    (delete-file file)
    (delete-other-windows)))

(ert-deftest my/session-test-only-window-kept ()
  "The only window of the frame is never closed."
  (delete-other-windows)
  (let ((buffer (get-buffer-create "*Only-test*")))
    (set-window-buffer (selected-window) buffer)
    (kill-buffer buffer)
    (my/tab-bar-restore-windows (selected-frame)
                                (list (list (selected-window) buffer 1 1 nil nil)) nil)
    (should (window-live-p (selected-window)))))

;; ============================================================
;; WINDOWS GET BACK EVERY BUFFER THEY HAD
;; ============================================================

(defun my/session-test--window-names ()
  "Sorted names of the buffers the selected window has shown."
  (sort (delete-dups (mapcar (lambda (b) (if (bufferp b) (buffer-name b) b))
                             (my/window-state-buffers (window-state-get nil 'writable))))
        #'string<))

(ert-deftest my/session-test-window-state-buffers ()
  "The buffers of a state are those shown now, before and after, in every
window of it."
  (delete-other-windows)
  (let* ((buffers (mapcar (lambda (i) (get-buffer-create (format "ws-%d" i)))
                          (number-sequence 1 4)))
         (names (mapcar #'buffer-name buffers)))
    (unwind-protect
        (progn
          (dolist (b (seq-take buffers 3)) (switch-to-buffer b))
          (previous-buffer)
          (set-window-buffer (split-window) (nth 3 buffers))
          (dolist (writable '(nil writable))
            (let ((held (mapcar (lambda (b) (if (bufferp b) (buffer-name b) b))
                                (my/window-state-buffers
                                 (window-state-get (frame-root-window) writable)))))
              (dolist (name names) (should (member name held))))))
      (delete-other-windows)
      (mapc #'kill-buffer buffers))))

(ert-deftest my/session-test-waiting-buffers-opened-for-window ()
  "A window restored while buffers still wait for idle time gets all of
its own back, and only its own are opened early."
  (require 'desktop)
  (delete-other-windows)
  (let* ((dir (make-temp-file "mypks-desk-" t))
         (files (mapcar (lambda (n)
                          (let ((f (expand-file-name n dir)))
                            (with-temp-file f (insert n))
                            f))
                        '("a1" "a2" "a3" "other")))
         (desktop-buffer-args-list nil)
         (desktop-lazy-timer nil)
         (desktop-lazy-verbose nil)
         names state)
    (unwind-protect
        (progn
          (dolist (f (seq-take files 3)) (switch-to-buffer (find-file-noselect f)))
          (setq names (my/session-test--window-names)
                state (window-state-get nil 'writable))
          (dolist (f files)
            (push (list (string-to-number desktop-file-version) f (file-name-nondirectory f)
                        'fundamental-mode nil 1 nil nil nil)
                  desktop-buffer-args-list))
          (dolist (f (seq-take files 3)) (kill-buffer (get-file-buffer f)))
          (window-state-put state (selected-window) 'safe)
          (should (get-file-buffer (nth 0 files)))
          (dolist (n '("a1" "a2" "a3"))
            (should (member n names))
            (should (member n (my/session-test--window-names))))
          (should-not (get-file-buffer (nth 3 files)))
          (should (equal (mapcar (lambda (a) (nth 2 a)) desktop-buffer-args-list)
                         '("other"))))
      (dolist (f files)
        (when (get-file-buffer f) (kill-buffer (get-file-buffer f))))
      (delete-directory dir t))))

;; ============================================================
;; BUFFERS KEPT BY A MODULE
;; ============================================================

(ert-deftest my/session-test-modules-protect-buffers ()
  "The trim kills the oldest buffers but none a module protects, and a
failing function neither stops it nor signals."
  (let* ((dir (make-temp-file "mypks-trim-" t))
         (buffers (mapcar (lambda (i)
                            (let ((f (expand-file-name (format "n%02d.txt" i) dir)))
                              (with-temp-file f (insert "x"))
                              (find-file-noselect f)))
                          (number-sequence 1 (+ my/desktop-max-buffers 6))))
         (kept (last buffers))
         (my/desktop-protect-functions
          (list (lambda () (error "broken")) (lambda () kept))))
    (unwind-protect
        (progn
          ;; Oldest last: the protected one is the least recently used.
          (mapc #'bury-buffer buffers)
          (should-not (memq (car kept) (plist-get (my/desktop--classify-buffers) :doomed)))
          (should (equal kept (plist-get (my/desktop--classify-buffers) :modules)))
          (my/desktop-trim-buffers)
          (should (buffer-live-p (car kept)))
          (should (seq-some (lambda (b) (not (buffer-live-p b))) buffers)))
      (mapc (lambda (b) (when (buffer-live-p b) (kill-buffer b))) buffers)
      (delete-directory dir t))))

;; ============================================================
;; SETTERS WHILE A THEME LOADS
;; ============================================================

(defvar my/session-test--seen nil
  "What `my/settings--live-p' said in each call of the test option's setter.")

(defcustom my/session-test-option nil
  "An option whose setter records whether it counted as a change."
  :type 'sexp
  :group 'mypks
  :set (lambda (symbol value)
         (push (my/settings--live-p) my/session-test--seen)
         (set-default-toplevel-value symbol value)))

(ert-deftest my/session-test-lazy-restore-quiet ()
  "A buffer restored lazily prints to *Messages*, not to the echo area:
the advice is on `desktop-lazy-create-buffer' and runs it with
`inhibit-message'."
  (should (advice-member-p #'my/desktop--lazy-quietly 'desktop-lazy-create-buffer))
  (should (my/desktop--lazy-quietly (lambda () inhibit-message)))
  (should (equal (my/desktop--lazy-quietly #'list 1 2) '(1 2))))

(ert-deftest my/session-test-theme-is-no-change ()
  "A saved option handed back by `enable-theme' is not a change by hand."
  (let ((after-init-time (or after-init-time (current-time)))
        (load-file-name nil))
    (setq my/session-test--seen nil)
    (customize-set-variable 'my/session-test-option 1)
    (should (equal my/session-test--seen '(t)))
    (custom-set-variables '(my/session-test-option 2))
    (setq my/session-test--seen nil)
    (enable-theme 'user)
    (should my/session-test--seen)
    (should-not (memq t my/session-test--seen))))

;; ============================================================
;; OLD FILES TO THE TRASH
;; ============================================================

(ert-deftest my/session-test-old-files-trashed ()
  "Old files and folders go to the trash, whole; the new ones stay.
Until 2026-10-20 this checked only that the old ones were gone, which a
plain deletion passes too (audit of that date); now their content must
be in the trash."
  (let* ((dir (make-temp-file "mypks-old-" t))
         (trash (make-temp-file "mypks-trash-" t))
         (trash-directory trash)
         (old (expand-file-name "saveplace" dir))
         (folder (expand-file-name "persist" dir))
         (new (expand-file-name "save-place.el" dir)))
    (with-temp-file old (insert "old"))
    (make-directory folder)
    (with-temp-file (expand-file-name "x" folder) (insert "x"))
    (with-temp-file new (insert "new"))
    (cl-letf (((symbol-function 'my/notes-report) #'ignore))
      (my/var--trash-old (list old folder)))
    (should-not (file-exists-p old))
    (should-not (file-exists-p folder))
    (should (file-exists-p new))
    (with-temp-buffer
      (insert-file-contents (expand-file-name "saveplace" trash))
      (should (equal (buffer-string) "old")))
    (should (file-exists-p (expand-file-name "persist/x" trash)))
    (delete-directory dir t)
    (delete-directory trash t)))

(provide 'test-session)
;;; test-session.el ends here
