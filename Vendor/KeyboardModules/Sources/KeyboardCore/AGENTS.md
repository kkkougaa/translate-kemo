# KeyboardCore

Pure Swift shared by iOS, Android and the Wasm demo. Drive `TypingEngine.handle` with a `KeyboardEvent` and a `TextDocument`.

## Editing

- Read from `TextState`. The host may echo an earlier edit or show only a clipped window. Reconcile reports through `documentChanged`. Route edits through `write` so the host, history and dictation draft stay in sync.
- `TextState.owned` limits automatic replacement. It can’t tell you whether to learn a word. Keep private and discarded text out of learning.
- Preserve a well-aimed real word even when another word is common. An automatic apostrophe change is not a personal choice. Let older taps fade as new taps on that key arrive. Preserve learning and writing preferences across layout and format changes.

## Where to start

| Behavior | Source | Check in KeyboardCoreTests |
| --- | --- | --- |
| Tap selection | `Keys/KeyGrid`, `Correction/KeyMap` on the live layout | `GeometryTests`, `LanguageTests` |
| Host reports and Undo | `Typing/TextState`, `EditHistory` | `TextStateStressTests`, `UndoTests` |
| Suggestion, pick and Space | `Typing/TypingEngine+Words`, `Correction/Corrector` | `MissedSpaceTests`, `AutocorrectTests`, `ApostropheTests` |
| Personalization | `Correction/TouchModel`, `TypingMemory` | `LabelTests`, `MemoryCodingTests` |
| Swiping | `Typing/TypingEngine+Swipe`, `Correction/SwipeSearch` | `SwipeTypingTests`, `SwipeTests` |
| Chat, search and form focus | `Typing/LineDocument`, `Panel`, `Snippets/TypingEngine+Snippets` | `LineDocumentTests`, `PanelTests`, `SnippetTests` |
| Field updates | `Typing/SourceFeed` | `SourceFeedTests` |
| Tools | `Typing/TypingEngine+Tools` | `CalculatorTests`, `RewriteTests` |
| Mic and handoff | `Typing/KeyboardDictation`, `../FullKeyboard/LocalDictation` | `KeyboardDictationTests` |
| Dictated text | `Typing/DictationEdit`, `DictationStyle`, `DictationReading` | `DictationStyleTests`, `DictationReadingTests` |
| Edits after dictation | `Typing/DictationDraft` | `DictationDraftTests` |

Only English on its own uses the neural swipe decoder. It hurt German and French accuracy. A hidden keyboard can leave a field open. Resume a draft only in its original field and never guess between matching positions.

Existing tests record behavior. Check the resulting text, the bar, Undo and learning before treating an expectation as intended. Start with `scripts/coretest --filter SwipeTypingTests` from the repo root. See [evaluation](../../../../scripts/AGENTS.md#scriptseval) for correction or prediction changes.
