# PVE 9 数据中心「备份」作业字段规格（Chelate iOS 实现参考）

> 范围：数据中心 → 备份（备份作业）的列表、编辑、详情、立即运行、未覆盖的客户机、调度模拟器。
> 全部来自源码阅读；字段名、API 参数名保持原样。

## 0 来源与版本

| 仓库（GitHub 官方镜像） | commit | 日期 |
|---|---|---|
| proxmox/pve-manager | `ca3bcb0` | 2026-12-17 |
| proxmox/proxmox-widget-toolkit | `f54134c` | 2026-12-29 |
| proxmox/pve-guest-common | `7254614` | 2026-12-23 |
| proxmox/proxmox-i18n（`zh_CN.po`） | `45afb69` | 2026-12-21 |

前端（`www/manager6/`）：`dc/Backup.js`、`dc/BackupJobDetail.js`、`panel/BackupJobPrune.js`、`panel/BackupNotificationOptions.js`、`panel/BackupAdvancedOptions.js`、`form/CalendarEvent.js`、`form/VMSelector.js`、`form/StorageSelector.js`、`window/ScheduleSimulator.js`、`Utils.js`；widget-toolkit `panel/PruneKeepPanel.js`。
后端：`PVE/API2/Backup.pm`、`PVE/API2/VZDump.pm`、`PVE/API2/Cluster/BackupInfo.pm`、`PVE/API2/Cluster/Jobs.pm`、`PVE/VZDump.pm`；pve-guest-common `PVE/VZDump/Common.pm`、`JobBase.pm`。

## 1 接口

| 用途 | 请求 | 权限 |
|---|---|---|
| 列表 | `GET /cluster/backup` | `/` Sys.Audit |
| 单个 | `GET /cluster/backup/{id}`（没有 `next-run`） | `/` Sys.Audit |
| 新建 | `POST /cluster/backup` | `/` Sys.Modify + 见 §4 |
| 修改 | `PUT /cluster/backup/{id}`，支持 `delete` | 同上 |
| 删除 | `DELETE /cluster/backup/{id}` | `/` Sys.Modify |
| 会备份哪些磁盘 | `GET /cluster/backup/{id}/included_volumes` | `/` Sys.Audit；只列有 VM.Audit 的客户机 |
| 没有作业覆盖的客户机 | `GET /cluster/backup-info/not-backed-up` | `/` Sys.Audit；同上 |
| 预览计划 | `GET /cluster/jobs/schedule-analyze?schedule=&iterations=1…100` | 任何用户 |
| 立即运行 | `POST /nodes/{node}/vzdump` | 见 §5 |

- 接口**没有 digest**，两边同时改时后写的生效。
- `PUT` 一个参数都不带会报 `no options specified`，所以没有改动就不发请求。
- 返回里 `prune-backups`、`performance`、`fleecing` 是对象，提交时是属性串（`k=v,k=v`）。旧版 `vzdump.cron` 里的作业由后端把 `starttime`/`dow` 换算成 `schedule`。
- `enabled` 缺省 = 启用。

## 2 列表

列：已启用、节点（空 = 所有）、计划、下次运行（空 `-`；早于现在 = 等待中）、存储、备注、保留（空 = 从存储配置回退）、选择。
选择的显示：`all` 且有 `exclude` → 「{0} 以外的所有」；`all` → 所有；`vmid` 原样；`pool` → 资源池名。
按钮：新增、删除、编辑、作业详情、现在运行、调度模拟器；有未覆盖的客户机时多一个「没有备份作业的客户机」。

## 3 编辑窗

「编辑」时重新 `GET` 一次作业。下表「清空」= 编辑时留空的提交方式（新建时一律省略）。

### 3.1 常规

| 字段 | 参数 | 默认（新建） | 校验 / 说明 | 清空 |
|---|---|---|---|---|
| 节点 | `node` | 所有 | 换节点会取消其他节点上已勾选的客户机，并按节点过滤存储 | `delete=node` |
| 存储 | `storage` | 第一个可用 | 必填；`GET /storage` 里内容含 `backup`、未停用、`nodes` 允许该节点 | – |
| 计划 | `schedule` | 空 | 必填，≤128；可选预设见 §3.6，也可手写；前端不校验，后端按 `pve-calendar-event` 校验 | – |
| 选择模式 | （`selMode`，不提交） | 包括选中的 | 包括选中 / 所有 / 不包括选中 / 基于资源池 | – |
| 要备份的池 | `pool` | – | 仅资源池模式，必填 | – |
| 压缩 | `compress` | `zstd` | `0` 无、`lzo`、`gzip`、`zstd`；PBS 存储固定 zstd 且**不提交** | `delete` |
| 模式 | `mode` | `snapshot` | 快照 / 挂起 / 停止 | – |
| 启用 | `enabled` | 1 | 不勾发 `0` | – |
| 作业评论 | `comment` | 空 | ≤512 | `delete` |
| 客户机列表 | `vmid` | 空 | 包括 / 不包括模式必填（「没有选中虚拟机」）；作业里已不存在的 VMID 也列出来（节点 unknown） | – |

选择模式 → 参数（后端会自己清掉互斥的键）：

| 模式 | WebUI 提交 | 本 App 提交 |
|---|---|---|
| 包括选中 | `vmid=…` | 同 |
| 所有 | `all=1`、`exclude=''` | `all=1`；原来有 `exclude` 时加 `delete=exclude`（效果相同，不留空键） |
| 不包括选中 | `all=1`、`exclude=…` | 同 |
| 资源池 | `pool=…` | 同 |

读入时的判断顺序：有 `exclude` → 不包括；`all` → 所有；`pool` → 资源池；否则包括。

### 3.2 通知

- `notification-mode`：使用全局通知设置 `notification-system`（新建默认）/ 使用 sendmail 发送电子邮件（旧版）`legacy-sendmail`。
- 读入：`auto`/缺省且没有 `mailto`、或 `notification-system` → 全局；其他 → sendmail。接口还允许 `none`，WebUI 会把它显示成 sendmail；本 App 对这种作业多给一个「无」选项，避免误改。
- 仅 sendmail 时可用（否则不提交）：收件人 `mailto`；时间 `mailnotification` = 总是 `always`（默认）/ 仅在失败时 `failure`。

### 3.3 保留（`prune-backups`）

保留所有备份 `keep-all=1`（勾选后其他项禁用）；`keep-last`、`keep-hourly`、`keep-daily`、`keep-weekly`、`keep-monthly`、`keep-yearly`，整数 ≥1。
全空：编辑时 `delete=prune-backups`，提示「没有任何保留选项时，使用存储的配置或节点的 vzdump.conf」。

### 3.4 备注模板

`notes-template`，≤512，新建默认 `{{guestname}}`；换行和反斜杠转义成 `\n`、`\\`；留空 `delete`。变量：cluster、guestname、node、uid、vmid。

### 3.5 高级

| 字段 | 参数 | 默认 | 校验 / 说明 | 清空 |
|---|---|---|---|---|
| 作业 ID | `id` | 自动生成 `backup-` + UUID 前 13 位 | 只在新建时可填；`^[A-Za-z][A-Za-z0-9_-]+$`，≤50 | – |
| 带宽限制 | `bwlimit` | 空（回退） | 界面 MiB/s，接口 KiB/s（向下取整），0 = 不限 | `delete` |
| Zstd 线程 | `zstd` | 空 | ≥0，0 = 一半核心；仅压缩为 zstd 且非 PBS 时可用（否则不提交） | `delete` |
| IO 工作线程 | `performance: max-workers` | 空 | 1–256 | 属性串为空则 `delete=performance` |
| （隐藏） | `performance: pbs-entries-max` | – | 不显示，原样保留 | – |
| Fleecing | `fleecing: enabled` | 0 | 新建时未勾选也提交 `fleecing=enabled=0` | – |
| Fleecing 存储 | `fleecing: storage` | – | 开启后必填，内容含 `images`；关闭后不提交 | – |
| 重复错过 | `repeat-missed` | 0 | 编辑时不勾 = `delete` | `delete` |
| PBS 变更检测模式 | `pbs-change-detection-mode` | 默认 | `data` / `metadata`；接口另有 `legacy` | `delete` |

### 3.6 计划预设（`form/CalendarEvent.js`）

`*/30`、`*/2:00`、`21:00`、`2,22:30`、`mon..fri 00:00`、`mon..fri */1:00`、`mon..fri 7..18:00/15`、`sun 01:00`、`monthly`、`sat *-1..7 15:00`、`yearly`。

## 4 新建 / 修改的额外权限

`root@pam` 不受限，其他用户：

- `/storage/{storage}` 上的 Datastore.Allocate（修改时，原存储和新存储都要）；
- 提交了 `bwlimit`、`ionice`、`performance`：`/` 上的 Sys.Modify；
- 提交了 `fleecing` 且带存储：该存储上的 Datastore.AllocateSpace；
- 提交了 `pool`：`/pool/{pool}` 上的 VM.Backup；
- `tmpdir`、`dumpdir`、`script` 只有 root@pam 能设；带 `dumpdir` 的作业只有 root@pam 能改。

## 5 立即运行

确认框「立即启动选定的备份作业？」。参数 = 列表里的作业去掉 `enabled`、`starttime`、`dow`、`id`、`schedule`、`type`、`node`、`comment`、`next-run`、`repeat-missed`，`all` 固定写 `1`/`0`，对象转回属性串。

- 作业指定了节点：只发给它；不在线就报错。
- 没指定：发给每个在线节点；离线的列为错误。
- 返回 UPID = 已启动；返回 `OK` = 这个节点上没有要备份的客户机。

权限：客户机上的 VM.Backup（`all` 模式会跳过没权限的）、`/storage/{storage}` 上的 Datastore.AllocateSpace；带 `prune-backups` 要 Datastore.Allocate；带 `bwlimit`/`ionice`/`performance` 要 `/` 上的 Sys.Modify；带 Fleecing 存储要它的 Datastore.AllocateSpace。

## 6 作业详情

基本信息（节点、存储、计划、下次运行、选择模式、通知、收件人、压缩、模式、启用、池、备注、保留），加「包含的磁盘」树：客户机 → `键 - 卷名`，是 / 否 + 原因。
原因：`backup=yes`/`enabled` 已启用、`backup=no`/`disabled` 已禁用、`not a volume` 不是卷、`efidisk but no OVMF BIOS` 没有 OVMF BIOS 的 EFI 磁盘。已删除但作业里还留着的客户机类型是 `unknown`。
