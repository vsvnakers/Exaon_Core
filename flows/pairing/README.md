# Dual-issue feasibility on Exaon RV32

Run `make pairing` at the repository root with the [comparison prerequisites](../compare/README.md). This rebuilds the same 20 images, runs host model tests and simulates Exaon with a retirement observer. With existing images and simulator, use `python3 flows/pairing/run.py`. The current outputs live in `build/pairing/`. The CSV files here preserve a snapshot of the scoreboard core with 4 KiB I and D caches. The current observer consumes both retirement slots in order. For matching images the model uses archived scalar cycles and mispredictions. The generated traces also report current replay cycles and mispredictions. See the [RTL comparison](../compare/README.md#six-stage-dual-issue).

* [traces.csv](traces.csv) records image hashes, scalar cycles, instruction counts, adjacent dependencies and branch events. All 20 hashes and cycle counts matched the prior comparison. The two timer reads delimit 57,324,100 dynamic instructions in total.
* [policies.csv](policies.csv) contains every test and policy combination, including CoreMark's three-iteration short run. [embench.csv](embench.csv) summarizes the 19 Embench workloads. Fractions use the arithmetic mean of workload fractions. Speedups use the geometric mean of per-workload ratios.
* The observer expands retired RV32C instructions with the RTL decoder and preserves their original lengths. The window excludes the opening mcycle read and includes the closing read, which issues alone. Counts must agree with the sum of issued and dual, the four-instruction minstret offset and the branch counter. Program validation must succeed.

## Estimator

For N instructions and C measured scalar cycles, the ideal pass greedily selects disjoint adjacent pairs in program order. With only pair-local restrictions, taking the first legal edge is optimal because it can replace any later pair sharing the second instruction. If P pairs are formed, the covered fraction is 2P/N and the issue-only ceiling is N/(N-P). The fixed-stall estimate is C/(C-P).

The second pass tracks the previous group's load and multiply destinations. If the second candidate alone would need a late result, issue the first alone. If the first must wait, both may use the delayed cycle. Charge one extra bubble for a newly exposed dependency from the older lane of the previous pair. Immediate scalar dependencies are already included in C. For S scheduled pairs and B extra bubbles, modeled speedup is C/(C-S+B). This greedy schedule does not search for a global latency optimum.

These are same-frequency projections. They assume unchanged scalar stalls except for the modeled dependencies. They omit new cache conflicts, speculative traffic, branch recovery changes, clock impact, queue occupancy and port arbitration beyond the explicit constraints. Ratios cannot establish actual speedup against a dual-issue implementation or against CVA6.

## Policy definitions

All pairs require sequential PCs, no first-to-second RAW or WAW and no control instruction in the older slot. Both lanes read the old register state before writes, so WAR is safe. x0 has no dependencies. DIV/REM, atomics, fences and system instructions issue alone. Defaults assume up to four reads and two writes, cross-block assembly, and a single memory operation.

| Policy | Second slot or resource rule |
|---|---|
| alu | Integer ALU, shifts, compares, LUI and AUIPC |
| alu_cond | ALU plus conditional branches |
| alu_branch | ALU plus conditional branches, JAL and JALR |
| alu_mul / alu_lsu | ALU plus multiply / access to the single LSU |
| steer | Either instruction may use the simple ALU, with one shared LSU and multiplier |
| steer_branch | Also allow a younger control transfer when the older instruction is ALU |
| steer_bru | Allow younger control transfers after any eligible older instruction |
| shared | Both slots can use the single multiplier, LSU and control unit, respecting resource conflicts |
| dual_mul / dual_load / wide | Extend shared with a second multiplier, two loads, or both. Two memory operations are allowed only for load + load. |

Suffixes on cond, branch and steer use alu_cond, alu_branch and steer_branch respectively. The 3r case allows up to three distinct nonzero source registers, assuming shared reads can fan out. The 1w case allows only one nonzero destination. The 32 and 64 cases require both instructions to fit inside the same aligned 4-byte or 8-byte block. These are boundary restrictions, not full fetch bandwidth models.

## Design decision

Start with a fixed older full lane and a younger integer ALU with conditional branch comparison and target generation. Keep one LSU, multiplier and divider. Preserve two ordered retirement slots, suppress younger effects on older faults, and update both the scoreboard and DiffTest for dual commit. The conditional branch model projects 1.211× on Embench and 1.189× on CoreMark. Adding indirect and unconditional transfers raises the Embench estimate to 1.219×. A second multiplier changes the shared-resource estimate by less than 0.01 percentage point.

For alu_cond, limiting pairing to a single aligned 64-bit block reduces the estimate to 1.119×. Prioritize a cross-block instruction queue and two compressed decoders. Three distinct read ports yield 1.173× and one write port yields 1.067×. Compare register-file timing and area for 3R2W and 4R2W before picking the implementation.

## Pipeline depth

Keep five stages as the comparison point. Trial a sixth stage only where synthesis identifies a limiting path. Each extra recovery cycle per misprediction M requires a frequency ratio of 1 + M/C just to break even, holding all else fixed. Five and ten extra cycles require geometric mean frequency increases of 8.9% and 17.3% across Embench. On nsichneu the ten-cycle case needs 56.8%. These scenarios describe extra branch latency, not a mapping from stage count to recovery time.
