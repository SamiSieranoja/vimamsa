# Plan: a first-class API for modules

Status: proposed. No implementation has started.

This plan covers the programming API and lifecycle for modules. The module settings
UI is planned separately in `doc/modules_settings_plan.md`, and owner-aware definition
registries are planned in `doc/registries_plan.md`. Those plans should be implemented
as parts of the same module system rather than as independent loaders.

## Goal

Make a module a named object with validated metadata and an explicit lifecycle. Core,
the settings UI, tests, and user configuration should all go through one module manager.
Enabling and disabling a module must be predictable, failures must not break editor
startup, and registrations made by a module must be attributable and removable.

Keep the project's intended escape hatch: a module remains ordinary Ruby and may use
the existing internal APIs. The new API supplies a reliable common path; it is not a
sandbox or a claim that every editor capability must be wrapped first.

## Current API and call paths

A module is currently inferred from files in `modules/<id>/`:

- `lib/vimamsa/editor.rb` scans every directory at startup, reads
  `cnf.modules.<id>.enabled`, `load`s `<id>.rb`, and calls `<id>_init` if that private
  method exists.
- `lib/vimamsa/gui_settings.rb` performs a second scan. It loads `<id>_info.rb`, calls
  `<id>_info`, and independently repeats the live enable/disable logic.
- Metadata is an unvalidated hash. The seven current info files expose only `name:` and
  `no_restart:`.
- Runtime contributions use unrelated APIs: `reg_act`, `add_keys`,
  `Menu#add_module_action`, `Hook#register`, and direct mutation of editor/GTK state.
- Disabling calls `<id>_disable`. Every module manually removes its actions, keys and
  menu items. Hooks and key-event listeners cannot be removed, so color highlighting
  and dictation register them once in globals and gate callbacks with flags.
- Tests load module files and call lifecycle functions directly. They therefore test
  individual conventions, not the real discovery and transition path.

The current implementation is small and understandable, but the conventions have
become an implicit API spread across the editor, settings dialog, seven modules, and
tests.

## Problems to solve

### Lifecycle and state

- Startup and the settings dialog duplicate discovery and activation behavior and can
  drift.
- There is no authoritative `discovered`, `loaded`, `active`, `failed`, or `disabled`
  state. Configuration is being used as both user intent and runtime truth.
- Module loading and initialization are not isolated with per-module error handling.
  One exception can interrupt startup; a partially initialized module is left behind.
- Repeated `load` reopens classes and redefines top-level methods. Idempotency depends
  on each module's global guards and on callers remembering not to initialize twice.
- `no_restart` describes UI behavior rather than a lifecycle capability. All current
  modules claim it even though cleanup is incomplete for some resources.

### Ownership and cleanup

- Init and disable contain mirrored lists which can silently diverge. Action
  registration also overwrites an existing id instead of reporting ownership conflict.
- Hooks and `KeyBindingTree#on` return no subscription handle, so they cannot be
  detached. Minor modes likewise have no module-owned removal path.
- A failed init needs rollback of everything registered before the failure, not merely
  a later best-effort disable.
- Module-specific resource cleanup, such as stopping dictation sessions/workers and
  clearing buffer decorations, is different from registration cleanup and should be
  explicit.

### Contract and discoverability

- Dynamic method names are not validated until they are called and all module methods
  share the `Vimamsa` namespace. A directory rename changes the API implicitly.
- Metadata has no schema, API compatibility version, default-enabled policy,
  dependencies, declared actions, or structured requirements.
- Modules can add entries only to the top-level Modules menu. Other extension points
  require core special cases or direct access to implementation objects.
- A disabled module's action is indistinguishable from a typo (`Unknown action`), even
  when the action could tell the user which module to enable.
- There is no single inspection surface for diagnostics, the command line, or tests.

## Proposed public API

### 1. Explicit definition

Add `lib/vimamsa/module_manager.rb` and expose `vma.modules`. A module definition is
registered from one entry file:

```ruby
Vimamsa.define_module("tts", api: 1) do |mod|
  mod.name = "Text to Speech"
  mod.description = "Reads the selection or current line using Piper."
  mod.live_reload = true
  mod.default_enabled = false
  mod.actions = ["tts.speak_selection", "tts.stop"]
  mod.requirements = [
    { id: "piper", text: "Piper TTS engine", check: proc { which("piper") } },
    { id: "aplay", text: "ALSA playback utility", check: proc { which("aplay") } },
  ]

  mod.activate do |ctx|
    ctx.action("tts.speak_selection", "Speak selected text") { tts_speak_selection }
    ctx.action("tts.stop", "Stop speaking") { tts_stop }
    ctx.keys("tts", "V , s" => "tts.speak_selection", "C , q" => "tts.stop")
    ctx.menu("Modules.Speak Selection", action: "tts.speak_selection")
  end

  mod.deactivate do |_ctx|
    tts_stop                         # resource cleanup only
  end
end
```

The block DSL should only build a `ModuleDefinition`; it must not activate features as
a side effect. The definition exposes read-only normalized metadata after registration.
Use strings for stable ids and reject ids that do not match `[a-z][a-z0-9_]*`.

Keep the entry file at `modules/<id>/<id>.rb` initially. Consolidate `_info.rb` into the
entry definition once the settings UI can read definitions without activating them.
This avoids two executable files and two global methods per module.

### 2. One manager and one state machine

`ModuleManager` owns discovery, definitions and transitions:

```ruby
vma.modules.discover
vma.modules.ids
vma.modules.definition("tts")
vma.modules.status("tts")       # :discovered, :inactive, :activating,
                                 # :active, :deactivating, or :failed
vma.modules.enable("tts")       # persist intent, then activate if live
vma.modules.disable("tts")
vma.modules.activate("tts")     # runtime transition only
vma.modules.deactivate("tts")
vma.modules.with_active("tts") { ... } # test/helper scope
vma.modules.diagnostics("tts")  # status, error, requirements, contributions
```

Rules:

- Only the manager loads entry files or invokes lifecycle blocks. `Editor#start`, the
  settings UI, tests, and commands never reproduce this logic.
- Discovery is deterministic (sorted bundled module directories) and validates that
  the file registers exactly one definition with the expected id.
- Loading a definition is separate from activation. Definition files must be cheap and
  must not start processes, register actions, touch buffers, or build GTK widgets.
- `activate` and `deactivate` are idempotent. Re-entrant or invalid transitions return a
  structured result instead of running callbacks twice.
- Keep configured intent (`enabled?`) separate from runtime status (`active?`). A
  restart-only or failed module can be enabled but inactive, and the UI can explain why.
- Catch `StandardError` around each definition load and lifecycle callback, record the
  exception and backtrace, show one concise message, log details, and continue loading
  other modules. Do not catch process-control exceptions such as `SystemExit`.
- If activation fails, roll back all contributions recorded so far, call an optional
  failed-activation cleanup block, and mark the module `:failed`.
- `enable` changes `cnf` only after validation. Persistence remains the caller's choice
  so a multi-module settings dialog can save once.

### 3. An activation context with ownership

The `ctx` passed to lifecycle blocks is the supported registration surface. Initially
it wraps existing APIs rather than replacing them:

```ruby
ctx.action(id, description, **options, &block)
ctx.keys(category, mapping)
ctx.menu(path, action:, label: nil)
ctx.hook(event, weight: 0, &block)
ctx.event(source, event, &block)       # for KeyBindingTree#on and similar emitters
ctx.mode(name, label:, parent:)
ctx.setting(key, **definition)
ctx.on_cleanup { ... }                 # LIFO resource cleanup
```

Every contribution records owner `module:<id>`. `ctx.on_cleanup` is for resources the
registries cannot infer: workers, timers, subprocesses, temporary widgets, and buffer
decorations. It runs in reverse order during rollback and deactivation, even if one
cleanup callback fails.

Implement ownership through `doc/registries_plan.md`, but extend that plan to all
subscription-like APIs:

- `Hook#register` and `KeyBindingTree#on` return an opaque subscription with `remove`.
- Action registration rejects a duplicate id and identifies both owners.
- Bindings, modes, menus, settings and other registry entries record their owner.
- Removing an owner removes only contributions still owned by it; it must not delete a
  later user override.
- `ModuleManager#deactivate` runs resource cleanup first, then removes owned declarative
  contributions. This prevents callbacks from firing against already removed actions.

Direct use of `reg_act`, `bindkey`, internal objects, and GTK remains possible for
advanced modules. Code that bypasses `ctx` must register its own cleanup, and diagnostics
should label it as untracked rather than pretending it can be safely unloaded.

### 3a. Extension API features to add

Do not turn every interaction into a hook. The API needs four distinct mechanisms:

- **events/hooks** announce that something happened; zero or many listeners observe it;
- **providers** answer a request and may return or stream results;
- **registries** contribute named definitions such as actions, settings and menus;
- **services** perform one authoritative core operation such as editing a buffer or
  opening a result view.

Keeping these separate makes return values, ownership, ordering and errors explicit.

#### Owned event subscriptions

Replace fire-and-forget `Hook#register` and `KeyBindingTree#on` registrations with
removable subscriptions. Preserve the existing calls through compatibility wrappers.

```ruby
sub = ctx.on(:buffer_saved, priority: 0) { |event| ... }
sub.remove
```

Event objects should use keyword-style readers and remain valid only for the callback.
They carry stable domain objects and relevant before/after values rather than GTK
widgets where possible. Event delivery rules:

- callbacks run in registration order within priority; priority is reserved for cases
  with a real ordering requirement and defaults to zero;
- one listener failure is logged against its owner and does not prevent later listeners;
- notifications are not cancellable and their return values are ignored;
- UI-related events run on the GTK thread; background producers marshal before publish;
- removing a subscription during delivery prevents future deliveries, not the current
  callback;
- deactivation removes every subscription before module code can be unloaded/reloaded.

Normalize the current hook names and add the events needed by planned modules:

| Event | Payload | Why modules need it |
|---|---|---|
| `:editor_ready` | editor | Replacement for `:after_init`; safe point for features needing the first buffer/view |
| `:editor_shutting_down` | reason | Stop workers and flush module-owned state before GTK teardown |
| `:buffer_opened` | buffer, source | Initialize per-buffer state and schedule analysis |
| `:buffer_activated` | buffer, previous_buffer | Replacement for ambiguous `:change_buffer` |
| `:buffer_closing` | buffer | Cancel tasks and remove view/buffer decorations before destruction |
| `:buffer_closed` | buffer identity/path snapshot | Observe closure without relying on a live view |
| `:buffer_changed` | buffer, changeset, revision | Incremental highlighting, completion and diagnostics; coalescing is a subscriber concern initially |
| `:buffer_saved` | buffer, path, revision | Re-indexing, formatter/linter follow-up and repository integrations |
| `:buffer_language_changed` | buffer, old/new language | Start or switch language-specific providers |
| `:selection_changed` | buffer, old/new range | Optional UI modules; should be debounced by subscribers |
| `:mode_changed` | old/new mode, buffer | Replace direct `vma.kbd.on(:mode_changed)` use |
| `:project_changed` | buffer, old/new project root | Start project services in the correct directory |
| `:view_created` | core view handle, buffer | Attach decorations that genuinely require a view |
| `:view_destroying` | core view handle, buffer | Deterministic widget/tag cleanup |

Keep `:visual_mode_ending` only as a compatibility event. New code should react to a
selection/mode transition expressed in domain terms. Rename existing hooks gradually;
do not publish both names forever without a deprecation/removal version.

Avoid broad veto hooks such as `:before_save` returning false. They create hidden
control flow and ambiguous ordering. Operations that may transform or reject data need
an explicit interceptor pipeline.

#### Interceptor pipelines for controlled operations

Add narrowly scoped, ordered pipelines where a module must influence an operation:

```ruby
ctx.intercept(:before_save, priority: 0) do |request|
  # return request unchanged, a replacement request, or a typed rejection
end
```

API 1 should add only:

- `:before_save`: receives an immutable save request (buffer, destination, revision,
  encoding/newline policy) and may return a transformed request or typed rejection;
- `:before_open`: may claim a recognized format by returning an opener result, but must
  not make normal file opening depend on a module;
- `:before_action`: diagnostics/instrumentation only at first; it must not rewrite
  actions until a concrete use case justifies that complexity.

Pipelines run sequentially, identify the interceptor that rejected/failed, and never
silently swallow an operation. Encryption remains a core interceptor because safe file
handling cannot depend on an optional module. Auto-format-on-save could be a module
interceptor later; manual formatting needs only an action and buffer transformation.

#### Provider APIs

Providers are a better fit than hooks when core asks a question. Add registries with a
small common lifecycle: `supports?(request)`, `call(request, cancellation:)`, owner,
priority, and optional asynchronous result streaming.

```ruby
ctx.provider(:completion, "lsp", priority: 50) do |request, cancellation|
  # emit CompletionItem values; never manipulate the popup directly
end
```

Recommended provider types:

| Provider | Request/result | First consumer |
|---|---|---|
| `:completion` | buffer snapshot + position → completion items | LSP, buffer words |
| `:symbols` | buffer/project snapshot → symbol tree | LSP, Markdown outline |
| `:definition` | buffer snapshot + position → locations | LSP and future tags provider |
| `:diagnostics` | buffer revision → diagnostic batches | LSP and future linters |
| `:file_source` | project/query → file candidates | filesystem, Git tracked files, history |
| `:content_search` | project/query/options → match stream | ack and future ripgrep provider |
| `:inline_renderer` | link/content descriptor → render handle or unsupported | images, audio controls, embedded widgets |
| `:formatter` | language + buffer snapshot → text edits/result | auto-format backends |

Requests include an immutable buffer snapshot and revision so stale asynchronous results
can be discarded. Cancellation is mandatory for completion, symbols, diagnostics,
search and file sources. The UI/controller owns presentation, selection and applying
results; providers do not reach into GTK widgets. Multiple providers may contribute
where merging is meaningful, while authoritative operations such as formatting select
one provider explicitly and report ambiguity.

#### Core services exposed to modules

Modules need safe operations, not raw object graph access for every common task. Add
small services only where extraction demonstrates a need:

```ruby
ctx.services.buffers.apply_edits(buffer, edits, expected_revision:, undo_label:)
ctx.services.results.open_locations(title:, locations:)
ctx.services.diff.open(text:, name:, base_dir:)
ctx.services.projects.for_buffer(buffer)
ctx.services.tasks.run(command, cwd:, env:, cancellation:)
ctx.services.ui.notify(message, severity:)
ctx.services.ui.run_on_main { ... }
```

Important service contracts:

- `apply_edits` validates the expected revision, applies all edits atomically, creates
  one undo unit and defines cursor/selection mapping. Formatters and asynchronous tools
  should not call `Buffer#replace` piecemeal.
- task execution uses argument arrays by default, captures stdout/stderr separately,
  supports cancellation/timeouts and never invokes a shell unless explicitly requested;
- project lookup is shared core policy, so ack, Git and LSP agree on roots;
- location, diff and picker results are domain data; core chooses the current GUI;
- UI handles created for modules are disposable and registered with the activation
  context for cleanup.

This does not hide all internals. It stabilizes the operations most likely to otherwise
be copied or performed unsafely by several modules.

#### Contribution APIs and missing pieces

In addition to the `ctx` calls listed above, add:

- `ctx.command` only if command-line names become distinct from actions; until then an
  action plus normal command-line action completion is sufficient;
- `ctx.status_item(id, ...)` for owned status indicators instead of module-specific GUI
  calls, with automatic removal on deactivate;
- `ctx.decoration(id, buffer:, ...)` for owned text tags/gutter marks once color
  highlighting or diagnostics is migrated;
- `ctx.timer` and `ctx.idle` wrappers whose GLib sources are cancelled automatically;
- `ctx.task` for owned threads/processes with cancellation and a bounded shutdown wait;
- `ctx.storage_path(name)` for module data under the Vimamsa data directory, preventing
  every module from inventing paths;
- `ctx.logger` with the module id attached to every record.

Menus, settings, action aliases, key categories, markup styles and language mappings
belong in owner-aware registries from `doc/registries_plan.md`. Actions, bindings,
minor modes and status items also need duplicate-id checks and introspection.

#### Introspection and diagnostics

The manager should be able to answer, without parsing module source:

```ruby
vma.modules.contributions("lsp") # actions, keys, providers, hooks, tasks, UI items
vma.modules.providers(:completion)
vma.modules.errors("lsp")
vma.modules.why_inactive("lsp")
```

Expose source location, owner, registration time and active/inactive status for every
contribution. This supports a diagnostics page and makes duplicate callbacks or stale
resources testable. Do not expose live mutable registry hashes.

#### API additions to defer

Do not add a generic dependency-injection container, arbitrary hook-name creation,
cross-module direct messaging, mutable event objects, a stable GTK widget API, or a
remote-module RPC protocol in API 1. Modules communicate through actions, typed events,
providers and core services. Add a new extension point only with a bundled feature that
proves its payload and lifecycle.

### 4. Validated metadata

Version the module API independently of the application version (`api: 1`). Reject an
unsupported API version with a useful diagnostic before activation.

Normalize and validate these fields:

| Field | Required | Purpose |
|---|---:|---|
| `id`, `api`, `name` | yes | Stable identity, contract version and display name |
| `description` | yes | One or two sentences for settings/help |
| `live_reload` | yes | Whether activation and complete cleanup are supported live |
| `default_enabled` | no | Default only when the user has no explicit value |
| `experimental` | no | Settings grouping; not a lifecycle rule |
| `actions` | no | Action ids available when active, for help and disabled-action errors |
| `requirements` | no | Cheap checks and setup guidance from the settings plan |
| `config` | no | Documented `cnf` keys and defaults from the settings plan |
| `depends_on` | no | Other module ids that must be active first |

For API 1, support only required dependencies between bundled modules. Detect missing
ids and cycles during discovery, activate in topological order, and refuse to deactivate
a dependency while an active dependent still needs it. Defer optional dependencies,
version constraints, third-party installation and remote catalogs until a real use case
exists.

`actions` is declarative metadata used while inactive. At the end of activation, warn
when declared and actually registered action ids differ. When an inactive declared
action is invoked, report `Action tts.stop belongs to the disabled Text to Speech module`
and point to Settings ▸ Modules.

### 5. General extension points

Complete the owner-aware registries in `doc/registries_plan.md` and make the activation
context their module-facing facade. In particular, support arbitrary menu paths rather
than only `Menu#add_module_action`. Module code should not need a new core special case
to add a settings field, context-menu item, key category, action alias, language mapping,
or markup style.

Do not expose registry storage details as the stable module API in the first version.
The context methods can preserve a small contract while the underlying registries and
GTK implementation evolve. Advanced code can still use `vma.registry(...)` explicitly.

## Which core features should become modules

The useful boundary is not "anything that can be switched off." A feature is a good
module when the editor remains coherent without it, it has a recognizable user-facing
capability, and most of its dependencies and lifecycle can sit behind explicit extension
points. Code belongs in core when it maintains document integrity, defines the editing
model, or is infrastructure shared by unrelated features.

Use these tests before extracting a feature:

1. Can Vimamsa open, edit, save and recover ordinary files correctly without it?
2. Can its actions, bindings, menus, settings and callbacks be registered after startup
   rather than being assumed while core classes load?
3. Can it be disabled without leaving a worker, callback, mode, widget or altered buffer
   state behind?
4. Does extraction remove an optional dependency or meaningful startup work, or create
   a useful customization boundary? Moving files alone is not a benefit.
5. Is there a small capability interface between core and the feature, rather than many
   nil checks for a module scattered through buffer and GUI code?

### Extract first

These are strong candidates and already align with the repository's design goals and
the survey in `doc/modules_settings_plan.md`.

| Feature | Default | Why it is a module | What extraction implies |
|---|---:|---|---|
| Content search (`ack`) | on | It is a self-contained command around an optional external executable. | Move `ack.rb`, its action, binding and menu contribution. Add a generic search-results/open-location API if the implementation currently reaches into file-manager UI. Report a missing executable before running. This is the best pilot after `calculator`. |
| Auto-format | on | Its value comes entirely from configured external formatters; editing works without it. | Move formatter policy and process execution out of `Buffer`. Keep a small core buffer-edit operation that atomically replaces text, preserves cursor/selection and creates one undo step. A module must not need privileged access to buffer internals merely to apply transformed text. |
| Git commands | on | Git diff, and future blame/log/stage actions, are repository-tool integrations rather than document editing primitives. | Keep the generic diff viewer in core; expose `open_diff_buffer(text, name, base_dir:)`. Move git process calls and git-specific actions out. File discovery should use a provider/fallback interface so disabling Git does not break the file finder. Existing action aliases need inactive-module diagnostics. |
| Language servers (`lsp`) | off | LSP is optional, starts external processes, has substantial configuration, and already has an enable flag. | This is an architectural extraction, not a file move. Core should expose provider interfaces for definitions, symbols, diagnostics and completion. The outline and completion UI remain usable without LSP; the module supplies candidates/results. The manager must own one server per project, cancel requests, close pipes on disable/shutdown and marshal replies onto GTK's main loop. Remove `ruby-lsp` and `language_server-protocol` from unconditional runtime/load paths only after packaging is addressed. |

Extract these in the order shown, except that LSP should come after the provider APIs
have been proven by smaller features. Preserve today's defaults: extraction must not
silently remove an existing feature for current users. A `default_enabled: true` value
applies only when the user has never made a choice.

### Extract after the API has the needed extension points

These are reasonable modules, but doing them early would either produce leaky modules
or force premature abstractions.

| Feature | Recommendation | Implication / prerequisite |
|---|---|---|
| File-history search | Module, later | The persisted history store and "file opened" event can remain core infrastructure; fuzzy history selection becomes a module using a generic picker API. Decide whether history is also used for recovery/session behavior before making its storage optional. |
| File finder | Consider a module front end, keep project/file enumeration contracts in core | It depends on `StrIdx` and has noticeable UI, but it is central navigation. First separate sources (filesystem, Git tracked files, recent files) from ranking and presentation. Then alternative finder modules can coexist without making core startup depend on `StrIdx`. Do not extract it merely to rename `FileManager.init`. |
| Autocomplete | Keep the popup/controller in core; make completion sources modules/providers | Buffer-word completion is cheap and generally useful. LSP and any future AI/path completion should register providers with priority, cancellation and result-merging semantics. Turning the whole UI into the LSP module would couple a general editor facility to one protocol. |
| Outline panel | Keep the panel in core; make symbol sources providers | It already outlines Markdown/generated pages without LSP. The LSP module should contribute a symbol provider, while core owns panel visibility, selection and navigation presentation. |
| Demo player/recorder | Development module or development-only load path | They are not editing fundamentals and add actions/state, but extracting them does little for end-user modularity. Do this only if it measurably reduces production startup/package size or clarifies release builds. |
| Image and rich-media rendering | Revisit when more renderers exist | Audio is already a module. Inline images currently rely on the normal GTK stack and hyperplaintext behavior. Define a renderer registry (`scheme`/content type to widget) before extracting images; otherwise core will retain hard-coded `defined?` checks for each renderer. |

This tier implies several reusable extension points beyond simple action registration:

- search-result and picker models independent of a particular dialog;
- file-source providers independent of fuzzy ranking;
- completion and symbol providers with cancellation and asynchronous result delivery;
- inline renderer providers with buffer/view cleanup;
- generic buffer transformations that preserve undo, cursor and selection;
- project-service ownership, so external processes are scoped and stopped reliably.

Add these interfaces when the first extraction needs them, not all in advance.

### Keep in core

The following features should not be modules even if portions can be configured:

- Buffer storage, cursor/selection, changesets, undo/redo, registers, text objects,
  operators, modes and the key-binding/action dispatch framework. These define the
  editor rather than extend it.
- File open/save, encoding and line-ending handling, external-change detection,
  autosave/recovery, session safety and `--wait`. A disabled feature must never make a
  file unsafe to open or save.
- Encryption dispatch for encrypted buffers. Optional cryptographic backends could be
  providers later, but recognizing encrypted data and preventing plaintext overwrite
  must remain core.
- The generic diff model/view and unsaved-buffer diff. Git is a module; displaying a
  diff and comparing the current document are general editor capabilities.
- In-buffer search, search/replace and line grep. They are pure-Ruby navigation and
  editing primitives with no meaningful lifecycle or optional dependency.
- Core GTK application/window/view adaptation, dialogs used by many features,
  configuration, logging/crash handling, user directories and desktop integration.
  Platform implementations may be replaceable services eventually, but presenting
  them as user-toggleable modules would create invalid editor states.
- The external-command/terminal launcher. The embedded VTE terminal remains a module,
  while a small platform service for launching commands is shared infrastructure used
  by module setup actions and core commands.

Bookmarks, folds, macros, easy-jump and the command line are judgment calls, but should
remain core for now. They have no large optional dependency, participate deeply in
normal editing/key state, and extraction would add lifecycle complexity without a
clear startup, packaging or customization benefit.

### Cross-cutting implications of extracting core features

**Startup and packaging.** Definition discovery must be cheap, and heavy libraries
must be required inside activation rather than at process boot. Moving source files
without removing unconditional gem dependencies does not improve installation or
startup. Conversely, making gems truly optional requires clear activation errors and
release/AppImage tests both with and without them. Bundled default-on modules should
still ship with the application, not be downloaded dynamically.

**Core-to-module dependencies.** Core must never call a module constant or helper
directly. It calls a capability registry (for example, completion providers) or invokes
an action. Modules may depend on stable core services. Dependencies between modules
must be declared; circular core/module knowledge is a failed extraction.

**User experience.** Existing default-on features stay on after migration. Missing
requirements produce an actionable module status instead of a silent no-op. Menus,
searchable actions and help may show unavailable declared actions, but invoking one
explains which module to enable or which executable is missing. Disabling a module
while one of its views/modes is active must either close/leave it safely or refuse with
a precise reason.

**Configuration migration.** Preserve old keys and action aliases for a documented
migration period. Module defaults must distinguish an unset value from explicit false.
Settings owned by a module remain readable while it is inactive so users can configure
it before enabling it.

**Testing.** Each extraction needs three layers: contract tests for registration and
cleanup; feature tests run through `with_active`; and a core-with-module-disabled test
that proves the editor still boots and the surrounding capability falls back cleanly.
Default-on modules also need an upgrade test proving an existing config does not change
behavior. External integrations require missing-tool tests, not only happy paths on a
developer machine.

**Maintenance cost.** More modules mean more lifecycle combinations. Extraction is
worthwhile only when it buys dependency isolation, startup reduction, a clean provider
boundary, or real user choice. The goal is a small core with strong capabilities, not
the maximum possible module count.

## Compatibility and migration

Use an adapter for the current convention during one migration window:

1. Discovery first looks for a `define_module` call in `<id>.rb`.
2. If absent, it loads `<id>_info.rb`, creates a legacy definition, and adapts
   `<id>_init` / `<id>_disable` to lifecycle callbacks.
3. Emit a debug-level deprecation notice for bundled legacy modules; do not bother
   users with one message per startup.
4. Migrate every bundled module, remove duplicated loader code, then remove the adapter
   before advertising a third-party compatibility promise.

Preserve existing `cnf.modules.<id>.enabled` keys. `default_enabled` applies only when
the key is unset; it must never overwrite an explicit false. Keep action ids and current
bindings stable. The internal Ruby helper functions used by module implementations can
remain during migration and be namespaced later when useful.

Suggested bundled migration order:

1. `calculator` and `terminal`: small action/menu-only examples.
2. `tts` and `ollama`: actions, bindings, menus and external resources.
3. `audio`: adds a mode and buffer/view interaction.
4. `color_highlight`: proves removable hooks, timers and buffer cleanup.
5. `dictation`: proves event subscriptions, long-lived workers, status UI and failure
   rollback.

## Implementation phases

### Phase 1: contract and manager

- Add `ModuleDefinition`, schema validation, `ModuleManager`, transition result/error
  types, and inspection methods.
- Make `Editor#start` delegate discovery and configured activation to the manager.
- Make the settings code delegate runtime transitions to the same manager; remove
  `SettingsDialog#activate_no_restart_modules`.
- Add the legacy adapter so behavior stays unchanged while modules migrate.

Exit criterion: startup and live toggles have one call path, one state per module, and
one module's load/init exception does not stop other modules or the editor.

### Phase 2: owned contributions and rollback

- Implement the registry foundation from `doc/registries_plan.md`.
- Add ownership to actions, bindings, menus, hooks, events and minor modes.
- Implement activation context helpers, LIFO cleanup and transactional rollback.
- Detect duplicate action/registry ids instead of overwriting them.

Exit criterion: a synthetic module that fails halfway through activation leaves no
action, binding, menu, hook, event listener or mode behind.

### Phase 3: metadata and settings integration

- Implement the extended metadata from `doc/modules_settings_plan.md` on
  `ModuleDefinition` rather than on free-standing `_info` hashes.
- Add defaults, dependencies, declared-action lookup and diagnostics.
- Build the Modules dialog from `vma.modules.definitions`; it must not scan files or
  invoke dynamic methods.

Exit criterion: settings/help/disabled-action messages consume the same validated
definitions used by runtime activation.

### Phase 4: migrate bundled modules

- Migrate modules in the order above and reduce each disable block to real resource
  cleanup. Prefer `ctx.on_cleanup` close to resource creation.
- Replace permanent gated hook/listener globals with removable subscriptions.
- Move module methods into module-specific Ruby namespaces where practical, without a
  broad rewrite of working internals.
- Remove `<id>_info.rb`, the dynamic-method adapter, and manual menu cleanup after all
  bundled modules use API 1.

Exit criterion: every bundled module can complete three activate/deactivate cycles with
no duplicate callbacks, stale UI, running processes, or owned registrations.

### Phase 5: document and stabilize API 1

- Add `doc/modules.md` with a minimal module, lifecycle rules, thread/GTK guidance,
  cleanup examples, metadata reference and testing helper.
- Add `scripts/new-module.rb <id>` only if new modules are being created often enough to
  justify scaffolding.
- Treat API 1 as stable only after all bundled modules use it and the hard cases have
  exercised the contract.

## Testing strategy

Add focused tests around the manager in addition to the existing GTK integration tests:

- discovery order, missing entry file, id/path mismatch, duplicate id, bad metadata and
  unsupported API version;
- default-enabled semantics with unset, true and explicit false configuration;
- state transitions, idempotent calls, dependency ordering/cycles and dependent
  deactivation refusal;
- isolation of load, activate, deactivate and cleanup exceptions;
- rollback after failure at each contribution type;
- owner conflict messages and preservation of user overrides;
- inactive declared-action diagnostics;
- three activation cycles for every bundled module, checking actions, bindings, menus,
  hooks/listeners, modes and child processes as applicable;
- `with_active(:module)` restores prior state even when the test block raises.

Use temporary fixture directories for malformed and synthetic modules so tests do not
add fake production modules. Keep module implementation tests for domain behavior, but
route setup through `vma.modules.with_active` instead of `load` and direct `_init` calls.
Run targeted tests during each phase and the full test suite in the clean test VM before
removing the legacy adapter.

## Deliberate non-goals for API 1

- Security sandboxing: module files are trusted Ruby code with the editor process's
  permissions.
- A downloadable marketplace, dependency installer, remote update mechanism or module
  package format.
- Process isolation or hot code reloading after source files change.
- Wrapping every internal editor method. Direct access remains part of Vimamsa's
  experimental, user-hackable design.
- SemVer constraints between modules. Add them only if third-party distribution makes
  them necessary.

## Decisions to make before implementation

1. Should `enable` persist configuration itself, or should persistence remain an
   explicit UI/command responsibility? This plan recommends explicit persistence so
   settings changes can remain atomic.
2. Should a module load failure be retried automatically on the next `activate`, or only
   through an explicit `retry`/restart? This plan recommends explicit retry to avoid
   repeated side effects from a broken entry file.
3. Are arbitrary local module search paths needed now? This plan recommends bundled
   modules only for API 1, while keeping discovery internally capable of accepting a
   directory list later.

## Recommended first slice

Implement Phase 1 with a legacy adapter, then migrate `calculator` as the reference
module. That slice removes the duplicated loader immediately, establishes observable
state and error isolation, and validates the shape of the API before ownership and the
harder asynchronous modules make changes expensive.
