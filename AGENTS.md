# One VPN — Permanent Project Rules

These rules apply to every change, review, and release in this repository. Antigravity and compatible agents load `AGENTS.md` automatically at the repository root (alongside global rules in `~/.gemini/config/GEMINI.md`).

## After Every Finished Piece of Work

1. Review the work four times, each time in a different role:
   - An outside reviewer who has never seen the code
   - A professional full-stack developer
   - The business owner
   - The marketing manager
2. Fix the bugs and clear faults found, add a test for each fix, then review again.
3. Treat new features and visible redesigns as suggestions only. Present one short ranked list, best first, with what each gives users, and wait for the user's pick.

## Ease of Use

- Walk through the whole app as a first-time user on every platform (Android, iOS, macOS, Desktop, Extension).
- Suggest improvements to the screens and to how the app works.

## Security

1. Before each release, a separate agent that did not write the code reviews every change. It is **review-only** and answers `PASS`, `PASS WITH NOTES`, or `BLOCK` with the file, how it could be abused, and the fix. Serious findings block the release.
2. On every change, scan for leaked keys and known vulnerabilities in dependencies using **free tools only**. Record existing/old findings once in a baseline so only new findings block.
3. After each release, check at **30 minutes** and **24 hours**. Write down **before the release** what conditions trigger a rollback.

## Full Test Before Every Release

1. All unit and screen tests, covering every screen, button, and setting.
2. Screenshots of every screen in every theme (light and dark) with large text — nothing cut off or crowded.
3. Three separate reviewers:
   - A critic
   - One for animations
   - One for speed
4. Random-tap (monkey) tests, an accessibility check, and code/lint checks.
5. An update/upgrade test from the previous version that preserves all user data.
6. End-to-end tests of the app's main functions, start to finish, using test accounts and made-up data only.
7. Fix what fails and re-test. Then present one report listing: **works**, **fixed**, **still broken**, and **not tested and why**. Never claim something works if it was not tested.

## Always Ask First

Ask the user explicitly before:
- Live store releases
- Spending money
- Deleting data
- Changing live servers
- Making anything public
- Accepting terms of service
- Legal or encryption compliance questions (including `ITSAppUsesNonExemptEncryption`)

Never ask for passwords or keys in chat, and never put them in the code.

## My Mac and Phones

- While another project is testing on the user's Mac, iPhone, and Pixel, **do not use** the Mac's simulators or emulators, or the user's physical phones, until the user says they are free.
- Start with checks that only read the code (and use GitHub Actions free standard runners when CI is requested).
