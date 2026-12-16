# No App Sandbox, Hardened Runtime, a constant signature

**Decision.** The app is not sandboxed. It has the Hardened Runtime and the entitlement
`com.apple.security.device.audio-input`. A local build is signed ad-hoc unless you name a certificate (`Local.mk`);
releases are signed with one self-signed certificate (ADR-0019).

**Why.** The app is not distributed through the App Store. A process tap with an aggregate device in the sandbox is not
officially documented. macOS ties a permission to the signature's designated requirement: an ad-hoc signature changes
with every build, so macOS asks for the microphone again each time, while a certificate keeps the permission.
