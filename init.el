;;; init.el --- Emacs configuration  -*- lexical-binding: t; -*-

;;; Commentary:

;; Emacs 31 configuration, grown from Emacs Bedrock.
;;
;;   early-init.el   startup tuning and the first frame
;;   init.el         this file; each `;;;' heading is a section
;;                   (jump between them with M-s o)
;;   custom.el       written by M-x customize; don't edit by hand
;;   lisp/           local packages (plasma-theme-sync)

;;; Code:

;;; Packages

(with-eval-after-load 'package
  (add-to-list 'package-archives '("melpa" . "https://melpa.org/packages/") t))

(setopt use-package-always-ensure t)

(setopt custom-file (locate-user-emacs-file "custom.el"))
(load custom-file 'noerror 'nomessage)

;;; Startup

(setopt inhibit-startup-screen t
        initial-major-mode 'fundamental-mode)

;;; Files and history

(setopt make-backup-files nil
        auto-save-default nil
        auto-save-list-file-prefix nil
        ffap-machine-p-known 'reject)    ; don't ping hostname-like text

;; Reload files changed on disk, using file notifications rather than polling.
(setopt auto-revert-avoid-polling t
        auto-revert-check-vc-info t)
(global-auto-revert-mode)

(savehist-mode)

;;; Editing

(setopt save-interprogram-paste-before-kill t
        kill-do-not-save-duplicates t
        sentence-end-double-space nil)

;; Assume left-to-right text: skipping bidi analysis keeps long lines fast.
(setq-default bidi-paragraph-direction 'left-to-right)
(setq bidi-inhibit-bpa t)

(repeat-mode)

;;; Windows

(setopt window-combination-resize t
        switch-to-buffer-obey-display-actions t)

(windmove-default-keybindings 'control)
(bind-key* "M-o" #'other-window)

;;; Search and navigation

(use-package isearch
  :ensure nil
  :bind (:map isearch-mode-map
         ("C-." . isearch-forward-thing-at-point))
  :custom
  (isearch-lazy-count t)
  (lazy-count-prefix-format "(%s/%s) ")
  (isearch-allow-motion t)
  (isearch-allow-scroll t)
  (isearch-repeat-on-direction-change t)
  (isearch-wrap-pause 'no-ding))

(use-package avy
  :bind (("C-c j" . avy-goto-line)
         ("s-j"   . avy-goto-char-timer)
         :map isearch-mode-map
         ("s-j" . avy-isearch)))

;;; Minibuffer and completion

(setopt use-short-answers t             ; y/n instead of yes/no
        enable-recursive-minibuffers t
        completions-detailed t
        completion-cycle-threshold 1
        tab-always-indent 'complete)

;; The built-in *Completions* buffer.
(setopt minibuffer-visible-completions t
        completion-auto-help 'always
        completion-auto-select 'second-tab
        completion-eager-display t
        completion-eager-update t
        completions-format 'one-column
        completions-group t
        completions-max-height 20)
(keymap-set minibuffer-mode-map "TAB" #'minibuffer-complete)

(use-package vertico
  :init
  (vertico-mode))

(use-package vertico-directory
  :ensure nil                           ; ships with vertico
  :after vertico
  :bind (:map vertico-map
         ("M-DEL" . vertico-directory-delete-word)))

(use-package marginalia
  :init
  (marginalia-mode))

(use-package orderless
  :custom
  (completion-styles '(orderless basic))
  (completion-category-overrides '((file (styles basic partial-completion)))))

(use-package consult
  :bind (("C-x b" . consult-buffer)
         ("M-y"   . consult-yank-pop)
         ("M-s r" . consult-ripgrep)
         ("M-s l" . consult-line)
         ("M-s s" . consult-line)
         ("M-s L" . consult-line-multi)
         ("M-s o" . consult-outline)
         :map isearch-mode-map
         ("M-e"   . consult-isearch-history)
         ("M-s e" . consult-isearch-history)
         ("M-s l" . consult-line)
         ("M-s L" . consult-line-multi))
  :custom
  (consult-narrow-key "<"))

(use-package embark
  :demand t                             ; for `embark-auto-prefix-help-mode'
  :bind ("C-c a" . embark-act)
  :custom
  (embark-auto-prefix-help-delay 1.0)
  :config
  (embark-auto-prefix-help-mode))

(use-package embark-consult
  :after (embark consult))

;;; In-buffer completion

(use-package corfu
  :init
  (global-corfu-mode)
  :bind (:map corfu-map
         ("SPC" . corfu-insert-separator)
         ("C-n" . corfu-next)
         ("C-p" . corfu-previous)))

(use-package corfu-popupinfo
  :ensure nil                           ; ships with corfu
  :after corfu
  :custom
  (corfu-popupinfo-delay '(0.25 . 0.1))
  (corfu-popupinfo-hide nil)
  :config
  (corfu-popupinfo-mode))

(use-package cape
  :init
  (add-hook 'completion-at-point-functions #'cape-dabbrev)
  (add-hook 'completion-at-point-functions #'cape-file))

(use-package kind-icon
  :if (display-graphic-p)
  :after corfu
  :config
  (add-to-list 'corfu-margin-formatters #'kind-icon-margin-formatter))

;;; Interface

(column-number-mode)
(setopt indicate-buffer-boundaries 'left
        view-lossage-auto-refresh t
        xterm-update-cursor t)

(blink-cursor-mode -1)

(setopt mouse-wheel-tilt-scroll t
        mouse-wheel-flip-direction t)
(pixel-scroll-precision-mode)
(when (display-graphic-p)
  (mouse-shift-adjust-mode)
  (context-menu-mode))

(setopt display-line-numbers-width 3)
(add-hook 'prog-mode-hook #'display-line-numbers-mode)
(add-hook 'text-mode-hook #'visual-line-mode)

(setopt global-hl-line-sticky-flag 'window)
(global-hl-line-mode)

(setopt show-paren-delay 0
        show-paren-style 'expression
        show-paren-context-when-offscreen 'overlay)

;;; Tab bar

;; Show the tab bar once there are two tabs, with a clock at its right end.
(setopt tab-bar-show 1
        display-time-format "%a %F %T"
        display-time-interval 1
        display-time-default-load-average nil)
(add-to-list 'tab-bar-format 'tab-bar-format-align-right 'append)
(add-to-list 'tab-bar-format 'tab-bar-format-global 'append)
(display-time-mode)

(use-package transient
  :ensure nil
  :bind ("C-c C-t" . tab-bar-transient)
  :config
  (transient-define-prefix tab-bar-transient ()
    "Tab bar menu."
    [["Creation"
      ("t" "new tab" tab-bar-new-tab)
      ("n" "next command in new tab" other-tab-prefix)]
     ["Movement"
      ("j" "jump to tab" tab-switch)
      ("h" "move left" tab-bar-move-tab-backward :transient t)
      ("l" "move right" tab-bar-move-tab :transient t)]]
    [["Management"
      ("r" "rename tab" tab-rename)]]
    [[""
      ("RET" "Done" transient-quit-one)]]))

;;; Theme and font

(use-package plasma-theme-sync
  :ensure nil
  :load-path "lisp"
  :custom
  (plasma-theme-sync-dark-theme 'modus-vivendi)
  (plasma-theme-sync-light-theme 'modus-operandi)
  :config
  (plasma-theme-sync-mode))

(set-face-attribute 'default nil :family "Iosevka Nerd Font" :height 140)

;;; Terminal

(use-package eat
  :custom
  (eat-term-name "xterm")
  :hook ((eshell-load . eat-eshell-mode)
         (eshell-load . eat-eshell-visual-command-mode)))

;;; Programming

(setopt treesit-enabled-modes t)

(add-hook 'prog-mode-hook #'electric-pair-local-mode)

(use-package project
  :ensure nil
  :custom
  (project-mode-line t))

(use-package eglot
  :ensure nil
  :defer t
  :custom
  (eglot-send-changes-idle-time 0.1)
  (eglot-extend-to-xref t)
  (eglot-events-buffer-config '(:size 0 :format full))
  (eglot-code-action-indicator "h")
  :config
  (setq-default eglot-workspace-configuration
                '((haskell (maxCompletions . 100))
                  (elixir  (maxCompletions . 100)))))

(use-package magit
  :bind ("C-x g" . magit-status))

(use-package markdown-mode :defer t)
(use-package yaml-mode :defer t)
(use-package json-mode :defer t)

;;; init.el ends here
