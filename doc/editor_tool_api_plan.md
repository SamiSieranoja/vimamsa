# Plan: core APIs for graphical editor tools

Status: proposed. No core implementation has started.

The graphical file-manager prototype in `modules/graphical_file_manager/` works without
core changes by opening a separate non-modal GTK window and handling keys itself. To
deliver the intended in-editor experience cleanly, core needs a small tool-hosting API,
widget-independent keyboard routing, a path-opening service, and owned module
contributions.

This plan adds reusable capabilities for graphical tools. It must not add file-manager
policy, directory enumeration, selection semantics or file operations to core. The
existing buffer-backed `FileManager` and its `, f` binding remain unchanged.

## Goals

- Let a module temporarily replace the editor area with a GTK widget.
- Restore the exact editor layout, buffers, active column, focus and mode afterward.
- Let non-buffer widgets use named Vimamsa actions and key bindings.
- Give modules a supported way to open paths in a requested editor location.
- Remove all module-owned contributions and active tools on live disable.
- Keep the APIs useful for future graphical tools, not specific to file browsing.

## Non-goals

- Moving the existing file manager out of core.
- A general docking/layout framework or multiple simultaneous full-area tools.
- A stable wrapper for every GTK widget.
- Core implementations of copy, move, rename, archive or backup operations.
- Remote filesystems, plugin marketplaces or process isolation.
- Replacing buffers, actions or `KeyBindingTree` as the editor's main abstractions.

## Current constraints

### Editor area

`VMAgui#set_editor_area(widget)` already replaces the start child of the vertical
editor/minibuffer pane. It is intentionally low-level: it does not remember the prior
child or layout. One- and two-column layouts are assembled in `set_one_column` and
`set_two_column`, with additional nesting when file or outline panels are visible.

A module calling those methods directly would need to know about `@windows`, overlays,
panes, active columns, panel nesting and GTK reparenting order. A failure or disable at
the wrong point could leave the editor area empty or restore the wrong buffer.

### Keyboard routing

The main window's key controller ultimately sends events through the active
`VSourceView`, so normal named bindings assume an active buffer view. A graphical GTK
widget can install its own `Gtk::EventControllerKey`, as the prototype does, but then:

- bindings are not managed by `KeyBindingTree`;
- users cannot rebind them through normal configuration;
- they do not appear in key-binding help;
- mode badges and pending chords are not shared;
- module disable has to remove ad-hoc controllers itself.

`KeyBindingTree` can add modes and editor-scoped modes, but has no public mode removal
or balanced mode push/pop API.

### Opening files

Features currently call helpers such as `jump_to_file` and then manipulate columns or
windows themselves. There is no single public operation that means "open this path in
the current view, other column, new buffer or external application." A graphical tool
should return intent rather than mutate GUI internals.

### Ownership

The current module convention can manually unregister actions, keys and module-menu
items. Modes, hooks, key-event listeners, timers and arbitrary editor-area widgets do
not have consistent ownership/removal. This is addressed broadly by
`doc/module_api_plan.md` and `doc/registries_plan.md`; the tool API must use the same
owner model rather than invent another lifecycle.

## 1. Managed editor-area tools

Add a public API on `VMAgui`:

```ruby
handle = vma.gui.show_editor_tool(
  "graphical_file_manager",
  widget,
  focus: tree,
  key_mode: :gfile,
  close_on_open: true,
)

handle.close
```

Only one full editor-area tool is active in API 1. Calling `show_editor_tool` while a
different tool is active returns a structured `:tool_active` failure; it does not
silently destroy the first tool. Calling it again for the same id presents/focuses the
existing tool.

### `EditorToolHandle`

The returned handle exposes:

```ruby
handle.id
handle.widget
handle.active?
handle.close(reason: :user)
handle.on_close { |reason| ... }
```

`close` is idempotent. Reasons initially include `:user`, `:action`, `:module_disabled`,
`:editor_shutdown` and `:replaced`. Cleanup callbacks are isolated: one failure is
logged but does not prevent layout restoration or later callbacks.

### Layout snapshot

Opening a tool captures an opaque `EditorLayoutSnapshot` containing enough information
to restore:

- one- or two-column state;
- buffer id shown in every column;
- active column and current buffer;
- horizontal column split position;
- visible file, outline and keylog panels and their split positions;
- active editor widget/focus target;
- current keyboard mode and its owning buffer;
- editor-area/minibuffer split position if tool display affects it.

The snapshot is private core state. Modules cannot inspect or modify it. Restoration
must tolerate a captured buffer being closed while the tool is open: use the last valid
buffer, or create the normal empty buffer fallback, rather than raising.

### GTK structure

Prefer a `Gtk::Stack` as the start child of `@minibuf_vpane`:

- `editor` child: the existing editor/panel/column layout root;
- `tool:<id>` child: the active tool widget.

Switching stack children avoids repeatedly unparenting the complete editor layout. The
existing one/two-column and panel code continues to mutate the hidden `editor` child.
Closing the tool switches back to `editor`, restores state where necessary, removes the
tool child and restores focus.

If GTK behavior makes a stack impractical, the implementation may use disciplined
unparent/reparent operations, but the public handle/snapshot contract stays the same.

### Core methods

```ruby
vma.gui.show_editor_tool(id, widget, focus: nil, key_mode: nil, close_on_open: true)
vma.gui.close_editor_tool(id = nil, reason: :user)
vma.gui.editor_tool
vma.gui.editor_tool_active?(id = nil)
```

Unknown ids and attempts to close another tool return a result/error; they do not alter
the current tool.

## 2. Widget-independent key routing

Refactor the main-window key controller so translation and matching do not require
`buf.view.handle_key_event`.

The flow should be:

```text
GTK key event
  → common key-name/modifier translation
  → active key target
  → KeyBindingTree matching
  → named action
```

The active target is normally the current `VSourceView`. While an editor tool is active,
it is the tool handle. Text-entry widgets can temporarily opt out so GTK editing or
`FormInput` receives the key.

### Key-target contract

```ruby
handle.key_target = object

object.key_context       # :editor_tool
object.key_mode          # :gfile
object.accepts_key?(name, event:) # optional; true by default
```

Avoid exposing raw GTK events to module code when a normalized key name is sufficient.
All normal keys go through `KeyBindingTree`; only native text-entry editing bypasses it.

### Balanced mode API

Add:

```ruby
token = vma.kbd.push_mode(:gfile, owner: "module:graphical_file_manager")
vma.kbd.pop_mode(token)
vma.kbd.remove_mode(:gfile, owner: "module:graphical_file_manager")
```

Rules:

- `push_mode` records the prior mode and returns an opaque token.
- `pop_mode` restores only the state captured by that token and is idempotent.
- Tokens must close in stack order; an out-of-order close reports an error.
- Closing a tool pops its token before restoring buffer focus.
- Removing an active mode first closes/pops every owner scope using it.
- A module cannot remove a core or differently owned mode.

The graphical module may define `gfile` and `gfile_visual`, with `gfile_visual`
inheriting navigation behavior as appropriate.

### Help and mode display

Because tool bindings are normal `KeyBindingTree` entries:

- `custom.rb` can rebind them;
- key-binding reports categorize them with `module:graphical_file_manager`;
- the mode badge displays a module-supplied human name such as `FILES` or
  `FILES VISUAL`;
- a tool can query its effective bindings to generate its compact guide and full help.

Add a read-only query rather than parsing keymap source:

```ruby
vma.kbd.bindings(mode: :gfile, owner: "module:graphical_file_manager")
```

Keep the existing no-argument `bindings` behavior compatible.

## 3. Path-opening service

Add one core operation, probably on `Editor` or `BufferManager`:

```ruby
result = vma.open_path(
  path,
  disposition: :current_view,
  source: :graphical_file_manager,
)
```

Supported dispositions for API 1:

| Disposition | Behavior |
|---|---|
| `:current_view` | Open/select a text file in the active editor column |
| `:other_column` | Ensure a second column and open/select it there |
| `:new_buffer` | Open without changing column policy beyond normal buffer selection |
| `:external` | Delegate to the platform's default application |

The result is structured:

```ruby
OpenPathResult.new(
  status: :opened,       # :opened, :external, :cancelled, :failed
  path: absolute_path,
  buffer_id: 42,
  disposition: :current_view,
  error: nil,
)
```

### Responsibilities

The service owns:

- expansion/normalization and existence checks;
- directory rejection or a typed `:directory` result (tools navigate directories);
- text/binary detection;
- large-file confirmation;
- buffer reuse and file history;
- current/other-column manipulation;
- external application delegation;
- user-visible error reporting and a machine-readable result.

It must not close the caller's tool implicitly. The graphical module uses the result and
its own policy:

```ruby
result = vma.open_path(path, disposition: disposition, source: :graphical_file_manager)
tool.close(reason: :action) if result.opened? && close_after_open
```

This keeps tool lifecycle separate from document-opening policy.

## 4. Owned module contributions

Implement this through the shared activation context in `doc/module_api_plan.md`, not
as graphical-file-manager special cases:

```ruby
mod.activate do |ctx|
  ctx.mode("gfile", label: :gfile, parent: :command, name: "Files")
  ctx.mode("gfile_visual", label: :gfile_visual, parent: :gfile,
           name: "Files Visual")
  ctx.action("gfile.open", "Open graphical file manager") { open_browser }
  ctx.keys("graphical_file_manager", GFILE_BINDINGS)
  ctx.menu("Modules.Graphical File Manager", action: "gfile.open")
  ctx.on_cleanup { vma.gui.close_editor_tool("graphical_file_manager",
                                             reason: :module_disabled) }
end
```

Ownership covers:

- actions and aliases;
- bindings and modes;
- menu/help entries;
- tool handles;
- hooks/event subscriptions;
- timers, idle callbacks and background tasks;
- status indicators and other module-owned UI.

Disabling a module first stops its tasks/resources, closes its tool, restores editor
state, and then removes declarative registrations. A failed activation rolls back the
same contributions.

The graphical module can continue manual cleanup while the module manager is not yet
implemented, but the core APIs must not make manual cleanup the permanent contract.

## 5. Owned asynchronous tasks

This is not required to display the first in-editor list, but it is required before
large directories and file operations are considered production-ready.

```ruby
task = ctx.task("scan directory") do |cancel|
  # background work; check cancel.cancelled?
end

task.on_result_main { |result| ... }
task.cancel
```

Required semantics:

- work does not touch GTK or mutable buffers from the worker thread;
- results are delivered on the GTK main loop;
- a generation/request id lets the consumer discard stale results;
- module disable cancels all tasks and waits only for a small bounded interval;
- exceptions are logged with owner/task identity and surfaced as a failed result;
- subprocess tasks support argument arrays, timeout, stdout/stderr/status and
  cancellation without an implicit shell.

The graphical file manager uses this for directory scans, Git annotations, previews,
copy/move, zip and backup.

## APIs deliberately kept out of core

The following stay in the module or provider modules:

- `FileEntry` and directory enumeration;
- filtering, sorting, visual ranges and marks;
- file-list columns and row factories;
- preview layout and content limits;
- action chooser and file-operation policy;
- rename, delete, copy, cut, paste, archive and backup implementations;
- Git status calculation;
- the decision to close or retain the browser after opening a file.

Possible provider APIs such as `:file_annotations` and `:file_preview` belong to the
module API plan and can be added after the tool host is proven. They are not prerequisites
for embedding the prototype.

## Implementation phases

### Phase 1: editor tool host

- Add `EditorToolHandle` and opaque layout snapshots.
- Wrap the editor-area root in a `Gtk::Stack` or equivalent managed host.
- Implement show/close/query APIs and exact focus/layout restoration.
- Exercise one and two columns with every side-panel combination.

Exit criterion: a synthetic widget can replace and restore the editor area repeatedly
without changing buffers, active column, pane positions or focus.

### Phase 2: keyboard target and scoped modes

- Separate GTK key translation from `VSourceView` dispatch.
- Route tool keys directly through `KeyBindingTree`.
- Add balanced push/pop, owned mode removal and filtered binding introspection.
- Preserve text-entry/FormInput behavior.

Exit criterion: a synthetic tool uses named multi-key bindings, appears in help/mode
display, permits user rebinding and restores the previous buffer mode on close.

### Phase 3: path-opening service

- Inventory and consolidate existing path-opening flows.
- Add disposition handling and structured results.
- Switch the graphical module to the service without changing current file-opening
  behavior elsewhere.

Exit criterion: the tool opens text/binary/large/already-open files in current and other
columns without accessing GUI window internals.

### Phase 4: module ownership integration

- Connect tools, modes, actions, bindings, menus and UI cleanup to the module activation
  context.
- Make disable/failure rollback close active tools before removing their actions/modes.
- Migrate the graphical module from local key handling/manual ownership.

Exit criterion: three enable/open/disable cycles leave no tool, action, binding, mode,
controller, task or status item behind.

### Phase 5: asynchronous work

- Add owned task/cancellation primitives.
- Migrate directory scans and previews first, then file operations.
- Add progress/status integration and bounded shutdown.

Exit criterion: rapid navigation discards stale work, disabling during work is safe,
and no worker touches GTK off the main thread.

## Testing strategy

### Tool-host tests

- show, repeated show, close and repeated close;
- rejection while another tool is active;
- one/two-column snapshots, split positions and active column;
- file, outline and keylog panel combinations;
- captured buffer closed while tool is active;
- focus restoration and editor shutdown with a tool open;
- tool widget or close callback raising an exception.

### Keyboard tests

- tool key events do not pass through to the hidden buffer;
- actions, counts and multi-key chords use normal matching;
- `gfile`/`gfile_visual` push/pop and mode badge behavior;
- text entries receive typing and return control afterward;
- custom rebinding and generated help use effective bindings;
- removing a differently owned or active mode fails safely.

### Path-opening tests

- relative/absolute/missing/directory paths;
- current and other-column dispositions;
- already-open file reuse and file-history behavior;
- binary external delegation;
- large-file accept/cancel;
- failure result without unintended tool closure.

### Ownership/task tests

- module disable with its tool open;
- activation failure after showing a tool;
- cancel directory scan/preview/process during disable;
- stale result after closing/reopening;
- no remaining actions, keys, modes, menu items, GTK controllers or tasks.

Run targeted headless tests during each phase, then the full suite in the clean test VM.
GTK focus, pane restoration and real key events need at least one visible-VM run before
the graphical module switches away from its prototype window.

## Compatibility and rollout

- Keep the prototype's separate window until Phases 1–3 are stable.
- Keep `, f`, `file.explorer`, `fexp.*` and the existing `FileManager` unchanged.
- Keep `C , o` and `gfile.*` for the graphical module.
- Put embedding behind a temporary module setting during migration so the window remains
  a fallback.
- Do not make the graphical module default-on as part of these core changes.
- Preserve the low-level `set_editor_area` internally if other core code needs it, but
  modules use only the managed handle API.

## Recommended first slice

Implement only `EditorToolHandle`, a layout snapshot and a managed `Gtk::Stack` host.
Embed a synthetic label/button widget in tests and prove restoration for one column,
two columns and visible side panels. Do not connect the graphical file manager or change
keyboard routing in that commit. This isolates the highest-risk GTK layout change before
module lifecycle and key dispatch are involved.
