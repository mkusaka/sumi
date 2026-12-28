# Sumi engineering rules

- Write code, documentation, tests and commit messages in English.
- Keep credentials, signing assets, local paths, personal media, test reports and generated projects out of Git.
- Keep media processing local. Use synthetic fixtures for tests.
- Preserve original media. All external representations must reflect the active edit revision.
- Run make verify on macOS. Add a regression test for each bug fix.
- Run pinact run -u after workflow changes and review the resulting diff.
