import React from "react";

export function TerminalHelp({ id, active }: { id: string; active: boolean }) {
  return (
    <div
      className="agent-tab-panel terminal-help"
      role="tabpanel"
      id={`${id}-help-panel`}
      aria-labelledby={`${id}-help-tab`}
      hidden={!active}
    >
      <div className="terminal-help-content">
        <section>
          <h3>Keyboard control</h3>
          <p>
            Terminals take keyboard control automatically when opened, unless
            another viewer already controls the session. Click inside the
            terminal before using keyboard shortcuts.
          </p>
          <p>
            Press <kbd>⇧⌘S</kbd> on Mac or <kbd>Ctrl+Shift+S</kbd> on Windows and
            Linux to open a new shell in this workspace.
          </p>
          <p>
            <strong>Release control</strong> returns to view-only. Closing this
            panel leaves the session running. Click{" "}
            <strong>Take control</strong> to enable input again after releasing
            it. Taking control moves keyboard and mouse control to this
            connection; any previous controller becomes view-only.
          </p>
        </section>
        <section>
          <h3>Copy mode and scrollback</h3>
          <p>
            In view-only mode, scroll and select history independently without
            taking control or moving the controller’s screen. New output follows
            automatically at the bottom; scrolling up or selecting text holds
            your place. <strong>Jump to bottom</strong> resumes the latest
            output.
          </p>
          <p>
            Click <strong>Jump to bottom</strong> to clear your selection, leave
            history browsing, and return to the latest live output.
          </p>
          <p>
            Drag the scrollbar on the right of the terminal to browse loaded
            output history. The scrollback limit defaults to 20,000 lines and
            can be changed in tmux settings. Inside tmux, use the inner
            scrollbar to browse its history. Dragging it enters copy mode; press{" "}
            <kbd>q</kbd>, <kbd>Esc</kbd>, or <kbd>Enter</kbd> to return to live
            output.
          </p>
          <p>
            In terminal copy mode, arrow keys move a cursor through previous
            output instead of reaching the running application. A{" "}
            <code>[position/total]</code> marker appears in the upper-right
            corner.
          </p>
          <table aria-label="Copy-mode keyboard shortcuts">
            <thead>
              <tr>
                <th>Action</th>
                <th>Shortcut</th>
              </tr>
            </thead>
            <tbody>
              <tr>
                <td>Enter copy mode</td>
                <td>
                  <kbd>Ctrl+B</kbd>, release, then <kbd>[</kbd> — or scroll up
                </td>
              </tr>
              <tr>
                <td>Move through output</td>
                <td>Arrow keys</td>
              </tr>
              <tr>
                <td>Scroll a page</td>
                <td>
                  <kbd>Page Up</kbd> / <kbd>Page Down</kbd>
                </td>
              </tr>
              <tr>
                <td>Exit copy mode</td>
                <td>
                  <kbd>q</kbd>, <kbd>Esc</kbd>, or <kbd>Enter</kbd>
                </td>
              </tr>
            </tbody>
          </table>
          <p>
            Exit copy mode before using arrow keys to choose an approval option.
            Outside copy mode, these keys go to the running application.
          </p>
          <p>
            For more tmux keyboard commands, such as searching in copy mode, see
            tmux’s{" "}
            <a
              href="https://github.com/tmux/tmux/wiki/Getting-Started"
              target="_blank"
              rel="noreferrer"
            >
              Getting Started guide
            </a>
            . Mouse selection here works as described in this help, not as in
            tmux’s defaults.
          </p>
        </section>
        <section>
          <h3>Copying text</h3>
          <p>
            Drag to select text, double-click to select a word, or triple-click
            to select a line without holding a modifier key. Shift-click to
            extend a selection in terminal history to the clicked point. A
            single click goes to the running application. Clicking{" "}
            <strong>Copy selection</strong> copies the text and exits text
            selection.
          </p>
          <p>
            Click <strong>Select text</strong> to open a history snapshot. Drag
            beyond its top or bottom edge to scroll while extending your
            selection. Copy it normally or click <strong>Copy output</strong>.
            Click <strong>Exit text selection</strong> to return to the live
            terminal.
          </p>
          <ul>
            <li>
              <strong>Mac:</strong> drag to select text, then press{" "}
              <kbd>⌘C</kbd>.
            </li>
            <li>
              <strong>Windows and Linux:</strong> drag to select text, then
              press <kbd>Ctrl+Shift+C</kbd>.
            </li>
          </ul>
          <p>
            Outside select mode, you can also hold <kbd>Option</kbd> on Mac or{" "}
            <kbd>Shift</kbd> on Windows and Linux while dragging to select text.
            Scrolling works as usual in either mode.
          </p>
        </section>
        <section>
          <h3>Copy output</h3>
          <p>
            Copies the output currently loaded in the terminal directly to your
            clipboard. You can then paste it into another app.
          </p>
          <p>
            If you select text first, the button changes to{" "}
            <strong>Copy selection</strong> and copies only the selected text.
          </p>
        </section>
        <section>
          <h3>Text view</h3>
          <p>
            Opens a plain-text history snapshot in place of the terminal. Use
            normal browser text selection and copying to copy a specific passage
            without the terminal’s selection shortcuts.
          </p>
          <p>
            The snapshot does not update automatically. Click{" "}
            <strong>Refresh text</strong> to include newer output, or{" "}
            <strong>Hide text view</strong> to close it.
          </p>
        </section>
      </div>
    </div>
  );
}
