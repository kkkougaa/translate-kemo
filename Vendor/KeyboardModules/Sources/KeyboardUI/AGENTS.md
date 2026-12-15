# KeyboardUI

Keep this UIKit layer reusable and free of private API. `KeyboardView+Touches.swift` tracks touches across keys, including coalesced swipe samples. Forward events to KeyboardCore.

- Preserve the faint fill in `KeyboardInputView`. iOS drops taps on transparent pixels between keys. The top row also takes taps over the bar's lower edge (`Toolbar.topRowReach`).
- Size the keyboard through its content constraints. iOS 26 ignores a height constraint on the input view alone. Clamp top-row callouts over the bar because a keyboard can't draw above its bounds.
- Keycaps use SF Compact. UIKit doesn't expose it by name, so keep `KeyboardFont`'s system font fallback.
- Use `PanelField.search` for search and `.own` for purpose-built fields like `MessageField`. Keep distant chat bubbles sized but release their rendered text and photos. Even text alone can exhaust a keyboard's memory.
- The bar mic and Record Key share callbacks. Keep touch-down, tap, disarm and cancel distinct. Draw from `InputStatus` and leave mic routing to `VoiceInput`. If haptics vanish while recording, check that the recording session allows them.
