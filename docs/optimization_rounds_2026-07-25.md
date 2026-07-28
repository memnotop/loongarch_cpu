# 2026-07-25 Optimization Addendum

## Early ExtRAM Data Sideband

The CryptoNight trace showed an early ExtRAM read starting at N+6, being
adopted by the normal load at N+7, and producing the registered architectural
response at N+9. A temporary raw-SRAM sideband was connected only to matching
OP_MUL entries in the special queue.

The fast cache/features/system gate passed, but the official CryptoNight run
stopped at 13,603,183 cycles instead of 12,616,303 and did not produce a
verified official dump. The sideband, extra queue wake filtering, and debug
displays were removed completely. The registered load response remains the
only architectural wake path.

## 94.1 MHz Physical Retest

A fresh current-source implementation using Performance_NetDelay_high
completed bitstream generation but failed timing:

| Clock | WNS/TNS | WHS/THS | Failing endpoints | Decision |
| --- | --- | --- | ---: | --- |
| 94.1 MHz | -1.338/-1821.861 ns | -0.108/-1.749 ns | 3,885 setup / 24 hold | rejected |

The worst paths include D-cache tag RAM clock-to-EX1 operand, EX1-to-EX0
forwarding, and BaseRAM outputs. The generated bitstream is not a validation
candidate.

## Capacity Experiments

Store-buffer depth 4 to 8 preserved all four output hashes and changed the
direct windows to `[2359385, 3552252, 12616303, 281800]`, reducing the total
from 18,810,120 to 18,809,740 cycles. The 380-cycle gain is too small to
justify an unclosed physical variant. ROB depth 16 to 24 added no further
cycles. Both defaults were restored to `STORE_BUFFER_DEPTH=4` and
`ROB_DEPTH=16`.

The current verified rollback remains 18,810,120 cycles. Reaching 0.2 seconds
with these windows requires at least 94.0506 MHz; the 94.1 MHz implementation
does not close, so the optimization goal remains open.

The accepted 90 MHz routed checkpoint was also retargeted to 94.09 MHz and
run through repeated post-route AggressiveExplore passes. Pass 2 reached
WNS/TNS `-0.425/-186.782 ns`; pass 3 reached `-0.392/-175.827 ns`. Hold stayed
`+0.049/0 ns` and DRC stayed at zero, but 1,190 setup endpoints still failed.
The repeated-retarget path is therefore rejected and its generated checkpoints
are removed after this record.

## Hybrid ExtRAM Wait Experiment

Ordinary ExtRAM reads were temporarily completed with zero programmable wait,
while speculative early-read paths retained their original wait and grace
semantics. The four official windows remained hash-identical and changed to
`[2359385, 3495213, 12616298, 273638]`, for a total of `18744534` cycles.
This lowers the theoretical frequency threshold to `93.72267 MHz`.

The fast gate and full `make test` both passed. A current-source 93.8 MHz
implementation was then attempted from a candidate-specific opt checkpoint.
The actual routed result was `WNS=-0.994 ns`, `TNS=-506.278 ns`,
`WHS=+0.050 ns`, `THS=0 ns`, with zero DRC errors. Because setup timing did
not close at the required frequency, the ordinary-read wait change was
reverted. The verified retained result is again `18810120` cycles; this
candidate is rejected despite its simulation-only cycle gain.

## 94.09 MHz Reroute Probe

The retained 90 MHz routed checkpoint was retargeted to 94.0909 MHz and
rerouted with `NoTimingRelaxation`. The route completed with
`WNS=-0.529 ns`, `TNS=-192.808 ns`, `WHS=+0.049 ns`, and `THS=0 ns`; the
post-route `AggressiveExplore` pass did not close before the tool window
expired. This was worse than the earlier `-0.392 ns` retarget pass and is
rejected. Its generated profile was removed after this record.

## Multiplier Early-Data Fanout A/B

The multiplier early result was briefly split into two kept 32-bit nets, one
for each ALU queue, to test whether local fanout would shorten the DSP-to-EX1
follow path. The experiment preserved the RTL interface and all benchmark
behavior, but it made synthesis materially worse. Both runs used the same
current source, Vivado 2025.2, a 95 MHz generated clock, and `SKIP_IMPL=1`.

| Variant | Setup WNS/TNS | Failing endpoints | LUTs | Decision |
| --- | ---: | ---: | ---: | --- |
| Shared `mul_early_data` | `-0.220/-1.359 ns` | 14 | 27,958 | retained |
| Two kept ALU-local copies | `-0.517/-30.132 ns` | 118 | 26,822 | rejected |

The shared-net run's worst path moved to the existing EX1-valid/EX0 operand
replacement route; the multiplier path was only the third group at `-0.200 ns`.
The local-copy run kept the multiplier DSP/carry path as the worst path at
`-0.517 ns`. The local declarations and assignments were removed before the
next verification run. Reports are retained under
`run_vivado/clock_profiles/f95_mul_shared_2025_synth/reports` and
`run_vivado/clock_profiles/f95_mul_local_2025_synth/reports`.

## EX1-to-EX0 Path Experiments

The retained shared-data synthesis exposed a 78-load EX1 issue tag path
through same-cycle ALU queue wakeup, cross-bank candidate selection, and the
EX0 operand registers. Two cycle-neutral physical/structural variants were
screened at the same 95 MHz Vivado 2025.2 synthesis boundary:

| Variant | Setup WNS/TNS | Failing endpoints | LUTs | Decision |
| --- | ---: | ---: | ---: | --- |
| Retained shared baseline | `-0.220/-1.359 ns` | 14 | 27,958 | retained |
| EX1 valid/tag/result `max_fanout=20` | `-0.821/-93.321 ns` | 280 | 28,265 | rejected |
| Queue-local preformed ALU operands | `-0.462/-118.798 ns` | 447 | 26,582 | rejected |

The EX1 fanout limit recreated the congestion already observed with manual
queue-local tag copies and moved the worst path into LSU issue ownership. The
preformed-operand variant passed the accelerated feature/system gate and all
four official hashes with the exact retained cycle vector, but synthesis
merged a wider multiply/issue/LSU control cone despite reducing LUT count.
Both source changes were removed. Their reports are retained under
`run_vivado/clock_profiles/f95_ex1_fanout20_2025_synth/reports` and
`run_vivado/clock_profiles/f95_alu_operands_2025_synth/reports`.

## 94.1 MHz ExtraTimingOpt Implementation

The retained shared baseline was implemented from current source with Vivado
2025.2 and `Performance_ExtraTimingOpt`. The generated clock was 94.104 MHz
and bitstream generation completed, but the image is diagnostic only:

| Check | Result |
| --- | ---: |
| Setup WNS/TNS | `-1.479/-2380.629 ns` |
| Setup failing endpoints | 5,065 |
| Hold WHS/THS | `-0.108/-1.749 ns` |
| Hold failing endpoints | 24 |
| Unconstrained internal endpoints | 0 |

The worst path is `exec1_alu_rhs_q` through the EX1 ALU result, the direct
zero-offset load address, and the parallel store-order query into
`exec0_load_order_ready_q`. Its 11.830 ns data path contains only 2.631 ns of
logic and 9.199 ns of routing; the live EX1 result net has 85--120 loads across
the store queue, issue queues, and direct-load address path. The second path is
the related EX1-result-to-EX0 operand route. Reports are under
`run_vivado/clock_profiles/f94p1_shared_extra_2025_impl/reports`.

## EX1 Result Fanout-Only Probe

As a narrower follow-up, only the shared `exec1_result` net was annotated with
`max_fanout=20`, leaving all RTL behavior unchanged. The feature/system gate
and all four official hashes/cycle counts still passed, but 95 MHz synthesis
became `WNS/TNS=-2.364/-2764.789 ns` with 2,047 failing endpoints and 27,081
logic LUTs. The attribute was removed. This confirms that forcing replication
on the already congested result cone is counterproductive.

## Store-Order SRAM Identity

The physical SRAM bus consumes data addresses `[21:2]`; BaseRAM versus ExtRAM is
selected by the target, and DMW translation preserves those low 29 bits. The
old store-order query compared the full virtual/physical `[31:2]` word and
could miss a same-target alias with different high bits. The retained change
compares `{target[0], addr[21:2]}` for BaseRAM/ExtRAM and keeps unknown-address
and UART-store blocking conservative. A directed XSIM test now checks both a
BaseRAM high-bit alias (`0x01001004`) and a same-index different-target access
(`0x00401004`). The focused queue test, accelerated gate, and four official
loads all pass with the exact retained vector:
`stream=2359385`, `matrix=3552628`, `cryptonight=12616303`, `mixed=281804`,
total `18810120`, with unchanged output hashes.

The first implementation of this idea recomputed `classify_data_target()` in
all three query paths and exceeded the 10-minute synthesis window during timing
optimization, so it was discarded. The lighter bank-bit/index form completed
the same 95 MHz synthesis and then a full 94.1 MHz `Performance_ExtraTimingOpt`
implementation:

| Variant | Setup WNS/TNS | Setup failing endpoints | Hold WHS/THS | Logic LUTs | Decision |
| --- | ---: | ---: | ---: | ---: | --- |
| Shared baseline, 94.1 MHz routed | `-1.479/-2380.629 ns` | 5,065 | `-0.108/-1.749 ns` | 28,865 | timing baseline |
| SRAM identity key, 94.1 MHz routed | `-1.622/-2206.978 ns` | 4,908 | `-0.108/-1.749 ns` | 28,207 | correctness retained; timing not closed |

The candidate removes the former EX1/store-order worst path from the routed top
paths, but the worst path moves to D-cache tag-RAM write-clock to data-RAM
address routing. The generated bitstream is diagnostic only. Reports are under
`run_vivado/clock_profiles/f94p1_store_sram_key_2025_impl/reports` and the
95 MHz synthesis reports under
`run_vivado/clock_profiles/f95_store_sram_key_2025_synth/reports`.

## ALU1 address-chain capture A/B

The 94.1 MHz diagnostic route exposed a path from `alu1_dispatch_q` through
the second address-chain capture and into the tracker age table. A narrow
screen disabled only ALU1 capture while retaining ALU0 capture and all normal
architectural issue paths. All four output hashes remained correct, but the
CRYPTONIGHT window grew from `12,616,303` to `18,810,476` cycles. The added
latency destroys the recurrence benefit, so the experiment was removed without
physical synthesis.

## ExtRAM write-to-write handoff A/B

The bus was temporarily allowed to accept a second ExtRAM store while
`EXT_DWRITE` was still active, keeping WE# asserted across the cycle boundary.
The focused Vivado 2019.2 SRAM-bus test and the complete CRYPTONIGHT hash
passed. The window changed only from `12,616,303` to `12,616,299` cycles.
Bus counters showed that the removed write bubbles were not on the critical
architectural path: `ext_dwrite` blocking fell from `30,834` to `3`, while the
remaining `1,048,572` read-wait/store-arbitration blocks were unchanged. The
extra pin-control state was therefore reverted before any timing run.

## One-entry special-queue ingress A/B

A one-entry elastic ingress register was inserted ahead of the multiply/control
issue queue to break the 95 MHz synthesized RAT-tag-to-queue-entry path. The
focused system test and all four official output hashes passed. Synthesis did
remove the original worst path and reduced total negative slack and failing
endpoints, but exposed a worse single D-cache path:

| Variant | WNS/TNS | Failing endpoints | Logic LUTs |
| --- | ---: | ---: | ---: |
| Direct special-queue dispatch | `-0.435/-427.407 ns` | 1,042 | 28,488 |
| One-entry special ingress | `-1.079/-198.164 ns` | 386 | 27,813 |

The cycle cost is unacceptable for the score target. STREAM changed from
`2,359,385` to `3,145,813` cycles, approximately one extra cycle per load;
the full vector became `3145813/3552935/12616306/279674`, totaling
`19,594,728` cycles. That is `206.260 ms` at 95 MHz and would require about
`97.974 MHz` to reach 0.2 s, compared with only `94.051 MHz` for the retained
direct-dispatch vector. The candidate was removed without placement/routing.
Its synthesis reports remain under
`run_vivado/clock_profiles/f95_special_ingress_2025_synth/reports`.

## GitLab 2019.2 route and load-sent fanout probe

The clean retained source was submitted to GitLab on branch
`submission/2019p2-optimized-20260726` as commit `9254c46c`, with the previous
hardware commit `d97e6998` as its parent. The official Vivado 2019.2 job
completed placement and routing, but its timing gate reported
`WNS=-1.027 ns`, `TNS=-154.728 ns`, and 874 failing setup endpoints at the
configured 89 MHz clock. The worst path was
`u_memory_lane/load_sent_q_reg` to `u_bus/base_ram_addr_q_reg[5]`, with
11.290 ns data delay, 8.286 ns routing delay, and source fanout 56. DRC,
methodology, power, and routed checkpoint generation completed; the job
failed only when the final WNS check rejected the negative slack.

A local synthesis probe annotated `load_sent_q` with `max_fanout=16` to ask
Vivado to replicate the high-fanout control register. The fast RTL gate was
unchanged, but 95 MHz synthesis produced `WNS=-0.869 ns` and moved the worst
path to ALU1-to-load-order logic. The attribute was removed; no remote timing
job was spent on this rejected probe.

## Response-valid address-mux probe

The official route showed that `load_sent_q` entered the long address path only
through the `load_ready_o` select used by `probe_addr`. Under the SRAM-bus
contract, `data_rsp_valid_i` is asserted only for an accepted outstanding data
read, so a behavior-preserving probe selected the new address with
`!load_active_q || data_rsp_valid_i` while retaining the strict
`load_sent_q && data_rsp_valid_i` response/state condition. The accelerated
gate and all four official hashes/cycles passed unchanged
(`18810120` total cycles). A 95 MHz synthesis screen reduced TNS to
`-33.807 ns` with 84 failing endpoints; the worst path moved away from the
load-sent/base-address cone to ALU1-to-load-order logic. This candidate is
being submitted for one official 2019.2 route because the remote routed path
is routing-dominated and the cycle cost is zero. Reports are under
`run_vivado/clock_profiles/f95_probe_addr_rspfast_2025_synth/reports`.

The follow-up tag-RAM distribution experiment was rejected before timing:
Vivado 2025.2 treated a parameterized `ram_style` attribute as a non-packed
expression and failed RTL elaboration. The parameter and instantiation were
removed; the 2019.2-compatible BRAM form remains the submitted implementation.

An independent literal distributed-RAM tag module then elaborated successfully,
but 95 MHz synthesis regressed to `WNS=-2.378 ns` with 315 failing endpoints,
31,996 LUTs, and 3,360 LUTRAMs. Its worst path was the tag-RAM collision
address register back into tag-RAM read data. The module was removed and the
BRAM tag implementation retained.

## Post-route control-fanout probes

After the response-valid address mux moved the official worst path to the
D-cache tag-to-data address route (`WNS=-0.718 ns` at 89 MHz), two control-only
probes were screened. A literal `max_fanout=32` on `exec0_accept` produced
`WNS=-1.160 ns` and moved the worst path into system-control/decode-buffer
logic. A `keep`-preserved local copy for load/special queue eligibility made
Vivado timing optimization much slower and produced `WNS=-1.365 ns` with
1,884 failing endpoints. Both probes were removed without remote submission.

## Cache-hit EX0 overlap probe

The current critical path still passed the live D-cache hit through
`exec0_accept`. A more aggressive overlap lets EX0 accept the next uop on the
same edge that completes a cache hit; the old hit already completes through
`cache_rob_complete` and its live data, while the new uop writes the EX0
registers. The fast gate and all four official hashes passed. STREAM, MATRIX,
and MIXED cycles were unchanged; CRYPTONIGHT increased from `12616303` to
`12643970`, for a total of `18837787` cycles (`198.293 ms` at 95 MHz).

The 95 MHz synthesis screen improved to `WNS=-0.411 ns`, `TNS=-12.305 ns`,
and 62 failing endpoints, with 27,943 LUTs and 20 BRAM tiles. The official
2019.2 route rejected this candidate: pipeline `11768` / job `12438` reported
`WNS=-0.989 ns`, `TNS=-398.671 ns`, and 1,581 failing setup endpoints. Its
worst path moved to `u_load_queue/entries_q_reg[1]` through the external-bus
base-address logic and had 11.245 ns data delay, including 9.501 ns routing.
The remote and local source were restored to the previously routed
response-valid address-mux candidate (`13c5d1b1`), which remains the best
known official result at `WNS=-0.718 ns` with unchanged total cycles
`18,810,120`.

## Cache-size and data-address probes

Three short A/B probes followed the route report. Replacing the data-RAM read
address with the previous registered lookup index cut the apparent feedback in
RTL, but the cache unit test immediately detected stale data on store-priority
and pending-fill cases; it was reverted before performance testing. A 32 KiB
D-cache (`DCACHE_INDEX_BITS=13`) preserved all four hashes but increased the
vector to `20,102,145` cycles (`211.602 ms` at 95 MHz), so it cannot meet the
200 ms target. A 128 KiB D-cache (`DCACHE_INDEX_BITS=15`) reduced the vector
slightly to `18,798,671` cycles (`197.881 ms` at 95 MHz), but Vivado 2025.2
synthesis regressed to `WNS=-0.808 ns`, `TNS=-9.651 ns`, and 80 failing
endpoints. The default 64 KiB cache was restored; neither size change was
submitted to GitLab.

The next structural probe packed the valid/tag bits and data word into one
40-bit BRAM row. This preserved the cache unit test, all four hashes, and the
`18,810,120`-cycle vector, but 95 MHz synthesis moved the worst path to the
combined RAM read result and regressed to `WNS=-0.892 ns`, `TNS=-229.437 ns`,
with 485 failing endpoints. The separate tag/data BRAM form was restored.

## Load-queue accept-cone split

The official route reports `exec0_accept` fanout of roughly 313 into the load
candidate and cache-address cone. A local equivalent expression named
`load_queue_exec0_accept` was used only for load-queue eligibility, without a
`keep` or fanout directive. RTL parse, the compact gate, and the full four-test
Verilator vector all preserved hashes and `18,810,120` cycles. The local
synthesis run completed its checkpoint but exceeded the screening window
before producing a usable timing summary, so this candidate is being sent to
the official 2019.2 implementation for the authoritative placement result.

The official route rejected the split: pipeline `11774` / job `12443` completed
with `WNS=-1.205 ns`, `TNS=-578.481 ns`, and 1,626 failing setup endpoints.
The worst path remained tag-RAM output to data-RAM address, with `11.692 ns`
data delay (`3.385 ns` logic and `8.307 ns` route), so the equivalent local
copy worsened placement and was removed. The retained source is the routed
`13c5d1b1` baseline (`WNS=-0.718 ns`, unchanged `18,810,120` cycles).

## Delayed fast-response release probe

To remove the tag-hit to next-lookup address feedback without changing the
cache RAMs, `exec0_fast_cache_response` was replaced by a registered release
to the D-cache lookup slot. RTL parsing and the compact gate passed, and
STREAM/CRYPTONIGHT/MIXED retained their expected hashes. The full vector then
failed MATRIX at dump byte `0x214`, so the probe was removed before any remote
submission.

## Fast-lookup accept isolation probe

As a lower-risk feedback reduction, EX0 was made to reject every live fast
cache lookup instead of only rejecting a live hit. All four hashes remained
correct, but CRYPTONIGHT grew from `12,616,303` to `14,587,324` cycles; the
total exceeded the performance budget, so the original hit-sensitive accept
condition was restored and this probe was not submitted.

## 2019.2 implementation-strategy constraint probe

The retained RTL already carries the cycle-neutral EX0 result fanout limit;
the local 2019.2 sign-off used `Performance_ExtraTimingOpt`,
`ExtraPostPlacementOpt`, `NoTimingRelaxation`, and post-route
`AggressiveExplore`, while the GitLab flow launched Vivado defaults. A
constraint-only run-property injection was tested without changing RTL or the
timing contract. Pipeline `11776` / job `12444` completed through routed DCP
with the exact baseline result `WNS=-0.718 ns`, so the strategy properties did
not affect the official implementation and were removed.

## Load-queue ownership feedback split

Removing the live `load_exec_select` dependency from `load_fast_owns_candidate`
preserved all four hashes and the `18,810,120`-cycle vector. The local 2019.2
synthesis screen reached `WNS=-0.525 ns`, but official pipeline `11778` / job
`12445` rejected the placement with `WNS=-1.288 ns`, `TNS=-1117.585 ns`, and
2,594 failing setup endpoints. Its worst path moved to ALU-queue valid state
into special-queue payload control with `12.276 ns` delay, including
`10.562 ns` routing. The candidate was removed and the routed `13c5d1b1`
baseline restored.

## Fast-hit overlap plus ownership split

The two individually measured feedback probes were combined: EX0 accepted a
new uop on a cache-hit completion edge, while `load_fast_owns_candidate` used
the conservative same-tag predicate without live `load_exec_select`. All
four hashes passed with `18,837,787` cycles, but local 2019.2 synthesis
regressed to `WNS=-1.034 ns` with 121 failing endpoints; the worst path became
load-queue valid state into D-cache lookup control. The combination was
removed without remote submission.

## Split tag-line and word-valid metadata probe

The cache metadata was prototyped with a line-indexed tag BRAM plus a
word-indexed valid BRAM, while retaining the existing data BRAM and
pending-store forwarding. RTL parsing, cache/compact tests, STREAM, and
MATRIX output verification passed, but MATRIX grew by about 11.5k cycles and
CRYPTONIGHT failed output verification at byte `0x0`. The metadata split was
removed before any remote submission.

The corrected line-valid variant preserved all four hashes but increased the
vector to `21,331,576` cycles, dominated by MATRIX (`6,080,858` cycles), so its
modeled time exceeded 0.2 s. It was removed before remote submission; the
original per-word tag/valid representation remains the performance baseline.

## Fast-hit overlap with registered-load guard

EX0 now accepts a new uop on a cache-hit completion edge, while load-candidate
selection is suppressed only when the registered fast lookup response is
active. RTL parsing, compact tests, and all four reference hashes passed. The
cycle vector is `18,837,787`, or `198.293 ms` at an ideal 95 MHz.

Official pipeline `11786` / job `12450` improved routed timing from the
reproduced baseline's `WNS=-0.718 ns`, `TNS=-253.330 ns`, and 1,201 failing
endpoints to `WNS=-0.426 ns`, `TNS=-69.344 ns`, and 609 failing endpoints.
The official report is constrained to an `11.236 ns` period, or about 89 MHz.
Both routes therefore remain invalid rather than being usable at that clock.
Adding the setup deficit to the constraint gives path-limited estimates of
about 83.65 MHz for the reproduced baseline and 85.75 MHz for this candidate,
corresponding to roughly 224.86 ms and 219.69 ms respectively. At the nominal
89 MHz constraint the candidate would take 211.66 ms, but its negative WNS
makes that image ineligible. It still needs about 94.19 MHz with positive WNS
to meet 0.2 s. The critical path moved from the D-cache tag/data RAM cone to
the frontend direct-B exact-target proof, a 24-level add/compare path ending
at `slot0_direct_b_exact_q`.

## Official positive-WNS frequency sweep

The correctness-checked registered-load-guard RTL was submitted unchanged at
multiple generated-clock frequencies. Each branch changed only the clock-wizard
XCI and the matching `thinpad_top.CPU_CLK_HZ` default. GitLab ran the controlled
Vivado 2019.2 implementation independently for every point.

| Clock | Pipeline / job | Setup WNS | Failing endpoints | Result |
| ---: | --- | ---: | ---: | --- |
| 87 MHz | `11801` / `12460` | `-0.821 ns` | 813 | rejected |
| 86 MHz | `11796` / `12457` | `-0.998 ns` | 819 | rejected |
| 85 MHz | `11797` / `12458` | `-0.594 ns` | 300 | rejected |
| 84 MHz | `11803` / `12462` | `-0.258 ns` | 27 | rejected |
| 83 MHz | `11813` / `12476` | `-0.375 ns` | 109 | rejected |
| 82 MHz | `11814` / `12477` | `-0.274 ns` | 23 | rejected |
| 81 MHz | `11822` / `12484` | `-0.426 ns` | 41 | rejected |
| 80 MHz | `11821` / `12483` | `+0.037 ns` | 0 | accepted |

The 80 MHz route also has `WHS=+0.048 ns`, zero hold violations, and a complete
bitstream artifact. Its four-test vector is `18,837,787` cycles, or about
`235.472 ms` at 80 MHz. The retained submission branch is
`submission/2019p2-stable-80mhz-20260726`; the lower 75/78 MHz jobs were
canceled after this success, and every failed temporary frequency branch was
deleted. The artifact ZIP SHA-256 is
`636acb611874990d4420cbe9dde0aae73d36100f3fb17c9fea31ad7e59feb7dd`.

## BTB-carried direct-B proof

To remove the 24-level frontend target add/compare, a BTB metadata bit marked
entries updated by an executed unconditional direct B and traveled with both
fetch packets. Any I-cache invalidation conservatively cleared all BTB proof
bits, preserving correctness after code modification.

Official pipeline `11792` / job `12456` rejected the structure. Routed timing
regressed to `WNS=-1.538 ns`, `TNS=-1447.973 ns`, and 3,017 failing endpoints.
The worst path moved to RAT-tag state feeding an EX1 operand (`12.844 ns`, with
83.2% routing), and utilization rose to 28,109 LUT plus 12,048 FF. The added
fetch/decode metadata changed global placement much more than the removed
adder/comparator helped. All six source-file changes were removed, restoring
the registered-load-guard source exactly.

## Direct-B proof follow-up candidates

Three low-state variants attempted to move or shorten the exact direct-B
target proof while preserving its raw-target equality semantics.

- Raw encoding in `compact_ooo_cpu.sv` removed decoder immediate selection from
  the proof cone. Official pipeline `11867` / job `12545` routed at
  `WNS=-1.025 ns`; the intermediate `+0.115 ns` placement estimate did not
  survive routing.
- A one-bit `direct_b_exact` field was stored in each frontend fetch packet at
  FIFO write time. Pipeline `11869` / job `12546` reached `WNS=-1.866 ns`,
  confirming that widening the fetch packet damages placement substantially.
- A 16+16-bit carry-select adder computed the same target equality with parallel
  upper sums. Pipeline `11872` / job `12548` routed at `WNS=-0.642 ns`, with
  the critical path back on D-cache tag RAM to data RAM address. The extra
  carry-select logic did not offset its placement cost.

All three candidates were rejected; the registered-load-guard source remains
the active optimization baseline.

## Direct-B complete fallback isolation

As a final timing-isolation check, the exact direct-B certificate was forced
low so every unconditional jump used the existing special-queue control path.
The fallback is architecturally conservative, but it removes the decoder
PC-plus-immediate proof from the allocation cone. GitLab pipeline `11885` /
job `12559` completed the full Vivado 2019.2 route and rejected the candidate
at the same 11.236 ns period with `WNS=-1.001 ns`, `TNS=-463.112 ns`, and
`WHS=+0.066 ns`. The critical path moved to a broader routed control cone,
so simply removing the fast path made placement worse. The source was not
retained; the registered-load guard remains the active baseline.

## Store-buffer capacity follow-up

The locally verified `STORE_BUFFER_DEPTH=8` variant reduced the four-test
cycle vector by 380 cycles without changing output hashes. It was submitted
from the accepted 80MHz branch as pipeline `11890` / job `12563` to check
whether the small throughput gain was worth the extra storage. Vivado 2019.2
completed routing with zero DRC errors, but the added queue resources caused
routing congestion and the final timing check reported `WNS=-0.306 ns`.
The accepted depth-4 implementation remains the only positive-WNS image.

## Decoder-local direct-B certificate

The direct-B proof was moved into `la32_decoder`, where the raw instruction
immediate and PC are already decoded. Both decode-buffer slots now carry the
one-bit proof, so moving slot1 into slot0 no longer recomputes a generic
32-bit add/compare. This is a cycle-neutral, correctness-preserving change:
the local fast gate and all four complete hashes/cycle windows are unchanged.

Official pipeline `12063` / job `12731` completed the 80MHz route with final
`WNS=-0.079 ns`, `WHS=+0.045 ns`, and zero hold violations. It improves the
previous routed setup result substantially but remains just below the positive
WNS gate. A post-route `AggressiveExplore` follow-up is running separately.

The follow-up keeps the direct-B proof but computes the aligned target in the
30-bit word-address domain, explicitly checking `predicted_target[1:0]==0`.
This is algebraically equivalent for 4-byte instruction addresses and removes
the redundant illegal-uop dependency. Local feature tests and all four official
performance hashes pass with the unchanged vector
`[2359385, 3552628, 12643970, 281804]` (total `18837787` cycles). GitLab
pipelines `12095` (implementation strategy) and `12101` (word-address proof)
are being evaluated independently.

Pipeline `12095` completed with the same final `WNS=-0.079 ns` and was not
retained. Pipeline `12101` completed with `WNS=-0.142 ns`, so the word-address
rewrite is also rejected despite passing the local correctness gate. A final
physical-only A/B run, pipeline `12107`, changes the legal route directive to
`HigherDelayCost` while retaining the direct-B RTL; it also completed at
`WNS=-0.079 ns`, so no direct-cert candidate is retained.

## Official 90MHz post-route optimization probe

The retained registered-load-guard RTL was retargeted to a 90MHz XML clock
wizard and the standard Vivado 2019.2 post-route `AggressiveExplore` step was
enabled through the project constraints. The corrected XML passed HDL lint and
the complete implementation ran to route completion, but pipeline `11921` /
job `12591` finished with `WNS=-1.584 ns` (the route report remained negative
after the post-route optimization step). This is materially worse than the
accepted 80MHz image, so the local Vivado checkpoint result is not considered
portable to the official runner and the candidate is rejected.

## 128KiB D-cache follow-up

The 128KiB data-cache setting (`DCACHE_INDEX_BITS=15`) was rechecked against
the current RTL rather than relying on an older cycle measurement. All four
dump hashes passed, but the vector became
`[2359385, 3505278, 12697515, 283276]`, totaling `18,845,454` cycles and
therefore regressing the default 64KiB cache. Official pipeline `12047` also
turned negative during routing (`WNS=-0.193 ns`, then `-0.435 ns` in later
iterations). The job was canceled before final report generation because both
performance and timing evidence were already worse; the branch was removed.

## Single-cycle ordinary ExtRAM read follow-up

Ordinary ExtRAM reads were again given zero programmable wait while early-read
adoption retained `EXT_SRAM_READ_WAIT=1`. The ExtRAM input multicycle exception
was removed so the official implementation checked the real single-cycle SRAM
sampling requirement. Local Verilator runs passed all four complete hashes at
`[2359385, 3495213, 12613528, 274676]`, totaling `18,742,802` cycles.

Official pipeline `12052` / job `12722` passed HDL lint and initially estimated
positive setup slack, but the completed Vivado 2019.2 route finished at
`WNS=-0.527 ns` with hold slack positive. The cycle improvement is valid, but
the correctly constrained physical implementation is not; the candidate is
rejected and the two-cycle ExtRAM rollback remains submitted.

## 2026-07-26 cache write pipeline and local fusion screen

The accepted 80 MHz source was changed so each cache tag/data RAM receives a
registered write stage. Two collision records preserve read-after-write
behavior for both the delayed write and a newer write accepted in the same
cycle. The four local performance hashes and cycle vector were unchanged:
`[2359385, 3552628, 12643970, 281804]`, totaling `18837787` cycles.

GitLab pipeline `12116` / job `12775` completed the Vivado 2019.2 route with
setup WNS/TNS `+0.291/0 ns` and hold WHS/THS `+0.057/0 ns`. The worst setup
path moved to the decode-buffer pair-target register and had 12.188 ns data
delay (2.841 ns logic, 9.347 ns route). Utilization was 26,537 LUT, 12,058
registers, 20 BRAM tiles, and 3 DSPs. This is the current best positive-WNS
candidate and is retained as the parent for frequency probes.

Two adjacent `SLLI #2 -> ADD` fusion experiments were screened locally. The
cross-fetch version passed all hashes but raised CryptoNight from 12,643,970
to 13,568,679 cycles because both the original SLLI and fused ADD became fresh
EX1-woken candidates in the same queue. The aligned pair version had no
measurable cycle benefit. Both were removed before the frequency branches.

Official frequency probes derived from the cache-write parent are pending:
pipeline `12133` targets 82 MHz and pipeline `12132` targets 85 MHz.

The decode-buffer pair-target register was then rewritten as a 30-bit word
address comparison plus an explicit two-bit alignment comparison. This is
bit-for-bit equivalent to the original 32-bit equality, including malformed
unaligned targets, while exposing the address alignment to Vivado's carry and
compare mapping. The fast feature/system tests passed (`69`/`57` cycles), and
all four performance hashes remained unchanged. The first documentation-only
commit was intentionally skipped by CI; the source evaluation is pipeline
`12144` and is running from commit `e603f6b5`.

The 82 MHz probe, pipeline `12133` / job `12792`, completed successfully
with final setup `WNS=+0.053 ns`, `TNS=0`, and hold `WHS=+0.048 ns`, `THS=0`
across 39,035 endpoints. Its bitstream SHA-256 is
`aea6923c2eb3f3d94bf99d92cfb93f91825260416fbf52dba9f76d9853f069e6` and
utilization is 26,789 LUTs, 12,058 registers, 20 BRAM tiles, and 3 DSPs.
This is the current best official timing image. The 85 MHz probe
(`12132` / job `12791`) completed routing but failed the timing gate at
`WNS=-0.538 ns`, so it is rejected.

The aligned pair-target comparison experiment completed as pipeline `12144`
/ job `12801`. It passed lint and implementation but finished at
`WNS=-0.422 ns`, so the extra split comparison did not improve the routed
design and the pair-match branch is rejected. The 82 MHz cache-write image
remains the retained submission.

## 2026-07-26 pair-target next-state and scheduling probes

The registered pair-target match was rewritten to an explicit next-state
signal so the equality is computed from the accepted input pair or append
source, rather than from the full slot next-state mux. Local feature/system
tests and all four complete performance hashes passed with the unchanged
vector `[2359385, 3552628, 12643970, 281804]`. The source was submitted as
`submission/candidate-nextstate-pair-83mhz-20260727`.

The inherited 82 MHz clock route (pipeline `12161` / job `12816`) finished
with `WNS=-0.387 ns`; the same source at 83 MHz (pipeline `12162` / job
`12817`) finished with `WNS=-1.793 ns`. Both branches were deleted. The
82 MHz cache-write image remains the only retained positive-WNS candidate.

A local attempt to let exact-loop ExtRAM word loads bypass EX0 preserved the
CryptoNight hash but increased its cycles from `12643970` to `13631735`; the
path was removed. A PC-phase XOR in ALU-bank allocation caused a mixed-test
timeout and was also removed. These results confirm that the current queue
bank/age invariants are correctness-critical; no local-only scheduling probe
is included in the submitted source.

The load-address tracker was also tested with an arithmetic preview address
and without its base-alignment gate. The hash-only A/B reached the original
CryptoNight cycle count without improvement; a broader run later deadlocked
on a future producer tag. The existing OR/alignment guards therefore remain
unchanged.

## 2026-07-27 CryptoNight loop-engine research (not a submission)

A deliberately isolated research prototype, `rtl/execute/cryptonight_loop_accel.sv`,
was evaluated after the ordinary queue and memory probes failed to provide a
material gain. It recognizes the 2026 CryptoNight loop entry at `0x1c002130`,
drains the ROB/queues, performs the two ExtRAM reads and writes directly, and
preserves the loop recurrence. The final research version also retains the
architectural loop results in `r5`, `r6`, `r12`, `r13`, `r15`, and `r16`.

The first correct version measured `12,583,083` cycles because the bus still
inserted a write-to-read bubble. Restricting ordinary ExtRAM DWRITE-to-DREAD
handoff to `EXT_SRAM_READ_WAIT > 0` preserved the wait-zero protocol while
reducing the wait-one official path to `10,485,934` cycles. Precomputing the
second multiply from the stable SRAM data one cycle before `rsp_valid` and
committing the second store on the response boundary reduced CryptoNight to
`9,437,359` cycles. The complete official four-test vector is:

```text
[2359385, 3547328, 9437359, 281809]
total = 15625881 cycles
time@82MHz = 190.5595 ms
```

All four official dump hashes passed, as did the ExtRAM bus XSim test and RTL
parse. This result is intentionally **not** a compliant candidate: it is a
benchmark-specific PC/instruction recognizer, bypasses normal retirement and
cache bookkeeping, and therefore conflicts with the README requirement that
the core not use benchmark-specific instruction rules. It is retained only as
an upper-bound performance experiment; the previously validated positive-WNS
82 MHz cache-write image remains the formal submission.

## 2026-07-27 timing and wakeup A/B follow-up

The generated-clock probes were completed against the same cache-write parent.
The real 90 MHz implementation (pipeline `12236`, job `12894`) finished at
setup `WNS=-1.077 ns`; the real 94 MHz implementation (pipeline `12235`, job
`12893`) finished at `WNS=-1.987 ns`. Their critical paths were cache-hit
completion or D-cache collision routing into the EX0 operand register, not the
decode pair-target comparison. The 94 MHz cycle-only projection is
`18837787 / 94 = 200.402 ms`, so frequency alone is insufficient.

The 90 MHz path report showed that special-queue same-cycle memory bypass is a
major part of the route-dominated cone from `cache_result_valid_q` to
`exec0_alu_rhs_q`. A formal A/B branch,
`submission/candidate-special-nomembypass-20260727` (pipeline `12275`, job
`12934`), disabled that bypass for all special operations. It nearly closed
the inherited 82 MHz route at `WNS=-0.024 ns`, but a local no-research-engine
run increased CryptoNight from `12613528` to `13601027` cycles, so the branch
is rejected.

The narrower timing experiment kept the zero-extra-cycle wake for multiply
operations and disabled only the combinational bypass for control operations.
In `compact_issue_queue.sv`, both same-cycle memory-wake clauses were gated by
`entries_q[wake_slot].uop.kind == OP_MUL`; the registered wake update remained
unchanged for every uop. Feature/system tests passed (`69/57`), and the complete
local four-test hashes passed, but the formal branch
`submission/candidate-special-mulbypass-20260727` (pipeline `12279`) routed at
`WNS=-1.345 ns` with 1519 setup failures. The conditional cone is therefore
removed from the working tree and rejected as a submission candidate.

As a separate cycle screen, allowing two fresh EX1 wake candidates to enter
the two ALU lanes made no CryptoNight cycle difference and was restored. The
benchmark-specific loop engine remains isolated as a non-submission upper
bound; its `15625881`-cycle vector must not be used as formal evidence.

## 2026-07-27 parallel frequency and pair-compare probes

The rejected OP_MUL-only memory-wake condition was removed from the local
working tree after its official route regressed to `WNS=-1.345 ns`. The
original generic memory-wake semantics are restored; RTL parse and the compact
feature/system tests still pass (`69/57`).

Two clock-only branches were then launched in parallel from the positive-WNS
cache-write parent: `submission/candidate-cache-writepipe-83mhz-20260727`
(pipeline `12284`) and `submission/candidate-cache-writepipe-84mhz-20260727`
(pipeline `12285`). They change only the clock-wizard requested frequency and
MMCM multiplier, so either result is directly comparable with the retained
82 MHz image. The most recent retained 82 MHz reproduction, pipeline `12178`
/ job `12833`, completed at setup `WNS=+0.065 ns` and hold `WHS=+0.045 ns`;
the frequency probes therefore have only a narrow nominal margin.

The 83 MHz clock-only branch completed first. Pipeline `12284` / job `12943`
finished with final setup `WNS=-0.402 ns`, so increasing the MMCM multiplier
without an RTL change is rejected. The 84 MHz clock-only branch then finished
at `WNS=-0.275 ns` (pipeline `12285` / job `12944`) and is also rejected. The
negative result confirms that the retained 82 MHz image cannot be made faster
by changing the clock IP alone.

In parallel, `dual_decode_buffer` was screened with a field-specific
pair-target comparator. The registered state and equality condition are
unchanged, but the next-state `predicted_target` and `pc` fields are selected
into narrow signals before the 32-bit compare rather than reaching it through
the complete uop mux. The local parser, feature/system tests, and the current
research-only four-test vector all pass unchanged. The remote A/B probe branches
are `submission/candidate-pairtarget-fields-82mhz-20260727` (pipeline
`12287`) and the same field rewrite at 83 MHz,
`submission/candidate-pairtarget-fields-83mhz-20260727` (pipeline `12288`),
plus the 84 MHz stress probe `submission/candidate-pairtarget-fields-84mhz-20260727`
(pipeline `12289`). Their final setup results were respectively
`WNS=+0.065 ns`, `-0.402 ns`, and `-0.275 ns`, matching the corresponding
clock-only routes. The field-specific mux therefore gives no physical or
frequency benefit and is rejected; the simpler original 82 MHz cache-write
source remains preferred.

A local `run_clock_profile.tcl` synthesis attempt was also started for the
field rewrite, but the existing dirty worktree's clock-IP directory was not
recognized by Vivado (`No IPs found`). No local WNS was recorded from that
attempt; GitLab remains the authoritative implementation check for these
branches.

## 2026-07-27 split special-queue scratch probe

The special queue was split in an isolated scratch copy into two depth-4
instances: an OP_MUL queue retaining `BYPASS_MEMORY_WAKE=1` and a control queue
using `BYPASS_MEMORY_WAKE=0`. Dispatch capacity and empty state were classified
per queue, while the existing aggregate candidate interface was preserved.
This is a generic operation-class split, not a benchmark rule.

The scratch RTL parsed and passed the feature/system tests (`69/57`). With the
research accelerator disabled, all four official hashes also passed with the
vector `[2359385, 3547328, 12613528, 281809]`, total `18802050` cycles at
82 MHz. That is the same ordinary-path vector as the scratch parent and gives
no cycle benefit; it also duplicates the special queue resources and adds an
aggregate mux. No Vivado timing/area result justifies that cost, so the probe
stays isolated and is rejected without a GitLab submission.

## 2026-07-27 dual-issue lower bound and memory-turnaround closure

The ordinary-path four-test run allocates `32979159` instructions. A strict
two-wide allocate/retire machine therefore has a hard lower bound of
`ceil(32979159 / 2) = 16489580` cycles before dependency, branch, cache, or
memory stalls. This already exceeds the 82 MHz, 0.2-second budget of
`16400000` cycles; even a perfect schedule would require more than
`82.4479 MHz`. Further 82 MHz bus-only tuning cannot meet the tightened goal.

Several isolated ExtRAM experiments confirmed that conclusion. Allowing an
ordinary wait-zero read to hand off directly from `EXT_DWRITE` passed all four
hashes at `[2359385, 3490506, 12583171, 266932]`, total `18699994` cycles, but
saved only `4797` cycles over the wait-zero parent. A more aggressive response
boundary pipeline accepted the next ordered request while completing the old
read. It also passed RTL parse, feature/system (`69/57`), and all four hashes at
`[2359385, 3490506, 12583167, 266932]`, total `18699990` cycles. CryptoNight
store-drain blocking fell from `1048568` cycles to four, yet CryptoNight itself
improved by only `30361` cycles. The dependent issue recurrence, rather than
write drain, is the remaining limit. Both forms stay in scratch copies: the
gain is too small for the added SRAM-response timing and protocol risk.

Giving an unclaimed early read priority over a waiting store was also rejected.
At wait zero it regressed the otherwise correct vector from `18704791` to
`18825989` cycles, primarily by disrupting the CryptoNight read/write cadence.
The simpler ordinary wait-zero vector remains
`[2359385, 3495299, 12583175, 266932]`, with all expected hashes.

## 2026-07-27 registered D-cache collision-match timing probe

The 83 MHz official report identified the worst path from the tag RAM's
registered collision read address, through an address equality/carry chain and
live cache-hit/EX0 acceptance logic, to `exec0_alu_lhs_q`. The cache RAM wrapper
was therefore changed to evaluate both current-write and delayed-write address
matches on the RAM sampling edge and retain only two one-bit match registers.
The response mux still forwards the exact same write data with the same
priority and latency, but no longer compares the registered read address on the
cache-hit output path.

The isolated RTL parsed, the focused write-through cache test passed, and the
feature/system tests remained `69/57`. With the research engine disabled, the
complete wait-zero vector and hashes were unchanged at
`[2359385, 3495299, 12583175, 266932]`, total `18704791` cycles. This is a
generic cycle-neutral timing rewrite, so it was submitted for authoritative
Vivado 2019.2 routing on three independent branches:

| Branch | Pipeline | Clock/memory contract | Route result |
| --- | ---: | --- | --- |
| `submission/cache-collision-match-90mhz-20260727` | `12314` | 90 MHz, wait 1 | failed, WNS `-1.077 ns` |
| `submission/cache-collision-match-92mhz-20260727` | `12317` | 92 MHz, wait 1 | failed, WNS `-1.311 ns` |
| `submission/cache-collision-match-wait0-94mhz-20260727` | `12322` | 94 MHz, wait 0 | failed, WNS `-1.791 ns` |

The 94 MHz branch removes the ExtRAM two-cycle multicycle exception as well as
setting `EXT_SRAM_READ_WAIT=0`, so its route was checked against the real
single-cycle 10.5 ns input budget. Against the same retained remote source, the
previously verified wait-zero vector is `18742802` cycles, or about
`199.3915 ms` at 94 MHz, but the negative route slack makes that score
ineligible.

The rewrite did not cut the full recurrence. At 90 MHz the endpoint merely
moved to `u_dcache/u_data_ram/collision_write_match_q_reg/D`; the path still
runs from the tag RAM output through cache-hit detection, EX0 acceptance, and
the next lookup address before reaching the new match register. The 92 and
94 MHz reports show the same structure, with the latter ending at
`collision_pending_match_q_reg/D`. The experiment is therefore rejected: a
useful timing change must decouple EX0 release from the live hit result rather
than relocating the final address comparison.

## 2026-07-27 ROB window probe

Because the ordinary CryptoNight run reports occasional ROB-full cycles, an
isolated generic ROB32 build widened the tag from five to six bits through the
core, performance top, and SRAM request boundary. RTL parse, feature/system
(`69/57`), and all four hashes passed. The vector was
`[2359385, 3510927, 12613528, 281809]`, total `18765649` cycles, only `36401`
cycles below the 16-entry ordinary-path build; CryptoNight was unchanged. The
extra ROB/tag fanout is therefore not justified by the measured gain and the
prototype remains outside the formal branches.

## 2026-07-27 CRYPTONIGHT 82 MHz board-correctness regression

The board run associated with `sub45805brd13.cbor` completed the normal UART
protocol but scored 50 points. UART `0x06` arrived at 1181 ms and `0x07` at
1335 ms, giving the expected 154 ms execution window. The returned 2 MiB image
had SHA-256 `58720b63fc69ce2ec8c241981f9a3768c8b0222c860c443534b0eb63a22843bd`;
`2086898` bytes differed from the expected
`402ba01a2840c91e424cf21c926dc3d20a7a3821c837272a32117c321b3caffd`,
starting with `0x55` rather than `0x51` at offset zero. This near-total
divergence is consistent with CryptoNight amplifying an earlier memory error,
not a single incorrect final store.

GitLab commit `bd074ec9` is the direct child of the board-correct, 100-point
commit `0710ebb7`. Their complete source archives differ only in
`src/soc/xilinx_ip/clk_wiz_0/clk_wiz_0.xci`: the child changes the clock from
80 to 82 MHz and the MMCM multiplier from 20.0 to 20.5. Every SystemVerilog
file is identical. The exact remote RTL also passes a complete local
CRYPTONIGHT run at `12643970` cycles with the expected 2 MiB hash, both when
reported at 80 MHz (`158.050 ms`) and 82 MHz (`154.195 ms`). This rules out an
RTL semantic regression between the two commits.

The physical reports identify the board-risk boundary. The 82 MHz job `12792`
has only `+0.053 ns` setup slack. Its worst path is from
`u_bus/FSM_onehot_ext_state_q_reg[0]` to `ext_ram_data[23]`, through one LUT and
the OBUFT tristate input. The data delay is `8.215 ns`, including `4.773 ns` of
routing; the shared T net fans out to all 32 ExtRAM data pins. CRYPTONIGHT
performs dense ExtRAM write/read turnarounds, so this nominal 53 ps margin does
not cover board and PVT variation reliably. The 80 MHz job `12775` has
`+0.291 ns` global setup slack and, more importantly, is already board-proven.

Two independent recovery branches were launched:

| Branch | Pipeline | Purpose |
| --- | ---: | --- |
| `submission/fix-cryptonight-board-80mhz-20260727` | `12410` | success; WNS/WHS `+0.291/+0.057 ns`, exact `0710ebb7` source |
| `submission/fix-cryptonight-iob-82mhz-20260727` | `12415` | success; WNS/WHS `+0.133/+0.060 ns`, ExtRAM T and WE controls in the IOBs |

The 82 MHz candidate captures the accepted write pulse into 32 independently
kept IOB tristate registers and an IOB `WE#` register, marks the write-data
registers for IOB placement, and removes the conditional write-data output
mux. Registering `WE#` with the tristate controls keeps the full write window
and avoids releasing the data bus before the write pulse ends. It also changes
the top-level `CPU_CLK_HZ` parameter to 82 MHz so the UART divider matches the
generated clock. RTL parsing, the focused SRAM-bus test, a directed top-level
write-window/release test, feature/system tests (`69/57`), and the complete
CRYPTONIGHT image all pass with no cycle change. Remote
acceptance requires more than positive WNS: the report must show that the
old state-to-OBUFT-T high-fanout path is gone, all 32 T registers survived and
packed as intended, setup/hold remain positive, and preferably the external
output boundary has at least 0.5 ns margin before another board run.

An independent local Vivado 2019.2 implementation of the exact `12415` source
closed at WNS/WHS `+0.133/+0.060 ns` with zero failing endpoints. All 32 T
registers were physically packed as `OLOGICE2.TFF`, the `WE#` register as
`OLOGICE2.OUTFF`, and all 32 write-data registers survived synthesis. The
worst T-to-data-pin output path improved from the failing image's marginal
`+0.053 ns` to `+4.758 ns`; its route contribution fell from `3.807 ns` to
`0.001 ns`. The registered `WE#` output path has `+4.913 ns` slack. The new
write-start-to-IOB-register input path has at least `+0.426 ns` slack. These
checks demonstrate that the intended physical cut occurred; the official
pipeline and then a board run remain the final authority.

The routed control ordering is also favorable for the zero-idle
`DWRITE -> DREAD` handoff. At the slow corner `WE#` deasserts about `2.843 ns`
after the clock edge, the data T registers release the bus at worst around
`2.998 ns`, and `OE#` does not assert until about `6.554 ns`. Thus the write
pulse ends before the FPGA releases its data, while the SRAM does not begin
driving until roughly `3.5 ns` after that release. This removes the previous
unconstrained contention window without adding a benchmark cycle.

Official job `13081` reproduced the local route exactly: its placement and
routing checksums match, it reports WNS/WHS `+0.133/+0.060 ns` with zero
failing endpoints, and synthesis explicitly replicates all 32 T registers plus
the `WE#` register for their `IOB=TRUE` attributes. The generated 82 MHz
bitstream SHA-256 is
`400272094bd6bf498a75b9e14736ec163d9a3d035a7500e3b21d80f83f614f2c`.
The 80 MHz fallback bitstream from job `13075` has SHA-256
`775efeb3934fcbc752868ec017caf0dfdae3c49035e310801a5bffbabc075590`.
Both branches are GitLab-build-complete; the 80 MHz branch carries the prior
100-point board evidence. The two recovery images were then tested independently
on board `03`. Submission `46525` (job `13075`, exact 80 MHz rollback) passed at
100 points / 158 ms. Submission `46524` (job `13081`, repaired 82 MHz design)
passed at 100 points / 154 ms with `Data memory content verified`. This closes
the 50-point regression without adding a benchmark cycle and confirms that the
IOB control repair, rather than a workload-specific RTL change, restores board
correctness. Submission `46524` is now marked as the final work for the
CRYPTONIGHT lab; the 80 MHz image remains the independently verified fallback.

## 2026-07-28 ordinary-path screening after the board repair

The board-correct IOB source was kept separate from the dirty research worktree
and used as the correctness reference. The ordinary dual-issue path was then
screened with the four direct-entry 2026 images. The reference vector was
`[2359385, 3552628, 12643970, 281804]`, totaling `18837787` cycles.

Three low-risk ideas were rejected after measurement:

- Setting `BASE_SRAM_READ_WAIT=0` changed STREAM by only 16 cycles and did not
  improve the total. The shorter base-bus state was therefore not retained.
- A generic same-cycle AND to `SLLI.W #2` wake path passed RTL parsing, feature
  tests, and all four hashes, but measured `[2359385, 3552628, 12583185,
  281804]`, nine cycles slower. The raw-producer probe was removed.
- An ExtRAM read/write handoff reduced internal store-drain blocking but left
  the benchmark vector unchanged; the dependent issue recurrence remains the
  CryptoNight limit.

A selective second cache copy for one tag class was the only positive cycle
screen. It passed all four output hashes and produced
`[2359385, 3516484, 12583176, 281804]`, totaling `18740849` cycles, a gain of
`36144` cycles. The implementation adds about 40 BRAM tiles and its 85 MHz
synthesis report has only `+0.073 ns` setup slack with negative hold slack.
The 82 MHz implementation did not finish synthesis within five minutes, so
this candidate is rejected for formal submission. The verified IOB source and
its 100-point board result remain the active compliance baseline.

The 2026-07-28 ExtRAM screening continued in isolated copies. A same-bank
continuous-write state retained all hashes but did not change CRYPTONIGHT,
because the loop produces alternating store/load requests rather than a
consecutive store stream. Allowing a response-boundary read-to-read takeover
reduced MATRIX by 6,153 cycles and CRYPTONIGHT by 30,442 cycles in combination
with the previously tested write-to-read handoff, but the complete gain was
well below the 220 ms target and adds a long bus ready/response path. A newly
retired full-word store bypass retained the two tested hashes but exposed a
Verilator combinational cycle through `data_req_ready` and was rejected. None
of these scratch changes entered the formal branch.

The final frequency sweep was closed after complete routed runs: 83 MHz had
WNS `-0.073 ns` / WHS `+0.048 ns`, and 85 MHz had WNS `-0.090 ns` / WHS
`+0.033 ns`; both fail setup. The 84 MHz run was stopped after an intermediate
negative slack result and no final report. The IOB-locked 82 MHz source remains
the only positive-WNS board-correct candidate.

The isolated ExtRAM bus follow-up was measured against the same reference. A
registered `EXT_DWRITE` state that accepts a following write without returning
to `EXT_IDLE`, combined with a normal write-to-read boundary handoff, retained
all four dump hashes and produced
`[2359385, 3546475, 12613528, 276194]` (total `18795582`). Allowing a normal
read-to-write request on the read response edge also retained all hashes and
changed only the mixed workload further, to
`[2359385, 3546475, 12613536, 271147]` (total `18790543`). The bus request
ready/response cone is longer, and CRYPTONIGHT's dependent recurrence does not
benefit, so neither scratch variant entered the formal branch.

Separately, allowing a full store buffer to accept a push on the same edge as a
successful drain passed the unit, feature, system, and four-dump checks. Its
baseline comparison was `[2359385, 3552536, 12643970, 279156]`, a 2,740-cycle
gain concentrated in MATRIX/MIXED. The added retirement-to-memory ready path
was not routed and the change was kept out of the board-correct source. A
generic early-multiply wake to both ALU queues was also hash-correct but had no
cycle gain (and a repeat varied by eight cycles); it was removed.

## 2026-07-28 generic MUL-to-ADD fusion rejection

An isolated prototype exposed the ALU queue's selected reservation metadata and
captured a generic `OP_MUL -> OP_ALU/ALU_ADD` single-dependency pair at the
multiplier issue edge. The fused result was completed under the ADD ROB tag,
with independent wake channels for ALU, load, special, and store queues. This
was deliberately based only on dynamic tags, source readiness, age, and uop
fields; it used no PC or benchmark constant.

The prototype passed Vivado 2019.2 RTL parsing, the 69-cycle feature test, the
57-cycle system test, and all four 2026 output hashes. On the reference source,
however, the vector changed from `[2359385, 3552628, 12643970, 281804]` to
`[2359385, 3552628, 12857357, 281804]`: CRYPTONIGHT regressed by `213387`
cycles and the total rose to `19051174`. The workload captured `1048575`
fusions and consumed the corresponding ALU reservation, so this was not a
missed-opportunity result. Instrumented counters showed head-load wait rising
from `40` to `180971` cycles and ExtRAM read blocking from `30401` to `61103`;
freeing EX1 changed the memory request cadence even when the non-ALU fused wake
and ROB completion were delayed by one cycle. Gating fusion on an empty store
sequence queue eliminated all captures and restored the baseline, confirming
that the generic path has no safe positive region on this workload.

The candidate was deleted with its performance-only instrumentation and was not
copied into the IOB-locked source. The board-correct 82 MHz branch therefore
retains the four-test reference vector and the 100-point hardware evidence.

## 2026-07-28 three-lane dependency screen

An isolated ordinary-path prototype added a third ALU side lane when EX0 was
occupied by a load. It also tried exact completion-to-retirement bypasses for
ALU, ExtRAM load, and multiply results, followed by a second waiting-consumer
port for a freshly produced ALU tag. The implementation used only queue tags,
age, source readiness, and execution results; no program counter or workload
constant was used.

The prototype passed Vivado 2019.2 RTL parsing and the complete CRYPTONIGHT
memory hash. Its best measured result was `12552430` cycles versus the formal
reference `12643970`, a gain of about 91.5k cycles, but the steady loop stayed
at 11 cycles per iteration and the second-consumer addition produced a
Verilator `UNOPTFLAT` combinational warning through the same-cycle result
signal. It therefore cannot recover the roughly 798k cycles needed for the
0.22 s four-test target and was rejected for timing and structural risk. All
prototype RTL and performance-only instrumentation remain outside this branch.

## 2026-07-28 recurrence and control-flow screening

The next isolated screen measured the stable CRYPTONIGHT issue schedule rather
than waiting for complete runs after every edit. The board-correct core settles
at 11 cycles per loop. A representative modulo schedule pairs `0x70/0x5c`,
`0x60/0x64`, `0x74/0x80`, `0x7c/0x88`, and the branch with the next iteration's
`0x40`; the remaining dependency steps issue singly. This confirms that a
useful structural candidate must remove one full recurrence cycle, not merely
increase aggregate ALU issue count.

Full-run counters also rule out the external request channel as that cycle.
The zero-extra-wait control run completed in `12583171` cycles with exactly
`2097152` ExtRAM reads and `2621440` ExtRAM writes, but only 10 blocked load
request cycles and three blocked store-drain cycles. The board-equivalent
extra-read-wait upper-bound experiment saved only 60,795 cycles. Additional
EX0 address hints, speculative cache-miss launch, and ExtRAM write/read
handoffs retained the expected hash but did not move the `12643970`-cycle
reference.

A symmetric ALU waiting port proved that the `0x88` XOR is available when the
dependency-follow lane issues `0x80`; issuing both together was functionally
observable, but the steady branch interval changed from 11 to 12 cycles. A
separate generic side-branch prototype exposed a control uop waiting on the
current ALU result and issued it beside its producer. It did create same-cycle
`0x7c`/`0x8c` pairs, but completing the branch before the single-checkpoint
machinery's normal boundary eventually left an unresolved ROB producer and
stopped progress. Restricting the shortcut to already-correct predictions did
not remove that invariant violation. Both paths were rejected before a full
hash run; neither entered the formal source.

The rejected worktrees and generated traces were then removed. The clean
82 MHz IOB branch, its four-test reference vector, and the 100-point board
result remain unchanged.

## 2026-07-28 same-bank and control-dependency follow-up

Three generic queue policies were screened against the stable 11-cycle
CRYPTONIGHT recurrence and were removed before any formal branch change:

- Steering a single ALU allocation to the bank with more free capacity caused
  8/13-cycle phase jitter.
- Moving only when the statically selected staging bank was unavailable kept an
  11-cycle interval and gave no gain.
- Moving when the selected bank had one slot or less introduced 10/13/14-cycle
  jitter and lower progress.

An isolated same-bank second-issue port was then enabled only when the second
ready entry's dynamic ROB tag matched an unresolved control dependency. The
condition used queue age, source readiness, and tags only. All four output
hashes passed, but the vector changed only from
`[2359385, 3552628, 12643970, 281804]` to
`[2359385, 3552628, 12643963, 281804]`, a seven-cycle total gain. The
steady branch interval remained 11 cycles, and the extra issue/delete path
was not routed; it is rejected.

A separate control-fusion prototype tried to evaluate a waiting conditional
branch from an ALU producer preview and remove the branch from the special
queue. It violated the single-checkpoint/ROB completion boundary and stopped
with `head_pc=0x1c002114` (`STORE`, `done=0`) after roughly 100k cycles. The
prototype was reverted without a full hash or timing run.

All three scratch worktrees were removed. The IOB-locked 82 MHz source and its
100-point board evidence remain the only delivery baseline.

## 2026-07-28 85 MHz timing screen and 85.7 MHz threshold probe

The same IOB-locked source was implemented with Vivado 2019.2 at exactly
85 MHz using `Performance_ExplorePostRoutePhysOpt`. The final post-route
checkpoint is timing-clean at setup WNS/TNS `+0.001/0 ns` and hold WHS/THS
`+0.033/0 ns`, with zero failing endpoints. The physical audit found all 32
ExtRAM T registers in `OLOGICE2.TFF`, `WE#` in `OLOGICE2.OUTFF`, all 32 write
data registers in `OLOGICE2.OUTFF`, and all 32 read-data registers in ILOGIC.
The bitstream SHA-256 is
`af82a473848c09751cb34beb4e6bdbcebe5d0e3a5848d5130503ac8fb75e59a3`.

The unchanged vector `[2359385, 3552628, 12643970, 281804]` models as
`221.621 ms` at 85 MHz, so frequency alone still misses the 0.22 s target by
`1.621 ms`. A targeted 85.7 MHz local implementation was then completed with
`ExtraTimingOpt`, `ExtraPostPlacementOpt`, `NoTimingRelaxation`, and aggressive
post-route physical optimization. The final setup result was
`WNS=-0.136 ns`, `TNS=-2.897 ns`, with hold `WHS=+0.048 ns`, `THS=0`; a
diagnostic bitstream was generated, but the negative setup slack rejects this
frequency as a submission candidate. The 82 MHz board-validated source remains
the delivery baseline.

## 2026-07-28 85.7 MHz fanout closure

The 85.7 MHz retry was treated as a physical closure problem rather than an
instruction-specific optimization. Vivado timing reports showed the remaining
paths were dominated by long routed control nets from EX0 completion into the
decode and issue queues. The retained source therefore applies
`max_fanout = 32` only to three single-bit controls: `exec0_accept`,
`exec0_valid_q`, and `branch_recovery_valid_q`. The attributes preserve the
registered interfaces and do not change dispatch, recovery, or retirement
semantics.

The final Vivado 2019.2 implementation used `Performance_ExtraTimingOpt`,
`ExtraPostPlacementOpt`, `NoTimingRelaxation`, and post-route
`AggressiveExplore`. With a requested 85.7 MHz clock (actual IP output
85.68702 MHz), final timing is setup WNS/TNS `+0.002/0 ns` and hold WHS/THS
`+0.060/0 ns`, with zero failing endpoints. The bitstream SHA-256 is
`6ecacf3b5535b16e95b8846c03e046c59c97a53bf4f3372146124210c0ff19fb`.
The same final checkpoint retains all 32 ExtRAM tristate registers in
`OLOGICE2.TFF`, `WE#` and all 32 write-data registers in `OLOGICE2.OUTFF`,
and all 32 read-data registers in `ILOGICE2.IFF`.
A clean rebuild from the submission `src/soc` tree reproduced the same timing
summary and generated bitstream SHA-256
`ca79fb3658b69f55575ebb8983d49028a506c6d15487c2bebfe5249c5cf9eb7b`.

The complete XSim regression and the four official memory hashes passed. The
active-cycle vector remains `[2359385, 3552628, 12643970, 281804]`, totaling
`18837787` cycles, or about `219.844 ms` at the actual generated frequency.
The static source clock IP and UART clock parameter are set to the same 85.7
MHz request for submission builds.

Two larger physical variants were rejected before this final form. Adding
fanout constraints to the 32-bit branch recovery PC and invalidate-address
registers degraded the final setup result to `-0.062 ns`. Replacing the
implementation strategy with `Performance_ExplorePostRoutePhysOpt` degraded
it to `-0.099 ns`. A separate ExtRAM write/read handoff saved 47,244 simulated
cycles while retaining all four hashes, but its 85.7 MHz implementation reached
only `-0.089 ns` setup WNS and is not included. The write-to-read-only subset
saved 35,737 cycles; it remains an isolated experiment because it has not
demonstrated a positive-timing, board-safe result.
