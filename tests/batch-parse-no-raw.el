;;; batch-parse-no-raw.el --- Batch script to parse pytest output without raw section -*- lexical-binding: t -*-

;; Usage: emacs -batch -l batch-parse-no-raw.el --eval "(batch-parse-pytest-output-no-raw \"input.txt\")"

(setq debug-on-error t)

;; Load pytest-mode
(load-file (expand-file-name "../pytest-mode.el"
                            (file-name-directory load-file-name)))

(require 'magit-section nil t)

(defun batch-parse-pytest-output-no-raw (input-file)
  "Parse pytest output from INPUT-FILE and print rendered buffer to stdout.
Does NOT include the raw output section."
  (unless (file-exists-p input-file)
    (error "Input file does not exist: %s" input-file))

  (let* ((output (with-temp-buffer
                   (insert-file-contents input-file)
                   (buffer-string)))
         (results (pytest-mode--parse-output output))
         (buffer-content nil))

    ;; Render the buffer content
    (with-temp-buffer
      ;; Set up the mode if available
      (when (fboundp 'pytest-mode-results-mode)
        (pytest-mode-results-mode))

      ;; Render using magit-sections if available, but WITHOUT raw output
      (if (featurep 'magit-section)
          (progn
            ;; Temporarily override the render function to exclude raw output
            (let ((pytest-mode--last-output output))
              (let ((inhibit-read-only t))
                (erase-buffer)
                (magit-insert-section (pytest-root)
                  (magit-insert-heading
                    (format "Test Results: %s" (or nil "nil")))

                  (let* ((total (length results))
                         (passed (cl-count-if (lambda (r) (equal (pytest-mode-result-status r) "PASSED")) results))
                         (failed (cl-count-if (lambda (r) (equal (pytest-mode-result-status r) "FAILED")) results))
                         (skipped (cl-count-if (lambda (r) (equal (pytest-mode-result-status r) "SKIPPED")) results))
                         (errors (cl-count-if (lambda (r) (equal (pytest-mode-result-status r) "ERROR")) results)))

                    ;; Summary line
                    (insert "\n")
                    (insert (format "Total: %d | " total))
                    (when (> passed 0)
                      (insert (propertize (format "✓ Passed: %d " passed) 'face 'success)))
                    (when (> failed 0)
                      (insert (propertize (format "✗ Failed: %d " failed) 'face 'error)))
                    (when (> skipped 0)
                      (insert (propertize (format "⊘ Skipped: %d " skipped) 'face 'warning)))
                    (when (> errors 0)
                      (insert (propertize (format "⚠ Errors: %d " errors) 'face 'error)))
                    (insert "\n\n"))

                  ;; Failed tests
                  (let ((failed-tests (cl-remove-if-not (lambda (r) (member (pytest-mode-result-status r) '("FAILED" "ERROR"))) results)))
                    (when failed-tests
                      (magit-insert-section (failed)
                        (magit-insert-heading
                          (propertize (format "❌ Failed Tests (%d)" (length failed-tests)) 'face 'error))
                        (dolist (test (nreverse failed-tests))
                          (magit-insert-section (test test)
                            (magit-insert-heading
                              (propertize (format "  %s" (pytest-mode-result-name test)) 'face '(bold error)))

                            ;; Show error details if available
                            (when (pytest-mode-result-error test)
                              (let ((failure-parts (pytest-mode--split-failure-details (pytest-mode-result-error test))))

                                ;; Extract and show AssertionError if present
                                (when (plist-get failure-parts :traceback)
                                  (let ((traceback-text (plist-get failure-parts :traceback))
                                        (error-summary nil))
                                    ;; Try to extract just the assertion error
                                    (when (string-match "E[[:space:]]+\\(AssertionError:.*\\)$" traceback-text)
                                      (setq error-summary (match-string 1 traceback-text)))
                                    (when (string-match "E[[:space:]]+\\(RuntimeError:.*\\)$" traceback-text)
                                      (setq error-summary (match-string 1 traceback-text)))

                                    (magit-insert-section (traceback)
                                      (magit-insert-heading
                                        (propertize (format "    🐛 %s" (or error-summary "Test failure")) 'face 'error))
                                      (insert (pytest-mode--indent-text traceback-text 6))
                                      (insert "\n"))))

                                ;; Stdout section
                                (when (plist-get failure-parts :stdout)
                                  (insert (propertize "    📤 stdout\n" 'face 'warning))
                                  (insert (pytest-mode--indent-text (plist-get failure-parts :stdout) 6))
                                  (insert "\n"))

                                ;; Stderr section
                                (when (plist-get failure-parts :stderr)
                                  (insert (propertize "    📢 stderr\n" 'face 'warning))
                                  (insert (pytest-mode--indent-text (plist-get failure-parts :stderr) 6))
                                  (insert "\n")))))))))

                  ;; Passed tests
                  (let ((passed-tests (cl-remove-if-not (lambda (r) (equal (pytest-mode-result-status r) "PASSED")) results)))
                    (when passed-tests
                      (magit-insert-section (passed)
                        (magit-insert-heading
                          (propertize (format "✅ Passed Tests (%d)" (length passed-tests)) 'face 'success))
                        (dolist (test (nreverse passed-tests))
                          (magit-insert-section (test test)
                            (insert (propertize (format "  %s\n" (pytest-mode-result-name test)) 'face 'success)))))))

                  ;; Skipped tests
                  (let ((skipped-tests (cl-remove-if-not (lambda (r) (equal (pytest-mode-result-status r) "SKIPPED")) results)))
                    (when skipped-tests
                      (magit-insert-section (skipped)
                        (magit-insert-heading
                          (propertize (format "⊘ Skipped Tests (%d)" (length skipped-tests)) 'face 'warning))
                        (dolist (test (nreverse skipped-tests))
                          (magit-insert-section (test test)
                            (insert (propertize (format "  %s\n" (pytest-mode-result-name test)) 'face 'warning)))))))))

              (setq buffer-content (buffer-string))))

        ;; Fallback: create simple text output without magit
        (progn
          (insert "Test Results\n")
          (insert "============\n\n")
          (insert (format "Total: %d tests\n\n" (length results)))

          (let ((passed 0) (failed 0) (skipped 0) (errors 0))
            (dolist (result results)
              (pcase (pytest-mode-result-status result)
                ("PASSED" (setq passed (1+ passed)))
                ("FAILED" (setq failed (1+ failed)))
                ("SKIPPED" (setq skipped (1+ skipped)))
                ("ERROR" (setq errors (1+ errors)))))

            (insert (format "Passed: %d | Failed: %d | Skipped: %d | Errors: %d\n\n"
                           passed failed skipped errors)))

          (insert "\nDetailed Results:\n")
          (insert "-----------------\n")
          (dolist (result results)
            (insert (format "\n%s [%s]\n"
                           (pytest-mode-result-name result)
                           (pytest-mode-result-status result)))
            (when (pytest-mode-result-error result)
              (insert "  Error: ")
              (if (string-match "AssertionError: \\(.*\\)" (pytest-mode-result-error result))
                  (insert (format "AssertionError: %s\n" (match-string 1 (pytest-mode-result-error result))))
                (insert (format "%s\n"
                               (substring (pytest-mode-result-error result) 0
                                        (min 100 (length (pytest-mode-result-error result)))))))))

          (setq buffer-content (buffer-string))))

      ;; Print the buffer content to stdout
      (princ buffer-content))))

(provide 'batch-parse-no-raw)