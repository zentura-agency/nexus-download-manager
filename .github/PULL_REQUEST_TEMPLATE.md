## What this changes

<!-- One or two sentences: what the user (or developer) sees differently. Link the issue if there is one: Fixes #123 -->

## Why

<!-- The problem this solves. -->

## How it was tested

<!-- Tick what you ran and add anything manual. -->
- [ ] `swift test`
- [ ] `node --test BrowserExtensions/tests/`
- [ ] `BrowserExtensions/build-extensions.sh --check`
- [ ] Tried it in the app (describe below)
- [ ] New or changed behaviour has a test (a bug fix: a test that fails without the fix)

## Checklist

- [ ] No existing test was weakened. If an expectation changed, I explain why above.
- [ ] Docs and `CHANGELOG.md` (*Unreleased*) are updated if behaviour changed.
- [ ] No new network connection, or it is listed in `docs/SECURITY.md` and Settings → Privacy.
- [ ] Nothing bypasses DRM, logins, private content, cookie consent or tool verification (see CONTRIBUTING.md).
