# The interface language: the system's, or one chosen in settings

**Question.** Earshot began in Russian only. How to add English, follow the system, and let the owner choose another
language?

**Decision.** English is the source language, Russian is a translation: `Earshot/Localizable.xcstrings` for the app and
`Resources/<language>.lproj` for the package. macOS picks the language. The choice in Settings → General writes the app's
own `AppleLanguages`, the key System Settings writes for an app too, so the two never disagree. It applies after a
restart, and settings offer one.

The assistant's prompts exist in both languages (`AssistantText`) and follow the interface: a small model does better when
the prompt and the transcript's labels match. It still answers in the language of the question.

Speaker labels are stored in English ("Me", "Speaker 1", "Nearby 1") and translated on display. Labels that versions
before 0.2 stored in Russian are converted on reading.

**Rejected.**
- *Switching without a restart.* Every string would need its own lookup instead of the system's, and strings already
  built (errors, statuses, menu titles) would stay in the old language anyway.
- *Strings files in the app.* A string catalog keeps the plural forms and both languages of a string in one place. The
  package uses strings files because `swift build` does not compile catalogs.
