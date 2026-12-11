;;; early-init.el --- Settings needed before the first frame  -*- lexical-binding: t; -*-

;;; Commentary:

;; Loaded before the package system and the first frame are set up:
;; startup GC tuning, compiler warning noise, the font and the first
;; frame's look.
;; Everything else lives in init.el.

;;; Code:

;; Collect garbage less often while starting up, then restore the default.
(let ((normal-threshold gc-cons-threshold))
  (setq gc-cons-threshold (* 10 1000 1000))
  (add-hook 'emacs-startup-hook
            (lambda () (setq gc-cons-threshold normal-threshold))))

;; Keep package compilation warnings out of the way.
(setq byte-compile-warnings '(not obsolete)
      warning-suppress-log-types '((comp) (bytecomp) (files missing-lexbind-cookie))
      native-comp-async-report-warnings-errors 'silent)

(advice-add #'display-startup-echo-area-message :override #'ignore)

;; First frame: maximized, without tool and scroll bars, and dark until
;; the theme loads so it doesn't flash white.
(setq frame-resize-pixelwise t
      initial-frame-alist '((fullscreen . maximized)
                            (background-color . "#000000")
                            (foreground-color . "#ffffff")))

;; Every frame's font, set here so the first frame opens with it.
(push '(font . "Iosevka Nerd Font-14") default-frame-alist)

(when (fboundp 'tool-bar-mode)
  (tool-bar-mode -1))
(when (fboundp 'scroll-bar-mode)
  (scroll-bar-mode -1))

;;; early-init.el ends here
