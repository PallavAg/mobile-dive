# Mobile Dive development

Read the setup and recovery notes in Phone/Live/README.md. Use the isolated tests in the README first. Preserve live sessions and existing pairings, especially on cellular. Keep real phone actions, publication, messages and account changes scoped to the current request.

For beta updates, increment CFBundleVersion and CURRENT_PROJECT_VERSION together. Keep the iOS marketing version at 1.0 unless a new version is requested. Follow Phone/Live/Build/RELEASE.md. Use Website/verify.sh before hosting changes. Keep downloads at the root and preserve the legacy /download redirects, including device anchors. Never commit credentials, user records or a private QR code.
