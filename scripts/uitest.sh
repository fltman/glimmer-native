#!/bin/zsh
# Retired (2026-11-26, the coordinator's decision): the XCUITest flows (new document, paint, undo, save, export) moved
# the real pointer and typed system-wide, outside the series' safe input (keys only to the test copy's pid, checked in
# front), and built and drove the app with neither the build lock nor the GUI lock. The GUI scripts cover its flows
# in a guest copy, all but painting with the brush by the pointer: test-accessibility.sh, test-psd-save-panel.sh,
# test-psd-import.sh, test-agent-coverage.sh, test-linked-restart.sh. The UI test target stays in the project,
# unused (docs/TESTING-NOTES.md).
echo "scripts/uitest.sh is retired: XCUITest moves the real pointer and types system-wide. The GUI scripts cover its flows except brush painting: test-accessibility.sh, test-psd-save-panel.sh, test-psd-import.sh, test-agent-coverage.sh, test-linked-restart.sh."
exit 2
