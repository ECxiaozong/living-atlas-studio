## System boundaries <!-- atlas:key=context -->

### [核心] Service goals <!-- atlas:key=requirements -->

Record callers, expected load, and measurable service objectives. Identify the inputs and outputs the system owns.

## Architecture trade-offs <!-- atlas:key=architecture -->

### [待定] Interfaces and data flow <!-- atlas:key=interface -->

Trace the main path. Identify data ownership, interface contracts, and retry boundaries.

**Evaluation weights** <!-- atlas:key=weights -->

| Criterion | Weight |
| --- | ---: |
| Reliability | 40% |
| Maintainability | 35% |
| Cost | 25% |

## Operations and verification <!-- atlas:key=operations -->

### [风险] Recovery <!-- atlas:key=failure -->

Specify detection signals, degraded behavior, and recovery checks for likely failures.
