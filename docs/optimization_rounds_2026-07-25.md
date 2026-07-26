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

## 2019.2 implementation-strategy constraint probe

The retained RTL already carries the cycle-neutral EX0 result fanout limit;
the local 2019.2 sign-off used `Performance_ExtraTimingOpt`,
`ExtraPostPlacementOpt`, `NoTimingRelaxation`, and post-route
`AggressiveExplore`, while the GitLab flow launched Vivado defaults. A
constraint-only probe sets those run properties while the project is open,
without changing RTL or the timing contract. It is being sent to the official
flow to determine whether the documented 2019.2 implementation strategy is
accepted by the repository hooks and closes the existing route margin.

Pipeline `11776` / job `12444` completed successfully through routed DCP and
reported the exact baseline result `WNS=-0.718 ns`, with the same critical
tag-RAM to data-RAM address path. The XDC run-property injection therefore did
not affect the official implementation strategy and was removed; the remote
flow remains on its original constraints and default implementation settings.

## Load-queue ownership feedback split

The next RTL candidate removes the live `load_exec_select` dependency from
`load_fast_owns_candidate`. It conservatively treats a same-tag fast waiting
load as owning the current queue candidate even when another candidate wins
the EX0 tournament, so the load queue `issue_ready` cone no longer references
live `exec0_accept`. Local RTL parse, compact tests, cache tests, and all four
performance images passed with the unchanged `18,810,120`-cycle vector. The
local 2019.2 synthesis screen reached `WNS=-0.525 ns`, materially better than
the previous local queue-accept probes; this candidate is being sent to the
official route for placement confirmation.

The official route rejected the change: pipeline `11778` / job `12445`
completed with `WNS=-1.288 ns`, `TNS=-1117.585 ns`, and 2,594 failing setup
endpoints. The worst path moved to ALU-queue valid state into special-queue
payload control and reached `12.276 ns` data delay, dominated by `10.562 ns`
of routing. The remote source was restored to the routed `13c5d1b1` baseline.

## Cache metadata line-grouping probes

Two local prototypes attempted to shrink the tag BRAM footprint while keeping
the word data RAM unchanged. A line-indexed tag plus word-indexed valid RAM
preserved the cache unit test but produced a CRYPTONIGHT dump mismatch because
tag replacement left stale valid state in the neighboring word. A corrected
line-indexed tag plus two-bit line-valid RAM removed that false-hit condition
and preserved all four hashes, but the vector grew to `21,331,576` cycles
(MATRIX `6,080,858`), exceeding the 0.2 s budget. Both prototypes were
removed; the original per-word metadata remains the submitted baseline.

## Fast-hit overlap plus ownership split

The two individually measured feedback probes were combined: EX0 accepted a
new uop on a cache-hit completion edge, while `load_fast_owns_candidate` used
the conservative same-tag predicate without live `load_exec_select`. All
four hashes passed with `18,837,787` cycles, but local 2019.2 synthesis
regressed to `WNS=-1.034 ns` with 121 failing endpoints; the worst path became
load-queue valid state into D-cache lookup control. The combination was
removed without remote submission.


## Fast-hit overlap with registered-load guard

This candidate allows EX0 to accept a new uop on a cache-hit completion edge, while suppressing load-candidate selection only when the registered fast lookup response is active. The change preserves the retained source structure and was checked locally with RTL parsing, compact tests, and all four reference hashes. The measured vector is `18,837,787` cycles (`198.293 ms` at 95 MHz); official GitLab 2019.2 timing is authoritative for this candidate.


Official pipeline `11786` / job `12450` improved the routed result to `WNS=-0.426 ns`, `TNS=-69.344 ns`, and 609 failing setup endpoints, versus `-0.718/-253.330 ns` and 1,201 endpoints for the reproduced baseline. The modeled maximum frequency is about 91.31 MHz and the four-test time is about 206.32 ms, so the candidate is retained but does not yet meet 0.2 s. The new worst path is the 24-level frontend direct-B exact-target add/compare cone ending at `slot0_direct_b_exact_q`.
