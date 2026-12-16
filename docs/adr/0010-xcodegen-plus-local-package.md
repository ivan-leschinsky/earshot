# Project layout: XcodeGen, the local package EarshotKit, and a CLI

**Decision.** All logic is in the SwiftPM package `EarshotKit` (tests run with `swift test`, no host app). The app
`Earshot` has only SwiftUI and the wiring. `earshot-cli`, from the same package, runs files through the same pipeline
and asks the assistant, without TCC permissions and without UI. XcodeGen generates the Xcode project from `project.yml`;
`.xcodeproj` is not in git.

**Why.** Tests that need a host app would launch Earshot itself and ask for the microphone. A generated `.xcodeproj` in
git gives unreadable conflicts, while a 50-line `project.yml` can be read in full.
