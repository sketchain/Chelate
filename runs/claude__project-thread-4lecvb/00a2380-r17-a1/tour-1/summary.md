# claude/project-thread-4lecvb @ 00a2380 (tour-1): passed

https://github.com/sketchain/Chelate/actions/runs/47482870213

test step: `success` · tests: 4 · failed: 0 · screenshots: 308 · logs: 25

## Reported problems (tour, not gating)

- **TourHomeSettings/test1HomeSettings()** (22m)
  - `tour problems are reported, not gating`

## Tour coverage

full-tour pages: 21 · page problems: 1 · controls not tapped on any page of this shard: 12

Page problems:

- TourHomeSettings-test1HomeSettings: server-settings: time budget reached

Not covered (control → pages where it was seen):

- `button||复制` → restore
- `cell|一|一, 一二三的一` → notes-edit, snapshot-create
- `cell|不|不, 不是的不` → notes-edit, snapshot-create
- `cell|他|他, 男他的他` → notes-edit, snapshot-create
- `cell|你|你, 你们的你` → notes-edit, snapshot-create
- `cell|在|在, 现在的在` → notes-edit, snapshot-create
- `cell|好|好, 好友的好` → notes-edit, snapshot-create
- `cell|我|我, 我们的我` → notes-edit, snapshot-create
- `cell|是|是, 还是的是` → notes-edit, snapshot-create
- `cell|这|这, 这个的这` → notes-edit, snapshot-create
- `field||无` → backup-now
- `switch||#3` → restore

## All tests

| suite | test | result | time |
| --- | --- | --- | --- |
| TourGuestSheets | test1() | Passed | 25m |
| TourGuestSheets | test2() | Passed | 12m |
| TourHomeSettings | test1HomeSettings() | Expected Failure | 22m |
| TourHomeSettings | test2DatacenterTasks() | Passed | 4m 13s |

## Log excerpts

```
** TEST SUCCEEDED **
```
