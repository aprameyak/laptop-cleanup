# Contributing

Keep changes small and focused.

- The tool is a single file, `laptop-cleanup/scripts/cleanup.py`, using only the standard library.
- Every change needs a test in `tests/test_cleanup.py`. Tests run against a throwaway home folder.
- Anything that adds a deletion target must not weaken the checks in `refusal()`.
- Run `python3 -m unittest discover -s tests -v` before opening a pull request. CI runs Linux, macOS and Windows.

Looking for something to work on? Open issues are generated with [issue-generator](https://github.com/aprameyak/issue-generator) and labelled for new contributors.
