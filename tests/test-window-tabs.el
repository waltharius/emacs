;;; test-window-tabs.el --- ERT tests for 103-window-tabs -*- lexical-binding: t; -*-

;; Tests: 103-window-tabs

;;; Commentary:

;; 103-window-tabs turns the built-in tab line on and hides it in side
;; windows.  Tested: the state after load (tab line on in an ordinary
;; buffer, the key bound, Emacs's tab-line options inside the module's
;; settings group); a side window gets the window parameter
;; `tab-line-format' set to `none' while an ordinary window keeps none;
;; a parameter set by something else is left alone; the switch off
;; turns the tab line, the key, the menu entry and the hidden side
;; windows back, and on brings them again.  The hiding is called
;; directly: `window-buffer-change-functions' runs at redisplay, which a
;; batch Emacs does not do.
;;
;;   emacs -Q --batch --eval '(package-initialize)' -l ert \
;;     -l tests/test-window-tabs.el -f ert-run-tests-batch-and-exit
;;
;; or all tests at once: hooks/check-all.

;;; Code:

(require 'ert)
(require 'cl-lib)

(load (expand-file-name "helper" (file-name-directory (or load-file-name buffer-file-name)))
      nil t)
(my/test-load-modules "204-denote" "205-notes" "212-transient" "103-window-tabs")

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

(provide 'test-window-tabs)
;;; test-window-tabs.el ends here
