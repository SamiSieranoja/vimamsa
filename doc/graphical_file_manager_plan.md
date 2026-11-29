# Plan: graphical file manager

Status: proposed. No implementation has started.

Add a GTK-native graphical file manager as a separate, non-core module. Keep the current
buffer-backed file manager and its `, f` binding unchanged. The new browser opens with
`C , o`, follows Vimamsa's keyboard-first interaction style, and represents file
identity, selection and marks as model state rather than editable text lines.

This plan does not migrate or remove `FileManager` / `file.explorer`, and it does not
change the fuzzy filename search implemented by `FileFinder`. The three interfaces may
eventually share file-source models, but they remain separate user workflows. The
module should use a distinct id, action namespace and keyboard mode; this plan uses
`graphical_file_manager`, `gfile.*` and `gfile` as working names.

## Why change it

The current `FileManager` creates a normal Vimamsa buffer containing a header, `..`,
directory names, a blank separator and file names. It derives the active file from the
cursor's line and uses text tags for directories, Git state and deletion marks.

That gives keyboard control cheaply, but it also creates avoidable coupling:

- file identity is inferred from displayed text and the current line;
- selections must be translated from visual text ranges back into paths;
- sorting or refreshing rebuilds the text and then reconstructs cursor position;
- marks and Git state are GTK text tags rather than model properties;
- preview creates a scratch editor buffer and temporarily takes over another column;
- actions depend on `buf.module` or the global `FileManager.cur`;
- file-manager buffers participate in editor-buffer behavior they do not need;
- adding columns, icons, mouse selection or progress is awkward.

The new graphical alternative should use typed file entries and explicit selection
state. The list is not a `Gtk::TextView` or `GtkSource::View`; text/source widgets may
still be used inside the optional preview pane.

## User interface

`C , o` opens a full-height browser in the editor area:

```text
┌ /home/sami/project/src                         [search…] ┐
├────┬──────────────────────┬─────────┬──────────────┬─────┤
│    │ Name                 │ Size    │ Modified     │ Git │
├────┼──────────────────────┼─────────┼──────────────┼─────┤
│ 📁 │ ..                   │         │              │     │
│ 📁 │ components           │         │ Nov 29 10:42 │     │
│ rb │ editor.rb            │ 31 KB   │ Nov 29 09:14 │ M   │
│ md │ README.md            │ 12 KB   │ Nov 28 18:03 │     │
└────┴──────────────────────┴─────────┴──────────────┴─────┘
 Status: 2 directories, 18 files        Sort: Name ▲
```

The header contains:

- breadcrumb buttons for the current path;
- a path entry, shown on demand, for pasting or typing a location;
- a search/filter entry;
- a visible Preview toggle button;
- optional buttons for hidden files and display mode.

The body is a sortable file list. The Preview button opens/closes a pane on the right
through a `Gtk::Paned`. If the editor is currently in two-column mode, opening the
browser temporarily replaces that layout with the browser's list/preview layout; it
does not put preview into one of the existing editor columns. Closing the browser
restores the exact previous column layout, active window and buffers.

The bottom area contains:

- status: entry count, selection/mark count, current sort and background activity;
- a compact, always-visible key guide for the central actions, for example
  `j/k move  enter open  v select  m mark  a action  p preview  ? help`;
- a `?` help overlay listing every browser binding and its description from the action
  registry, so the guide cannot drift from actual bindings.

The browser should occupy the editor area or an editor-area overlay, not a separate
top-level modal window. Opening a file can therefore replace the browser naturally,
while a "keep open" disposition can leave it visible.

## GTK structure

Use GTK4 model/view widgets:

- `Gtk::ColumnView` for the file list;
- `Gio::ListStore` containing `FileEntry` objects;
- `Gtk::MultiSelection` for native multi-selection;
- `Gtk::CustomSorter` / sort-list model for actual typed values;
- `Gtk::FilterListModel` driven by `Gtk::SearchEntry`;
- `Gtk::Paned` for list and preview;
- `Gtk::Stack` for text, image, directory and unsupported previews;
- `Gtk::PopoverMenu` for context actions.

Each row is model data, not formatted text:

```ruby
FileEntry = Data.define(
  :path,
  :name,
  :kind,
  :size,
  :mtime,
  :git_status,
  :hidden,
  :symlink,
)
```

Use list-item factories to render an icon, filename and metadata. Sorting compares
`size` and `mtime` values rather than rendered strings. Identify entries and marks by
normalized absolute path, never row number or label text.

## Keyboard and mouse behavior

Use a new `gfile` mode and `gfile.*` action namespace. Do not reuse `fexp`: both file
managers can be installed and configured at the same time.

| Input | Behavior |
|---|---|
| `j` / `k`, arrows | Move the primary selection |
| `h` | Go to the parent directory |
| `l`, Enter | Enter a directory or open a file |
| `gg` / `G` | Select the first / last entry |
| `v` | Start/end visual range selection |
| `V` | Select every entry in the current directory view |
| `m` | Toggle a persistent mark and move down |
| Space | Toggle the current entry in native selection |
| `a` | Open the action chooser for selected/marked entries |
| `r` | Rename the current entry |
| `p` | Toggle preview (same action as the Preview button) |
| `o f` | Sort by filename |
| `o m` | Sort by modification time |
| `o s` | Sort by size, largest first |
| `o g` | Sort by Git status, untracked first |
| `/` | Focus the filter entry |
| `?` | Show complete browser help |
| Escape | Clear filter first, then close the browser |

Mouse behavior:

- single click selects;
- double click enters/opens;
- Ctrl/Shift-click changes multi-selection;
- column headers change sorting;
- breadcrumb buttons navigate;
- right click opens the same named actions in a context menu.

### Selection and marks

The browser supports three related but distinct concepts:

- the **cursor** is the primary row used by navigation and single-entry actions;
- **visual selection** is a contiguous range from an anchor to the cursor. Pressing `v`
  enters a browser-owned `gfile_visual` mode, `j`/`k` extend the range, and `v` or Escape
  returns to `gfile`. It follows Vimamsa's Visual workflow without requiring a text
  buffer or reusing the editor's buffer-specific `V` mode;
- **marks** are persistent, non-contiguous paths toggled with one `m` press per entry.

Starting an operation resolves targets in this order: marked paths, visual/native
selection, then the cursor entry. The confirmation or action chooser shows the exact
resolved list. Marks survive sorting and filtering, but navigating to another directory
clears them unless an operation such as cut/copy explicitly owns them.

Pressing `a` opens an action chooser containing only operations valid for all resolved
targets:

- open;
- rename (one target only);
- delete;
- cut;
- copy;
- zip to a new archive;
- back up to a configured/default destination;
- properties/details.

Direct bindings may be added for frequent operations, but they invoke the same named
actions and target resolver. In particular, deletion is no longer overloaded onto the
mark key: `m` selects targets, then the user deliberately chooses Delete.

Actions target the active browser controller rather than `buf.module`:

```ruby
reg_act("gfile.select", proc {
  vma.gui.graphical_file_manager&.activate_selection
}, "Open file or enter directory")
```

Focus entering the browser selects `gfile` mode and closing it restores the previous
mode. Form input temporarily owns keys while the search or path entry is focused.

## Architecture

### `FileBrowserController`

Own navigation and operation state without GTK row or editor-buffer knowledge:

```ruby
class FileBrowserController
  attr_reader :directory, :selection, :sort, :marked

  def open(directory)
  def enter(entry)
  def parent
  def refresh
  def activate_selection(disposition: :current_view)
  def toggle_mark(entries)
  def resolve_targets
  def run_action(action_id)
  def rename(entry, new_name)
  def delete(entries)
  def copy(entries)
  def cut(entries)
  def paste
  def zip(entries, destination)
  def backup(entries, destination)
end
```

The controller publishes immutable state/results to the view. It does not parse lines,
move a buffer cursor, apply text tags or address GTK tree paths.

### `DirectoryModel`

Reads a directory and returns typed entries:

```ruby
class DirectoryModel
  def entries(directory, show_hidden: false, cancellation: nil)
  end
end
```

Directory enumeration and stat calls may run in a worker. Every request has a generation
or cancellation token; navigating elsewhere invalidates old results. Large directories
are delivered to GTK in batches so one directory cannot block the main loop.

Failures such as permission denial, a disappearing entry or invalid UTF-8 filename are
represented explicitly. A single bad entry must not abort the listing.

### `FileBrowserView`

Builds GTK widgets and converts widget signals into controller operations:

```ruby
view.present_entries(entries)
view.select_path(path)
view.set_busy(true)
view.show_error(message)
view.close
```

The view owns focus, selection adapters, factories and column layout. It does not run
file operations itself.

### `PreviewController`

Loads bounded previews without creating a normal editor buffer. Preserve the current
limits of 200 lines and 64 KiB unless profiling suggests otherwise.

The preview stack supports:

- read-only source/text preview with syntax highlighting;
- scaled image preview;
- directory summary/list;
- metadata for binary or unsupported files;
- providers added by modules later.

Changing selection cancels or supersedes the previous request. The controller never
marks a previewed file as opened or adds it to buffer history.

## Opening files

The browser returns a domain result; core performs the actual open:

```ruby
FileBrowserResult.new(
  paths: selected_paths,
  disposition: :current_view,
)
```

Suggested dispositions:

- Enter/double click: current view and close the browser;
- Ctrl-Enter: other column;
- Shift-Enter: current view but keep the browser open;
- a multi-selection action: open all after an explicit limit/confirmation.

This removes direct manipulation of `vma.gui.windows` from file-browser logic and lets
core preserve its buffer, column and history invariants.

## File operations and safety

File operations use exact paths stored in entries:

- normalize and validate targets immediately before acting;
- treat symlinks distinctly from their targets;
- show one confirmation containing every deletion target;
- prefer a desktop trash service over permanent deletion when reliable and available;
- detect copy/move conflicts before starting and offer skip, rename or replace;
- validate rename as a single-directory operation and prevent accidental overwrite;
- create zip/backup outputs outside the source set and reject recursive self-inclusion;
- define backup as a normal copy to a user-selected/default destination, not a hidden
  versioning system; preserve metadata only when the selected backend supports it;
- report partial success with per-path errors;
- run large operations as owned, cancellable tasks with progress;
- refresh affected entries without resetting unrelated selection or scroll state;
- preserve marks across filtering and sorting because marks are keyed by path.

Never infer an operation target from visible text. Destructive actions retain the
project's existing confirmation requirements.

## Extensibility and module boundaries

Implement the graphical browser as a bundled, non-core module, disabled by default
during development. Its definition registers `gfile.*` actions, `gfile` mode, `C , o`,
the `gfile_visual` selection mode, menus/help and the editor-area tool through the
owner-aware module API. Disabling it must remove all registrations, close its surface,
cancel work and restore the previous editor layout.

The module uses core services for opening files, project lookup, task execution and
editor-area tool hosting. It should not reach directly into `vma.gui.windows` to save or
restore layouts. Make data sources and annotations extensible:

```ruby
ctx.provider(:file_source, "filesystem") { |request, cancellation| ... }
ctx.provider(:file_annotations, "git") { |request, cancellation| ... }
ctx.provider(:file_preview, "image") { |request, cancellation| ... }
```

The Git module supplies tracked/modified/ignored annotations. With Git disabled or
missing, the browser remains complete and the Git column is empty or hidden. Future
sources may include recent files, project files or remote locations without modifying
the list widget.

The work requires module/core services proposed in `doc/module_api_plan.md`:

- owned asynchronous tasks and cancellation;
- project lookup shared by file search, Git and LSP;
- a core service for opening paths in a requested disposition;
- file-source, annotation and preview providers;
- actions targeting the active tool/controller rather than the active text buffer.

The current `FileManager` remains core and unchanged for now. Core file opening must not
depend on either graphical-browser activation or its providers.

## Implementation plan

### Phase 1: module shell and typed model

- Add the `graphical_file_manager` module definition, actions, `gfile` mode and `C , o`
  binding without changing `FileManager` or `, f`.
- Add `FileEntry` and module-owned directory enumeration independent of `Buffer`.
- Implement sorting, hidden-file filtering and cancellation/generation handling.
- Add an editor-area tool host service if core does not yet have one.

Exit criterion: the module can be enabled/disabled repeatedly; its model tests do not
create a Vimamsa buffer; `, f` still opens the old interface.

### Phase 2: build the GTK browser

- Add controller, `Gtk::ColumnView`, model adapters, breadcrumb, status row and filter.
- Route `gfile.*` actions to the active graphical-browser controller.
- Add the compact key guide and generated `?` help overlay.
- Restore prior mode/focus deterministically on close.

Exit criterion: navigation, opening, sorting and filtering work without a file-manager
buffer or `buf.module`.

### Phase 3: visual selection, marks and file operations

- Add contiguous visual selection, native multi-selection and persistent path marks.
- Add the target resolver and action chooser.
- Implement rename, confirmation, delete, copy, cut and paste through the controller.
- Implement zip and backup through safe owned tasks.
- Add conflict handling, operation progress and partial-error reporting.
- Add mouse and context-menu access to the named actions.

Exit criterion: sorting/filtering never changes operation targets, and destructive
operations use the selected/marked paths shown in confirmation.

### Phase 4: preview and layout restoration

- Add the preview controller and stack.
- Port bounded text, directory and image previews without scratch buffers.
- Add the Preview button and `p` action as two controls of the same state.
- Cancel stale loads and preserve editor columns/buffer history.
- When the old editor layout has two columns, replace it while the browser is open and
  restore both buffers, active window and sizing exactly on close.
- Add the preview provider extension point if more than the built-in renderers need it.

Exit criterion: rapid selection changes cannot display an older result, and closing the
browser leaves no preview buffer, widget, task or changed editor layout.

### Phase 5: integrations and stabilization

- Move Git state to an annotation provider.
- Consider shared file sources with fuzzy `FileFinder` without merging their UIs.
- Add a Settings ▸ Modules entry and usage/setup description.
- Document `C , o`, selection/mark semantics and configurable backup destination.
- Decide from use and feedback whether the module should remain opt-in or become
  default-on; do not change `, f` as part of this plan.

Exit criterion: the graphical module works with Git and optional preview providers
disabled, leaves no owned resources after deactivation, and coexists with the old file
manager.

## Testing

### Model/controller tests

- directories before files and each supported sort order;
- hidden files, symlinks, broken links, permission errors and disappearing entries;
- path-based selection and marks across sort/filter/refresh;
- contiguous visual ranges in both navigation directions and target precedence between
  marks, visual/native selection and cursor;
- parent/child navigation and restoration of the previously opened file;
- cancellation/generation handling during rapid navigation;
- rename validation; copy/move conflicts; zip/backup destination validation; partial
  failure and deletion confirmation targets;
- open dispositions returned without manipulating GUI windows.

Use temporary directories and operate on real filesystem entries where practical.

### GTK integration tests

- `C , o` opens the graphical browser and selects `gfile` mode;
- `, f` still opens the existing buffer-backed file manager;
- keyboard and mouse selection address the same entry;
- `v` range selection and one-key `m` marking resolve the expected paths;
- the action chooser enables only operations valid for all targets;
- Enter enters directories and opens files;
- Escape clears filter before closing and restores mode/focus;
- column sorting and search update the view without losing path selection;
- Preview button and `p` stay synchronized;
- preview type changes and stale-preview cancellation;
- a pre-existing two-column layout is restored exactly after closing;
- generated help reflects registered bindings;
- closing/reopening leaves one browser and no stale subscriptions/tasks.

### Compatibility tests

- existing `fexp.*` action ids, custom bindings and `, f` behavior are unchanged;
- new `gfile.*` actions disappear cleanly when the module is disabled;
- opening binary files still delegates to the default application;
- browser works without Git and with an unavailable annotation provider;
- existing buffer/file history is unchanged by previewing;
- clean-VM run exercises the real GTK model/view and filesystem behavior.

## Decisions before implementation

The following decisions are settled by this revision:

- keep the current `FileManager` and `, f`;
- implement the graphical interface as a separate non-core module on `C , o`;
- use a temporary full editor-area surface, including replacing/restoring a two-column
  layout;
- expose preview through a visible button and a key action;
- support visual ranges, one-key persistent marking, rename, delete, cut, copy, zip and
  backup;
- show central bindings continuously and full generated help on `?`.

Open decisions:

1. Whether deletion means trash by default or retains permanent deletion. Prefer trash
   if the chosen API works consistently in the AppImage and supported desktops.
2. The default backup destination and whether it is configured per project or globally.
   Start with an explicit destination chooser plus a global last-used/default directory;
   do not invent repository-specific backup semantics.
3. Whether zip is implemented through Ruby's available archive library or an external
   `zip` process. Prefer a library only if it does not add a large unconditional core
   dependency; the module can declare an optional dependency/tool.
4. Whether to show hidden entries via a toggle, a binding, or both. Both is recommended;
   default remains hidden.

## Recommended first slice

Implement the module shell, `FileEntry`, `DirectoryModel` and controller navigation,
then render them in a minimal `Gtk::ColumnView` supporting `C , o`, `j`, `k`, `h`, `l`,
Enter, Escape and the compact help row. Do not share or migrate destructive behavior
from the old interface in that slice. This validates module ownership, editor-area
hosting, focus, mode dispatch and GTK model bindings while leaving `, f` as the reliable
fallback.
