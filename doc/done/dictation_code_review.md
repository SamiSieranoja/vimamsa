# Code review mode for dictation

Done 2026-11-24 (`aa8ab67`; comments with their range and `, , k` in `48903f4`).
Code: `modules/dictation/dictation.rb`. Tests: `tests/test_dictation.rb`.

Follow-ups (reviewer and date in the comment, a list of all `COMMENT:` lines, a
line mark for the target) are in TODO.md, "Dictation code review: follow-ups".

## What it does

Select some code and talk about it. When the selection ends, the transcript is
added above the code as a comment, with the code's indentation:

```ruby
    # COMMENT (next 2 lines): this loop runs twice for the last element
    foo.each_with_index do |x, i|
      ...
```

- `C , ; r` (menu: Modules ▸ Start Dictation Code Review) enters dictation mode
  with review mode on; `dictation c` toggles review mode inside dictation mode;
  `C , , k` enters dictation mode without listening. Leaving dictation mode turns
  review mode off.
- The microphone is on only while a selection (`v …` or a mouse drag) is up.
  Preliminary text goes to the message area, not the buffer, so the code doesn't
  move under the selection.
- The status shows `📝 REVIEW` while idle and `📝 REVIEW · LISTENING` while
  recording.

## How it works

- **Selection lifecycle:** a `:mode_changed` listener starts a recording when
  Visual mode is entered from dictation mode with review on, and ends it when the
  mode returns to dictation. The range is saved through a `:visual_mode_ending`
  hook that `Buffer#end_visual_mode` calls while the selection is still up, so
  keyboard `esc` and a mouse click that clears the selection work the same.
- **Edited selections are dropped:** if `buf.edit_version` changed while the
  selection was up (`d`, `c`, `x`, a drag-and-drop move, `>`), the recording is
  discarded with a message. Yank doesn't edit, so it keeps the comment. Recordings
  shorter than 0.7 s (`DICT_REVIEW_MIN_SECS`, an accidental click-drag) are dropped
  quietly.
- **Sinks:** `VmaDictationSession` no longer decides where text goes. A sink does:
  `VmaInlineSink` is the old behavior (preliminary text inserted at the cursor,
  replaced by the final text), and `VmaReviewSink` shows preliminary text as a
  message and writes the comment. Each review comment has its own session, so the
  next selection can start while the previous one is still being transcribed (the
  worker runs the final passes one after another).
- **Better spelling of names:** the final pass adds the selected code to the
  whisper prompt (`cnf.dictation.review_code_prompt`, default on).
- **The comment** (`insert_review_comment`, `dictation_review_comment_lines`): the
  buffer's line comment (`get_com_str`), the prefix, the text wrapped to
  `cnf.dictation.review_wrap` (80) with continuation lines aligned, inserted as one
  undo step. Languages without a line comment use a block comment
  (`DICT_REVIEW_BLOCK_COMMENTS`, `<!-- … -->` for HTML, `/* … */` for CSS; more
  with `cnf.dictation.review_block_comment`). The prefix says how many lines the
  comment is about, `COMMENT (next 3 lines):` (`cnf.dictation.review_range`, off:
  plain `COMMENT:`; `cnf.dictation.review_prefix` changes the word).
- **Target line:** if the buffer was edited while transcribing, the line is found
  again by its saved text near the old line number.

## Tests

Without a microphone, with a fake session: the comment for Ruby, C and HTML,
wrapping, one undo step; `dictation c` + `v … esc` makes a comment and `v d` doesn't;
the mouse path behaves like the keyboard path; review off records nothing; disabling
the module removes the listener and bindings.
