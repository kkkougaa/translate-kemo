# iikb 에서 옮겨 온 뒤 고친 곳

원본: https://github.com/AVGVSTVS96/iikb commit `36c225d` 의 `Packages/KeyboardModules/Sources/{KeyboardCore,KeyboardEnglish,KeyboardUI}`.
원본은 Xcode 27.1 로 빌드한다. GitHub 러너엔 Xcode 26.x 까지만 있어서, 26.x 컴파일러가 못 읽는 곳만 뜻을 바꾸지 않고 고쳤다.
업스트림을 다시 가져올 때 이 목록을 다시 적용하거나, 러너에 Xcode 27 이 생기면 버린다.

- `KeyboardCore/Typing/SpokenNumber.swift` — 지역 클로저 `split` 이 같은 함수의 `split(_:)` 호출을 가려서 `hyphenated` 로 이름만 바꿈
- `KeyboardCore/Typing/Spoken.swift` — 지역 상수 `value` 가 초기식 안의 `value(of:)` 를 가려서 `found` 로 받고 `if let value = found`
- `KeyboardCore/Correction/SwipeMath.swift` — `exp` 의 다항식 한 줄이 타입 검사 시간 초과라 호너 꼴로 풀어 씀 (같은 계산)
