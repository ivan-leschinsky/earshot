# Updates from the site without a paid Apple account

**Question.** Without a Developer ID the app can't be notarized. How can people still install it easily and get updates?

**Decision.** Sparkle 2. A tag `vX.Y.Z` makes GitHub Actions build the app and publish a release with `Earshot.dmg`,
`Earshot.zip` and `appcast.xml`. The app reads `https://earshot.vano.dev/appcast.xml`, and the site redirects it, like its download button,
to the files of the latest release. A new version therefore needs no change to the site.

- **Trust.** Sparkle accepts an update only with a valid EdDSA signature. The public key is in
  `scripts/sparkle-public-key.txt`, the private one is a secret of the repository. This does not depend on Apple, and it
  protects an update even if the site or its redirect is taken over.
- **Permissions survive.** All releases are signed with one self-signed certificate, so macOS keeps the microphone and
  system audio permissions across updates.
- **The owner decides when.** The check runs once a day, can be turned off, and only adds "Update to X…" to the menu.
  Earshot restarts after a click, never in the middle of a call by itself.
- **Local builds don't update.** Only packaging adds the feed, so a build from source is never replaced.
- **The first install** comes as a disk image with the app next to Applications: run from Downloads or from the image, the
  app could not update itself. It needs one confirmation in System Settings → Privacy & Security ("Open Anyway"), the same
  as from a zip. Updates use the zip and need no confirmation.

**Rejected.**
- *Ad-hoc signatures.* Every update would ask for the permissions again.
- *An Apple Development certificate.* It carries its owner's email address and expires after a year.
- *Automatic installation.* An update restarts the app, and that would cut a recording.
- *A Homebrew cask.* Homebrew no longer helps to install apps that are not notarized.

**Consequence.** `com.apple.security.cs.disable-library-validation` is on: the app and Sparkle.framework have no common
Team ID. With a Developer ID later, the EdDSA key stays, and macOS asks for the permissions once more.
