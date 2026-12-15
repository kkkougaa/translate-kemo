# KeyboardEnglish

`Lexicon+English.swift` loads the bundled assets, including emoji and search data. Reuse the builders under `Packages/KeyboardModules/Tools/` so each format has one writer.

| Asset in Resources | Build from repo root | Writer | Provenance |
| --- | --- | --- | --- |
| en.lexicon | `scripts/lexicon` | LexiconBuilder | [License](Resources/LEXICON-LICENSE) |
| en.network | `scripts/network` | NetworkBuilder | [License](Resources/NETWORK-LICENSE) |
| en.swipe | `scripts/swipe` | SwipeBuilder | [License](Resources/SWIPE-LICENSE) |

For another language use `scripts/tool LexiconBuilder words.tsv out.lexicon`. Each row is a word and a count separated by a tab.

`Network.current` in KeyboardStore selects the personal network when available. Keep personal training data and weights out of Git. See [Your network](../../../../docs/backup.md).
