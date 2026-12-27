# Exaon Core

- Start with `docs/architecture.md`. The current RV32IMAC core uses six stages and in-order dual issue. Slot 2 handles integer ALU operations and conditional branches.
- First measure timing and area with `make synth` and `make openroad`. Then evaluate branch prediction and divider changes separately.
- Run `make test` after RTL changes. For performance work, run `make compare` and check image hashes against `flows/compare/dual_issue.csv`. Keep cycle gains separate from clock frequency changes.
- At handoff, update the focus above if it changed and summarize the result and next step in the commit message.
