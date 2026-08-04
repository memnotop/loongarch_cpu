# Current optimization status (2026-07-30)

This is the authoritative delivery record. Older round logs remain useful
background evidence, but the retained result and safety fallback below are
the only delivery paths.

## Retained result

- Source: `7818ca9` (`submission/T2026900020012569-cache-xor12-840`), based on
  the board-correct `018824b` source.
- Structure: the CPU remains a generic two-issue compact out-of-order core.
  The direct-mapped D-cache remains 14 index bits and keeps the complete tag.
  A shared `cache_index()` function folds address bit 16 into index bit 12
  only for the 14-bit configuration; lookup, fill, store, invalidate, and
  pending-fill updates all use the same permutation. This separates common
  adjacent regions without adding RAM or changing the response protocol.
- Direct local vector at 84 MHz:
  `[2359385, 3532314, 12606275, 271799]`, total `18769773` cycles.
- Supervisor UART vector:
  `[2359782, 3529749, 12606656, 270777]`, total `18766964` cycles.
- All four direct and supervisor dumps have the established hashes:
  - STREAM: `ca65815abf05a182842c2285b8d099301c60944c6a6e8bd127f8530ea2286f96`
  - MATRIX: `ac7b193ab64018a3e91ff1fb0de5417729abe5a1717b0f5f7deab5c21b81d146`
  - CRYPTONIGHT: `402ba01a2840c91e424cf21c926dc3d20a7a3821c837272a32117c321b3caffd`
  - MIXED: `aa7cdab0faf6eac0a72292c3b6224461f9ed988cd3d8bed478f4928fb66dbe2a`
- GitLab Vivado 2019.2 job `14084` succeeded at 84 MHz. Final timing is
  `WNS=+0.084 ns`, `WHS=+0.048 ns`, with zero failing endpoints. Utilization
  is 27,439 LUTs, 12,336 registers, 20 RAMB36 tiles, and 3 DSPs.
- After the platform's G-command timing change, the same job's current final
  submissions are MATRIX `51478` (43 ms), STREAM `51480` (29 ms),
  CRYPTONIGHT `51476` (151 ms), and MIXED `51479` (4 ms), total 227 ms.

## Safety baseline

The preceding board-correct `018824b` source remains a reproducible fallback.
GitLab job `14017` succeeded at 84 MHz with `WNS=+0.067 ns` and
`WHS=+0.048 ns`; submissions `51131`, `51133`, `51132`, and `51134` all
passed and were previously marked final. Its direct vector was
`[2359385, 3550394, 12606311, 271147]`, total `18787237` cycles.

## Rejected probes

| Probe | Correctness / local result | Final GitLab WNS | Decision |
| --- | --- | ---: | --- |
| D-cache index 15 (`df108db`, job 14073) | hashes pass; direct total `18755181` | `-1.517 ns` | extra BRAM congestion |
| Collision fingerprint 2 bits | correct but Matrix `4591032` cycles | not pushed | false misses, reject |
| ALU queue depth 8 | CryptoNight liveness timeout | not pushed | ROB progress failure |
| ExtRAM read-response chain | exact baseline vector | not pushed | no cycle gain |
| Mul early wake | exactness not completed; simulation cone expanded | not pushed | timing risk |
| Load-chain folded tracker | exact baseline CryptoNight cycles | not pushed | no issue gain |
| One-bit hash to index bit 13 (`7039c01`, job 14079) | direct total `18770009` | `-0.260 ns` | timing fail |
| Two-bit hash `0x2040` (`76f82fb`, job 14085) | direct total `18757500` | `-1.078 ns` | timing fail |
| `0x2040` plus `cache_rob_complete` fanout 20 (`09fc86b`, job 14087) | same logic/cycles | `-0.713 ns` | timing fail |
| 84.2 MHz clock (`9bc4411`, job 14093) | same bit12 vector; UART path passed locally | `-0.600 ns` | frequency probe fail |
| 84.4 MHz clock (`6792bd2`, job 14107) | same bit12 vector; UART path passed locally | `-0.523 ns` | frequency probe fail |

The retained bit-12 permutation is the best candidate that both improves the
cycle sum and closes the real Vivado 2019.2 timing gate. No benchmark-specific
accelerator or protected-flow bypass is included.

## Optimization rounds after the retained image (2026-07-30)

These probes were screened against the retained `417bc02` source.  A probe is
not a delivery until its GitLab 2019.2 route and the official supervisor path
both pass.

| Commit / probe | Local evidence | GitLab / decision |
| --- | --- | --- |
| `976d0f1` cache-region2d | supervisor hashes pass; vector `2359782/3521398/12606749/270777`, about 8.3k cycles better | job `14378`, `WNS=-0.930 ns`; reject timing |
| `5990674` strict age off | direct hashes pass and MATRIX improves 8.3k | unrestricted form fails `tb_cpu_features` RAT recovery; guarded form loses the gain; reject |
| `539e480` ROB32 | direct hashes pass; supervisor `2359782/3498635/12606656/270772`, about 31.1k better | pipeline `13721` pending; the legacy feature test's fixed `[3:0]` ROB index is invalid for this 32-entry probe |
| `47e0582` EX0+memory wake bypass | direct and supervisor hashes pass; supervisor total `18766177`, 787 better | pipeline `13722` pending |
| `3783ec0` ROB32 plus wake bypass | direct hashes pass; supervisor `2359782/3491504/12605946/270774`, total `18728006`, 38958 better | pipeline `13724` pending |
| `376e1a1` independent ALU allocation-pair direct issue | features/system and supervisor hashes pass; supervisor vector `2359782/3520414/12605999/270779`, 9990 better | job `14452`, `WNS=-1.272 ns`; reject timing |
| `63ef61a` direct-pair issue mux priority | same functional vector as pair-only; moves the pair fast path ahead of the wide issue mux | job `14470`, `WNS=-0.771 ns`; reject timing |
| `8f8fef0` idle-EX0 pair issue | direct/supervisor hashes pass; supervisor vector `2359782/3520546/12606656/270779` | job `14477`, `WNS=-0.897 ns`; reject timing |
| `2ef9d80` steady RAT/ROB operands | direct/supervisor hashes pass; same vector; excludes same-cycle wake buses from pair fast path | job `14476`, `WNS=-0.631 ns`; reject timing |
| `264dbea` idle EX0 plus steady operands | direct/supervisor hashes pass; supervisor vector `2359782/3520546/12606656/270779`, total `18757763` | job `14480`, `WNS=+0.082 ns`, `WHS=+0.045 ns`; submissions `52827-52830` passed and final |
| ROB24/ROB28, load queue 8, PHT 7/8 | liveness timeouts or large regressions; no official push | reject |

The cache testbench's full-store warning is present on the retained image as
well and is therefore not used as a candidate discriminator.  The functional
gate for delivery remains the official four-workload hashes plus the GitLab
2019.2 implementation/timing gate.

### Timing outcomes

The completed Vivado jobs later reported: ROB32 job `14445` at `WNS=-1.918 ns`,
wake-bypass job `14446` at `-0.866 ns`, ROB32+wake job `14448` at `-1.554 ns`,
ALU-pair job `14452` at `-1.272 ns`, pair fanout16 job `14463` at `-0.451 ns`,
and pair fanout32 job `14465` at `-1.062 ns`.  Fanout16 improved the route but
did not close setup; fanout32 regressed and was rejected.  The idle and steady
probes also failed timing.  Combining the two changes in `264dbea` closed the
84 MHz route; its supervisor vector `2359782/3520546/12606656/270779` saves
`9201` cycles versus the retained total.  The official G-command timing is
CRYPTONIGHT `151 ms`, MATRIX `43 ms`, MIXED `4 ms`, and STREAM `29 ms`, or
`227 ms` total; every result has `score=1` and is marked final.

## Current gate

`264dbea` / job `14480` is now the current marked-valid delivery. The
`7818ca9` / job `14084` image remains the immediate safety fallback, with
`018824b` / job `14017` and the older 82 MHz board-proven image retained as
additional fallbacks.

## Wait-zero closure probes (2026-07-30)

The wait-zero bus variant was functionally correct locally. Its direct vector
was `[2359385, 3494510, 12583175, 265966]` (total `18703036`) and its
supervisor vector was `[2359782, 3492486, 12583558, 265118]` (total
`18700944`); all established hashes passed. It was therefore explored for a
cycle reduction, but no 84 MHz implementation closed timing:

| Commit / job | Change | Final WNS | Decision |
| --- | --- | ---: | --- |
| `3f2fe59` / 14231 | wait-zero plus bit-12 cache hash | `-0.256 ns` | timing fail |
| `4005dfe` / 14242 | qualify write flag by store drain | `-0.123 ns` | closest, still fail |
| `cfa13fb` / 14248 | hold D-cache RAM address while idle | `-1.184 ns` | placement regression |
| `95ab538` / 14250 | direct ExtRAM write-start invariant | `-0.325 ns` | timing fail |
| `5fd5b9a` / 14251 | three-bit collision fingerprint | `-1.709 ns` | placement regression |
| `214b51e` / 14252 | collision3 plus XDC post-route property | `-1.709 ns` | property did not help |
| `9468e9d` / 14259 | collision3 plus address hold | `-1.123 ns` | placement regression |
| `0f64a94` / 14263 | wait-zero post-route property | `-0.256 ns` | property ineffective |
| `b7bf2b5` / 14265 | Performance_ExplorePostRoutePhysOpt | `-0.256 ns` | protected flow unchanged |
| `7fa2e33` / 14266 | clean post-route strategy | `-0.256 ns` | protected flow unchanged |
| `aec40e0` / 14279 | lookup-index max fanout 16 | `-0.270 ns` | timing fail |
| `732574b` / 14287 | exec1 writeback max fanout 16 | `-0.630 ns` | timing fail |

The GitLab protected hook also rejects changes under `run_vivado/flow`; the
local project-creation strategy experiment was not pushed. Job `14480` is the
current official delivery, while job `14084` remains the safety fallback.
