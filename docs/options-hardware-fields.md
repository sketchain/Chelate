# PVE 9 选项 / 硬件 / 资源 / 网络 / DNS 面板字段规格（Chelate iOS 实现参考）

> 范围：VM「选项」「硬件」，CT「选项」「资源」「网络」「DNS」。创建向导已覆盖的字段只给差异，正文写「见 create-wizard-fields.md §x」。
> 目标：照着本文就能实现，不需要再翻 ExtJS / Perl 源码。所有字段名、API 参数名保持原样。

---

## 0 来源与版本

| 仓库 | commit | 日期 | 来源 |
|---|---|---|---|
| pve-manager | `e5ac6d6` | 2026-11-26 | github.com/proxmox/pve-manager |
| proxmox-widget-toolkit | `9aa9f1f` | 2026-11-25 | github.com/proxmox/proxmox-widget-toolkit |
| qemu-server | `2f13e34` | 2026-11-25 | github.com/proxmox/qemu-server（镜像） |
| pve-container | `44a1c93` | 2026-11-27 | github.com/proxmox/pve-container（镜像） |
| proxmox-i18n | `74bec9a` | 2026-12-01 | github.com/proxmox/proxmox-i18n（镜像，`zh_CN.po`） |

git.proxmox.com 从沙箱直连 403，全部改用 GitHub 镜像；镜像与官方同步，内容一致。

主要源文件（相对 `pve-manager/www/manager6/`）：

- VM：`qemu/Options.js`、`qemu/HardwareView.js`、`qemu/MemoryEdit.js`、`qemu/ProcessorEdit.js`、`qemu/QemuBiosEdit.js`、`qemu/DisplayEdit.js`、`qemu/MachineEdit.js`、`qemu/ScsiHwEdit.js`、`qemu/HDEdit.js`、`qemu/CDEdit.js`、`qemu/NetworkEdit.js`、`qemu/HDEfi.js`、`qemu/HDTPM.js`、`qemu/USBEdit.js`、`qemu/PCIEdit.js`、`qemu/SerialEdit.js`、`qemu/AudioEdit.js`、`qemu/RNGEdit.js`、`qemu/VirtiofsEdit.js`、`qemu/CIDriveEdit.js`、`qemu/HDMove.js`、`qemu/HDResize.js`、`qemu/BootOrderEdit.js`、`qemu/AgentFeatureSelector.js`、`qemu/SpiceEnhancementSelector.js`、`qemu/Smbios1Edit.js`、`qemu/SevEdit.js`、`qemu/TdxEdit.js`、`qemu/OSTypeEdit.js`、`form/HotplugFeatureSelector.js`、`window/StartupEdit.js`
- CT：`lxc/Options.js`、`lxc/FeaturesEdit.js`、`lxc/EnvEdit.js`、`lxc/Resources.js`、`lxc/ResourceEdit.js`（内存与 CPU 编辑器都在这里）、`lxc/MPEdit.js`、`lxc/MPResize.js`、`lxc/DeviceEdit.js`、`lxc/Network.js`、`lxc/DNS.js`
- 通用：`window/GuestDiskReassign.js`、`grid/PendingObjectGrid.js`、`Utils.js`、`Parser.js`；widget-toolkit `src/grid/ObjectGrid.js`、`src/window/Edit.js`、`src/Utils.js`、`src/Parser.js`
- 后端：qemu-server `src/PVE/API2/Qemu.pm`（update_vm_api、move_disk、resize）、`src/PVE/QemuServer.pm`（vmconfig_hotplug_pending / vmconfig_apply_pending / vmconfig_update_disk / vmconfig_update_net / vmconfig_update_agent）；pve-container `src/PVE/API2/LXC/Config.pm`、`src/PVE/LXC/Config.pm`（update_pct_config、vmconfig_hotplug_pending）、`src/PVE/LXC.pm`（check_ct_modify_config_perm）、`src/PVE/API2/LXC.pm`（move_volume、resize）

zh_CN 标签由 `zh_CN.po` 查得；标 **[fuzzy]** 的条目 PVE 运行时**不会使用**（gettext 忽略 fuzzy），界面实际显示英文原文，本文给出建议译法。

---

## 1 通用机制（所有面板共用）

### 1.1 数据来源：pending 接口

选项 / 硬件 / CT 资源 / CT DNS 四个面板都是 `PVE.grid.PendingObjectGrid`，数据来自：

```
GET /api2/json/nodes/{node}/qemu/{vmid}/pending
GET /api2/json/nodes/{node}/lxc/{vmid}/pending
```

返回数组，每项：

| 字段 | 含义 |
|---|---|
| `key` | 配置键，如 `memory`、`scsi0` |
| `value` | 当前生效值（可能缺省） |
| `pending` | 待生效的新值（可能缺省） |
| `delete` | `1` = 待删除；`2` = 待强制删除（force）；缺省 = 无删除 |

刷新周期：VM 选项 / 硬件 / CT 选项 / DNS 每 **5 s**；CT 资源每 **2 s**（`interval: 2000`）。CT 网络面板**不是** pending 网格（见 §5.7）。

前端把数组转成 `{key: {value, pending, delete}}` 映射后渲染。

### 1.2 行可见性规则（ObjectGrid rows 语义）

每一行在 `rows` 里声明，含 `header`、`defaultValue`、`required`、`visible`、`renderer`、`editor`、`multiKey`、`never_delete` 等。行是否显示：

1. `visible: false` → 永不显示（但仍参与 multiKey 计算），例如 VM 硬件里的 `cores`、`balloon`。
2. 数据里有这个 key（value 或 pending 任一存在）→ 显示。
3. 数据里没有，但行有 `defaultValue` → 显示，值按 defaultValue 渲染（如 `onboot` 未设时显示「否」）。
4. 数据里没有、无 defaultValue、但 `required: true` → 显示（值为空走 renderer）。
5. 以上都不满足 → 不显示（例如 `hookscript` 只在已设置时出现）。

排序：VM 硬件按 `group`（数字）→ `order` → key 字母序；其他面板按 rows 声明顺序。

### 1.3 pending 的显示方式

renderer 先对 current 值渲染，再处理 pending：

- 有 `pending` 且渲染结果与 current 不同 → 当前值下方再起一行，用 `<div style="color:darkorange">` 显示 pending 渲染值。
- `delete` 为真 → 当前值加删除线（`text-decoration: line-through`）。
- multiKey 行（如 VM 内存 = memory/balloon/shares/allow-ksm）：用所有 key 的 current 值渲染一行，再用「current 被 pending 覆盖后」的值渲染一行做比较；**只有 multiKey 里每个 key 都处于 delete 状态**才加删除线。
- 行若没有 current 只有 pending（新增设备）→ 只显示橙色那一行。

iOS 建议：current 正常色，pending 用橙色副标题；delete 用删除线 + 「待删除」标签。

### 1.4 Revert（还原）按钮

- 文案：`Revert` → **还原**。
- 启用条件：选中行的任一 key 有 `pending` 或 `delete`。
- 提交：`PUT /api2/extjs/nodes/{node}/{qemu|lxc}/{vmid}/config`，参数 `revert=<keys>`，keys 为该行 multiKey 列表用逗号拼接（单 key 行就是自己）。例：内存行 → `revert=memory,balloon,shares,allow-ksm`；引导顺序行 → `revert=boot,bootdisk`。
- 不带 digest。成功后刷新网格。

### 1.5 编辑窗（proxmoxWindowEdit）加载与提交

**加载**：窗口打开时 `GET {url}`，url 一般为 `/nodes/{node}/{type}/{vmid}/config`，**不带** `current=1`，所以拿到的是「pending 已叠加」的配置（即用户最后一次提交的值）。响应中的 `digest` 被保存。

**提交**：

- 自动附带 `digest`（并发保护，配置在加载后被改过则后端报 `detected modified configuration - file changed by other user? Try again.`）。
- 方法：
  - 窗口设了 `method` → 用它；
  - 否则设了 `backgroundDelay` → **POST**，参数追加 `background_delay=<秒>`，后端异步：在该秒数内完成则返回 `null`，否则返回 UPID，前端弹任务进度窗；
  - 否则 → **PUT**（同步）。
- 空数组值转为 `''`。
- `delete` 参数：表单字段带 `deleteEmpty`/`deleteDefaultValue` 时，字段为空或等于默认值会被收集进 `delete=a,b,c`，而不是发送空值。
- 提交按钮仅在「表单校验通过且有改动（dirty）」时可用；「重置」按钮恢复加载值。
- 窗口标题：`dialog_title(subject, isCreate, isAdd)` → `新增: X` / `创建: X` / `编辑: X`（po 里没有 "Edit: {0}"，是 `gettext('Edit') + ': ' + subject` 拼接；zh 为「编辑: X」）。
- 「高级」复选框（`Advanced` → **高级**）的勾选状态存在 localStorage `proxmox-advanced-cb`，所有窗口共享。

**iOS 实现约定**：

1. 打开编辑页：`GET config` → 记 digest → 填表。
2. 保存：只发改动字段 + `delete` + `digest`。
3. 若接口返回 UPID（POST 场景），轮询 `GET /nodes/{node}/tasks/{upid}/status` 直到 `stopped`，`exitstatus == "OK"` 视为成功。

### 1.6 后端写入语义：何时立即生效、何时 pending

#### 1.6.1 VM（qemu-server `update_vm_api`）

所有修改**先写入 pending 段**。然后：

- **VM 未运行**：`vmconfig_apply_pending` 立即全部落地，pending 清空。网格不会出现橙色。
- **VM 运行中**：`vmconfig_hotplug_pending` 逐项尝试热应用，失败或不支持的保持 pending，直到下次「关机再开机」（重启 guest 内部 reboot 不算；需要 PVE 层面的 stop/start 或 `reboot` API）。

运行中各键行为（`hotplug` 默认 `network,disk,usb`）：

| 类别 | 键 | 运行中行为 |
|---|---|---|
| fast_plug（总是立即） | `description`、`hookscript`、`lock`、`migrate_downtime`、`migrate_speed`、`name`、`onboot`、`protection`、`shares`、`startup`、`tags`、`vmstatestorage`，以及全部 cloud-init 键（`ciuser`、`cipassword`、`ipconfigN` 等，只写配置，下次生成 ISO） | 立即 |
| `tablet` | | hotplug 含 `usb` 时热插拔，否则 pending |
| `usbN` | | hotplug 含 `usb`，且 machine ≥ 7.1，且 ostype 为 `l26` 或 Windows > 7 → 热插拔；否则 pending |
| `vcpus` | | hotplug 含 `cpu` 时立即 |
| `balloon` | | 只改目标值可以立即（需原来就有 balloon 设备）；从 0 改成非 0 或反之 → pending |
| `memory` | | hotplug 含 `memory` 时立即（只能加不能减），否则 pending |
| `cpuunits`、`cpulimit` | | 立即（cgroup） |
| `agent` | | 只有子项 `fstrim_cloned_disks`、`sync-time-on-resume` 变化可立即；`enabled`、`type`、`freeze-fs` 变化 → pending；原来没有 agent 配置 → pending |
| `netN` | | 见 §3.10.3 |
| 磁盘 `ide/sata/scsi/virtio N` | | 见 §3.10.1 |
| `hotplug` 本身 | | 新旧值任一包含 `cpu` 或 `memory` → pending；否则立即 |
| 其余全部 | `machine`、`bios`、`vga`、`scsihw`、`ostype`、`cpu`、`cores`、`sockets`、`numa`、`affinity`、`efidisk0`、`tpmstate0`、`kvm`、`acpi`、`localtime`、`startdate`、`smbios1`、`boot`、`freeze`、`audio0`、`rng0`、`virtiofsN`、`hostpciN`、`serialN`、`spice_enhancements`、`amd-sev`、`intel-tdx`、`keyboard`、`args` 等 | pending |

运行中**删除**：

- `ide*`、`sata*`、`efidisk0`、`tpmstate0` 不可热拔，保持 pending。
- 删除一个**在用磁盘**键 = 「分离」：卷不删，变成 `unusedN`。
- 删除 `unusedN` 或 `vmstate` = **销毁卷**，`protection=1` 时后端拒绝（`can't remove unused disk ... protection mode enabled`）。
- 删除某设备时，后端会把它从 `boot` 的 `order=` 列表里一并移除。

#### 1.6.2 CT（pve-container `update_pct_config`）

- 只有 `PUT /config`（同步），**没有** POST 异步版本。
- CT 未运行：全部立即落地。
- CT 运行中：
  - FASTPLUG（立即）：`description`、`onboot`、`startup`、`protection`、`hostname`、`hookscript`、`cores`、`tags`、`lock`。
  - 热应用：`cpulimit`、`cpuunits`（cgroup）、`memory`、`swap`（cgroup）、`netN`（`update_net`，可改 bridge/tag/firewall/rate/ip 等；改 `name`/`hwaddr` 也会热重建 veth）、新增 `mpN`（hotplug 挂载）、新增 `devN`。
  - 已存在 `mpN` 的修改：仅 `backup`、`replicate` 变化可立即，其他（路径、选项、ro、size 等）→ pending。
  - 已存在 `devN` 的修改 → pending。
  - 其余（`nameserver`、`searchdomain`、`console`、`tty`、`cmode`、`features`、`entrypoint`、`env`、`rootfs` 的选项改动、`timezone` 等）→ pending。
- 删除：`unusedN` → 销毁卷（受 protection 保护）；`swap`、`cpulimit`、`cpuunits`、`netN` 运行中删除立即生效。
- 不可删除：`memory`、`rootfs`、`ostype`（后端报错）。
- 只读：`unprivileged`、`meta`（以及 `arch`、`ostype` 前端无编辑器）。

### 1.7 权限模型

- 前端用 `Proxmox.UserName === 'root@pam'` 与 `caps.vms['VM.Config.*']` 等判断按钮可用性；caps 来自 `GET /access/permissions?path=/vms/{vmid}`（Chelate 已有权限读取的话复用）。
- 权限路径：`/vms/{vmid}`（存储相关为 `/storage/{storeid}`，映射为 `/mapping/{pci|usb|dir|hwrng}/{id}`，网桥为 `/sdn/zones/{zone}/{bridge}[/{vlan}]`）。

VM 键 → 所需权限（后端 `check_vm_modify_config_perm`）：

| 权限 | 键 |
|---|---|
| `VM.Config.CPU` | `cores`、`cpu`、`cpulimit`、`cpuunits`、`numa`、`sockets`、`vcpus` |
| `VM.Config.Memory` | `memory`、`balloon`、`shares`、`allow-ksm` |
| `VM.Config.HWType` | `acpi`、`hotplug`、`kvm`、`machine`、`scsihw`、`smbios1`、`tablet`、`vga`、`watchdog`、`audio0`、`rng0` |
| `VM.Config.Options` | `agent`、`bios`、`description`、`keyboard`、`localtime`、`name`、`onboot`、`ostype`、`protection`、`startdate`、`startup`、`tags`、`template`、`migrate_*`、`reboot`、`tdf` 等 |
| `VM.Config.Options` **+ `Sys.Modify` on `/`** | `startup` |
| `VM.PowerMgmt` | `freeze` |
| `VM.Config.Disk` | `boot`、`bootdisk`、`vmstatestorage`、所有非 CD 磁盘、`efidisk0`、`tpmstate0`、`unusedN` |
| `VM.Config.CDROM` | `media=cdrom` 的盘；物理光驱 `cdrom` 额外要 `Sys.Console` on `/` |
| `VM.Config.Network` | `netN`（另需网桥 `SDN.Use`） |
| `VM.Config.Cloudinit` | cloud-init 相关键、cloudinit 盘 |
| 仅 `root@pam` | `amd-sev`、`intel-tdx`、`spice_enhancements`、`affinity`、`hookscript`、`args`，以及其他未列出的键 |
| 新建卷 | 额外 `Datastore.AllocateSpace` on `/storage/{storage}` |

设备类特殊规则：

- `serialN`：值为 `socket` 要 `VM.Config.HWType`；真实设备路径（`/dev/ttyS0`）仅 root。
- `usbN`：`host=spice` 要 HWType；`mapping=X` 要 HWType + `Mapping.Use` on `/mapping/usb/X`；`host=vendor:device` 或端口 仅 root。
- `hostpciN`：`mapping=X` 要 HWType + `Mapping.Use` on `/mapping/pci/X`；裸 PCI 地址仅 root；`romfile` 仅 root。
- `rng0`：`source=/dev/hwrng` 要 `Mapping.Use` on `/mapping/hwrng`。
- `virtiofsN`：`VM.Config.Disk` + `Mapping.Use` on `/mapping/dir/{dirid}`。

CT 权限见 §4.0。


---

## 2 VM「选项」面板（qemu/Options.js）

- 数据：`GET /nodes/{node}/qemu/{vmid}/pending`，每 5 s。
- 编辑提交：`/nodes/{node}/qemu/{vmid}/config`，本面板所有编辑窗都**没有** backgroundDelay，因此都是 **PUT**（同步），带 digest。
- 工具栏：编辑（`Edit` → 编辑）、还原（§1.4）。编辑按钮在「选中行有 editor」时可用；双击行也打开编辑。
- 前端在打开面板时按 caps 决定每行是否挂 editor（无权限的行没有编辑器 → 编辑按钮灰）。
- 行顺序即下表顺序。

### 2.0 行总表

| key | header（英文 → zh_CN） | defaultValue | 显示格式 | 编辑器 | 前端权限 | 后端权限 |
|---|---|---|---|---|---|---|
| `name` | Name → 名称 | `required`，值为空时用资源树里的名字 | 原样 | §2.1 | VM.Config.Options | 同 |
| `onboot` | Start at boot → 开机自启动 | `''` | `format_boolean` → 是 / 否 | §2.2 | VM.Config.Options | 同 |
| `startup` | Start/Shutdown order → 启动/关机顺序 | `''` | §2.3 | §2.3 | VM.Config.Options + Sys.Modify（caps.nodes） | VM.Config.Options + Sys.Modify on `/` |
| `ostype` | OS Type → OS 类型 | `'other'` | §2.4 | §2.4 | VM.Config.Options | 同 |
| `boot`（multiKey `boot`,`bootdisk`） | Boot Order → 引导顺序 | `'cdn'` | §2.5 | §2.5 | VM.Config.Disk | 同 |
| `bootdisk` | — | | `visible:false` | | | |
| `tablet` | Use tablet for pointer → 使用平板指针 | `1` | 是 / 否 | 复选框 §2.6 | VM.Config.HWType | 同 |
| `hotplug` | Hotplug → 热插拔 | `'disk,network,usb'` | §2.7 | §2.7 | VM.Config.HWType | 同 |
| `acpi` | ACPI support → ACPI 支持 | `1` | 是 / 否 | 复选框 §2.6 | VM.Config.HWType | 同 |
| `kvm` | KVM hardware virtualization → KVM硬件虚拟化 | `1` | 是 / 否 | 复选框 §2.6 | VM.Config.HWType | 同 |
| `freeze` | Freeze CPU at startup → 启动时冻结 CPU | `0` | 是 / 否 | 复选框 §2.6 | VM.PowerMgmt | 同 |
| `localtime` | Use local time for RTC → 使用本地时间进行 RTC | `'__default__'` | §2.8 | §2.8 | VM.Config.Options | 同 |
| `startdate` | RTC start date → RTC 开始日期 | `'now'` | 原样（无 renderer） | §2.9 | VM.Config.Options | 同 |
| `smbios1` | SMBIOS settings (type1) → SMBIOS 设置 (类型 1) | 无 → 仅设置后显示 | `htmlEncode` 原样字符串 | §2.10 | VM.Config.HWType | 同 |
| `agent` | `'QEMU Guest Agent'`（**硬编码英文**，未走 gettext） | `''` | §2.11 | §2.11 | VM.Config.Options | 同 |
| `protection` | Protection → 保护 | `0` | 是 / 否 | 复选框 §2.6 | VM.Config.Options | 同 |
| `spice_enhancements` | Spice Enhancements → Spice 增强 | `''` | §2.12 | §2.12 | VM.Config.Options | **仅 root@pam** |
| `vmstatestorage` | VM State storage → VM 状态存储 | `''` | `value \|\| '自动'` | §2.13 | VM.Config.Options（前端） | **VM.Config.Disk** |
| `amd-sev` | AMD SEV（未翻译，原文即可） | `''` | §2.14 | §2.14 | VM.Config.HWType | **仅 root@pam** |
| `intel-tdx` | Intel TDX | `''` | §2.15 | §2.15 | VM.Config.HWType | **仅 root@pam** |
| `hookscript` | Hookscript → 钩子脚本 | 无 → 仅设置后显示 | 原样（volid，如 `local:snippets/hook.pl`） | **无编辑器，只读** | — | 仅 root@pam |

> PVE 9 选项面板里**没有** `keyboard`（`KeyboardEdit.js` 仍在代码库，但 rows 里已不引用）、`description`（在「摘要」页编辑）、`tags`（标题栏编辑）。

### 2.1 name（名称）

- 编辑器：单个 textfield，`vtype: 'DnsName'`，`allowBlank: true`，`deleteEmpty`。
  - DnsName 正则见 create-wizard-fields.md §1.4。
- 提交：`PUT config` `name=<值>`；清空 → `delete=name`（前端 required 行回退显示资源树里的名字）。
- 运行中：fast_plug，立即生效。
- 窗口标题：编辑: 名称。

### 2.2 onboot（开机自启动）

- 编辑器：复选框，`uncheckedValue: 0`，`defaultValue: 0`，`deleteDefaultValue: true`。
- 提交：勾选 → `onboot=1`；不勾 → **`delete=onboot`**（不是 `onboot=0`）。
- 运行中立即生效。
- 窗口标题：编辑: 开机自启动；复选框标签同 header。

### 2.3 startup（启动/关机顺序）

显示 `render_kvm_startup`：

- 解析 `order=N,up=N,down=N`；
- 输出：没有 order → `order=any`，否则 `order=N`；有 up 追加 `,up=N`；有 down 追加 `,down=N`。
- 例：`order=2,up=30` → 「order=2,up=30」；未设置 → 「order=any」（按 defaultValue `''` 渲染）。

编辑器 `PVE.qemu.StartupEdit`（文件 `window/StartupEdit.js`，CT 共用，仅 onlineHelp 不同）：

| 字段 | 标签（zh） | 类型 | emptyText | 校验 |
|---|---|---|---|---|
| `order` | Start/Shutdown order → 启动/关机顺序 | textfield | `any` | 前端无；后端要求非负整数 |
| `up` | Startup delay → 启动延时 | textfield | `default`（→ 默认） | 前端无；后端整数（秒） |
| `down` | Shutdown timeout → 关机超时 | textfield | `default`（→ 默认） | 前端无；后端整数（秒） |

- 提交：`PVE.Parser.printStartup` 拼成 `order=2,up=30,down=60`（空项跳过）；三项全空 → `delete=startup`。
- 前端不校验数字，非数字会被后端以 `value does not match the regex pattern` 拒绝；iOS 建议用数字键盘 + `UInt` 校验。
- 权限：后端要求 `VM.Config.Options` 且对 `/` 有 `Sys.Modify`。前端在 `caps.vms['VM.Config.Options']` 与 `caps.nodes['Sys.Modify']`（节点级汇总权限）都满足时才挂编辑器；两者路径不完全相同（只在某节点有 Sys.Modify 而 `/` 上没有时，前端可编辑但后端 403）。
- 运行中立即生效。

### 2.4 ostype（OS 类型）

- 显示 `render_kvm_ostype`：查 OS 类型表，输出 `{base} {desc}`，如「Linux 6.x - 2.6 Kernel」「Microsoft Windows 11/2022/2025」。完整枚举表见 create-wizard-fields.md §3.2。
- 编辑器 `PVE.qemu.OSTypeEdit` = 向导的 OS 面板简化版：
  - `osbase` 下拉（Linux / Microsoft Windows / Solaris Kernel / Other），**不提交**，只用于过滤；
  - `ostype` 下拉，按 osbase + 当前 VM 架构（`arch`，aarch64 只列 `l26`/`other`）过滤。
- 提交：`ostype=<值>`。
- 运行中：pending（影响 usb 最大数量、machine 隐式版本等，见 §3.1）。

### 2.5 boot（引导顺序）

**显示**（multiKey `boot`,`bootdisk`）：

- 新格式 `order=scsi0;ide2;net0` → 「scsi0, ide2, net0」（分号换成「, 」）。
- 值为空串（`boot=`，即编辑器里一个都没启用时提交的值）→ 「(没有选中启动设备)」（po: `(No boot device selected)`）。
- 旧格式（字母串，如 `cdn`、`dcn`）：逐字母翻译后用 `, ` 连接：
  - `c` → `bootdisk` 值存在时显示该值，否则「首个磁盘」（`first disk`）
  - `n` → 「任意网络」（`any net`）
  - `a` → 「软盘」（`Floppy`）
  - `d` → 「任意 CD-驱动器」（`any CD-ROM`）
- 未设置（默认 `cdn`）→ 「首个磁盘, 任意 CD-驱动器, 任意网络」……注意顺序按字母串顺序，`cdn` 即 c→d→n。

**编辑器** `PVE.qemu.BootOrderEdit`（窗口宽 640）：

- 一个可拖拽排序的表格，列：拖拽柄 / `#` / 已启用（复选框） / 设备 / 描述。
- 设备候选（从 GET config 得到的完整配置中枚举）：
  - 磁盘：key 匹配 `^(ide|sata|virtio|scsi)\d+$`，排除 cloudinit 盘（值匹配 `vm-\d+-cloudinit`）；
  - 网卡：`net\d+`；
  - PCI 直通：`hostpci\d+`；
  - USB：`usb\d+`，排除 `spice` 的。
  - 描述列显示该 key 的配置值原文。
- 排列：先按当前 `order` 里的顺序（已启用），再把其余（未启用）按 key 字母序放后面。旧字母格式先转换：`c` → bootdisk 或第一个磁盘，`d` → 所有 CD，`n` → 所有网卡。
- 提示文字：「拖放以重新排序」（`Drag and drop to reorder`）。
- 警告：
  - 没有任何启用项 → 「警告：没有选择设备，虚拟机可能无法启动！」
  - `bios=ovmf` 且无 `rng0` 且启用项里有 `netN` → `For PXE boot with OVMF, you must add a VirtIO RNG device!`（**po 无译文**，建议：「OVMF 下使用 PXE 引导时，必须添加 VirtIO RNG 设备！」）
- 提交：`boot=order=<启用项按顺序用 ; 连接>`。全部未启用时 order 为空串，`printPropertyString` 会跳过空值，实际提交 **`boot=`（空串）**，不发 delete（源码注释：允许空值，所以不用 delete）。
- 后端：设置 `boot` 时会自动给 `bootdisk` 加 pending 删除；删除某设备时自动从 order 里剔除。
- 运行中：pending（下次启动生效）。
- 权限：VM.Config.Disk。

iOS 实现：`List` + `.onMove` + 每行 `Toggle`，顶部警告横幅。

### 2.6 布尔选项（tablet / acpi / kvm / freeze / protection）

统一模式：复选框 `uncheckedValue: 0`、`defaultValue: <见下>`、`deleteDefaultValue: true`。

| key | defaultValue | 等于默认时提交 | 非默认时提交 | 运行中 |
|---|---|---|---|---|
| `tablet` | 1 | `delete=tablet` | `tablet=0` | hotplug 含 usb → 立即；否则 pending |
| `acpi` | 1 | `delete=acpi` | `acpi=0` | pending |
| `kvm` | 1 | `delete=kvm` | `kvm=0` | pending |
| `freeze` | 0 | `delete=freeze` | `freeze=1` | pending（只影响下次启动） |
| `protection` | 0 | `delete=protection` | `protection=1` | 立即 |

- 显示：`format_boolean` → 是 / 否。
- `protection=1` 后：不能删除 VM、不能删除 `unusedN` / 磁盘卷、不能「删除源」式移动（后端拒绝），iOS 需在对应按钮处给提示。
- `freeze` 权限是 `VM.PowerMgmt`，不是 Options。

### 2.7 hotplug（热插拔）

显示 `render_hotplug_features`：

- `''` 或 `'0'` → 「已禁用」（`Disabled`）
- `'1'` → 等价 `disk,network,usb`
- 其他：按逗号拆分，逐项映射后用 `, ` 连接：`disk` → 磁盘、`network` → 网络、`usb` → USB、`memory` → 内存、`cpu` → CPU；未知项原样。
- 未设置 → 按默认 `disk,network,usb` → 「磁盘, 网络, USB」。

编辑器 `PVE.form.HotplugFeatureSelector`：5 个复选框（磁盘 / 网络 / USB / 内存 / CPU），新建时默认勾前三项；加载时按值勾选。

- 提交：勾选项用逗号连接 → `hotplug=disk,network,usb,memory`；一个都不勾 → `hotplug=0`。
- 注意：后端 hotplug 枚举还有 `cloudinit`，前端选择器不认识，保存后会丢失（§10）。
- 勾选「内存」要求 VM 开启 NUMA（`numa=1`），否则启动失败——前端不提示，iOS 可加提示：「启用内存热插拔需要在处理器中启用 NUMA」。
- 运行中：新旧值含 cpu 或 memory → pending；否则立即。
- 权限：VM.Config.HWType。

### 2.8 localtime（使用本地时间进行 RTC）

- 显示：`__default__`（未设置）→ 「默认 (为 Windows 启用)」（`Default (Enabled for Windows)`）；`1` → 是；`0` → 否。
- 编辑器：`proxmoxKVComboBox`，选项 `__default__` = 默认 (为 Windows 启用) / `1` = 是 / `0` = 否；`deleteEmpty: true`。
- 提交：选默认 → `delete=localtime`；否则 `localtime=1|0`。
- 运行中：pending。

### 2.9 startdate（RTC 开始日期）

- 编辑器：`proxmoxtextfield`，`deleteEmpty: true`，emptyText `now`，`vtype: 'QemuStartDate'`。
- 正则：`^(now|\d{4}-\d{1,2}-\d{1,2}(T\d{1,2}:\d{1,2}:\d{1,2})?)$`
- 错误文案：`Format: "now" or "2006-06-17T16:01:21" or "2006-06-17"`（po 有译文：「格式："now"或"2006-06-17T16:01:21"或"2006-06-17"」）。
- 提交：空 → `delete=startdate`；否则 `startdate=<值>`。
- 运行中：pending。

### 2.10 smbios1（SMBIOS 设置 (类型 1)）

- 显示：原始字符串（含 base64 编码值，可读性差）。iOS 建议解码后显示（见下）。
- 编辑器 `PVE.qemu.Smbios1Edit`：

| 字段 | zh | 校验 |
|---|---|---|
| `uuid` | UUID | `^[a-fA-F0-9]{8}(?:-[a-fA-F0-9]{4}){3}-[a-fA-F0-9]{12}$`，错误「格式无效」类提示 |
| `manufacturer` | 生产厂商 | 任意 |
| `product` | 产品 | 任意 |
| `version` | 版本 | 任意 |
| `serial` | 序列号 | 任意 |
| `sku` | SKU | 任意 |
| `family` | 系列 | 任意 |

- 提交 `PVE.Parser.printQemuSmbios1`：除 `uuid` 外的每个非空值做 **base64 编码**；只要有任何值被编码就追加 `,base64=1`；空值跳过。例：`smbios1=uuid=xxxx,manufacturer=UVZNVQ==,base64=1`。
- 解析：`base64=1` 时对除 uuid 外的字段 base64 解码；否则原样。
- 运行中：pending。

### 2.11 agent（QEMU Guest Agent）

**显示** `render_qga_features`：

- 未设置 → 「默认 (已禁用)」
- `enabled=0`（或值 `0`）→ 「已禁用」
- 否则：「已启用」，后面对每个其他键追加 `, <key>: <已启用|已禁用>`；`type` 显示为 `ISA` / `VirtIO`；`freeze-fs` 为真时省略（是默认值）。
  - 例：`1,fstrim_cloned_disks=1,type=isa` → 「已启用, fstrim_cloned_disks: 已启用, type: ISA」。

**编辑器** `PVE.form.AgentFeatureSelector`（窗口 subject 为硬编码 `Qemu Agent`，标题「编辑: Qemu Agent」）：

| 字段 | zh 标签 | 默认 | 约束 |
|---|---|---|---|
| `enabled` | 使用 QEMU Guest Agent | 未勾 | uncheckedValue 0 |
| `fstrim_cloned_disks` | 在磁盘移动或虚拟机迁移后运行 guest-trim | 未勾 | enabled 未勾时禁用 |
| `freeze-fs` | 在某些操作期间冻结/解冻虚拟机文件系统以保证一致性 | **勾** | uncheckedValue `'0'`；enabled 未勾时禁用 |
| `sync-time-on-resume` | `Synchronize guest clock after resume, snapshot, rollback or migration`（**po 无译文**，建议「恢复、快照、回滚或迁移后同步客户机时钟」） | 未勾 | enabled 未勾时禁用 |
| `type`（高级） | 类型 | `__default__` = Default (VirtIO) | 选项 `__default__` / `virtio` / `isa` |

- 提示：
  - enabled 勾选时显示「确保在虚拟机中安装了 QEMU Guest Agent」类提示；
  - freeze-fs 取消勾选时显示「已禁用客户机文件系统的冻结/解冻。…」说明（备份一致性下降）。
- 提交 `onGetValues`：
  - `freeze-fs` 为真（默认）→ 不写；
  - `sync-time-on-resume` 为假（默认）→ 不写；
  - `type=__default__` → 不写；
  - `printPropertyString(values, 'enabled')`，默认键 `enabled` 放最前且只写值。
  - 例：`agent=1,fstrim_cloned_disks=1,freeze-fs=0,type=isa`；只启用 → `agent=1`；不勾 enabled → `agent=0`。
- 兼容：加载时把旧键 `freeze-fs-on-backup` 映射成 `freeze-fs`；后端也接受别名 `freeze-fs-on-backup`、`guest-fsfreeze`。
- 运行中：只有 `fstrim_cloned_disks`、`sync-time-on-resume` 变化立即生效；改 `enabled` / `type` / `freeze-fs` → pending；原本无 agent 配置 → pending。
- 权限：VM.Config.Options。

### 2.12 spice_enhancements（Spice 增强）

- 显示 `render_spice_enhancements`：空 → 「无」；否则每项一段，用 `, ` 连接：`foldersharing=1` → `Folder Sharing: 已启用`；`videostreaming=all|filter` → `Video Streaming: all|filter`（标签硬编码英文，po 中有「文件夹共享」「视频流」译文可用）。
- 编辑器 `PVE.form.SpiceEnhancementSelector`：
  - `foldersharing` 复选框（标签 `Folder Sharing`）
  - `videostreaming` 下拉：`off` / `all` / `filter`，默认 off
  - 当前 `vga` 不匹配 `^qxl\d?` 时显示提示：「要使用这些功能，请在虚拟机的硬件设置中将显示设置为SPICE。」
  - foldersharing 勾选时提示需要 guest 内安装 SPICE WebDAV daemon。
- 提交：两项都是默认 → `delete=spice_enhancements`；否则 `spice_enhancements=foldersharing=1,videostreaming=all`（off 不写）。
- 运行中：pending。
- 权限：前端按 VM.Config.Options 给编辑器，但**后端只允许 root@pam**（§10）。

### 2.13 vmstatestorage（VM 状态存储）

- 显示：值为空 → 「自动」（`Automatic`），否则存储 ID。
- 编辑器：`pveStorageSelector`，`storageContent: 'vm-state'`。实际请求 `GET /nodes/{node}/storage?format=1&content=images`（`vm-state` 是 PVE 9 新增的细分内容类型，`genericContentType` 把它映射回 `images`），再在前端过滤：存储的 `content` 列表里含 `vm-state` 或 `images` 才保留。`autoSelect: false`，`allowBlank: true`，`deleteEmpty: true`，emptyText「自动（虚拟机使用的存储或 “本地”）」。
- 提交：空 → `delete=vmstatestorage`；否则 `vmstatestorage=<storage>`。
- 运行中：立即。
- 权限：前端 Options，后端 **VM.Config.Disk**。

### 2.14 amd-sev（AMD SEV）

- 显示：未设置 → 「默认 (已禁用)」；`type=std` → `AMD SEV (<原值>)`；`es` → `AMD SEV-ES (<原值>)`；`snp` → `AMD SEV-SNP (<原值>)`。
- 编辑器 `PVE.qemu.SevEdit`：

| 字段 | zh | 说明 |
|---|---|---|
| `type` | AMD SEV Type → AMD SEV 类型 | `__default__` = 默认 (已禁用) / `std` / `es` / `snp` |
| `debug`（高级） | 允许调试 | 默认未勾 |
| `key-sharing`（高级） | 允许密钥共享 | 加载时默认勾（无 `no-key-sharing`）；type=snp 时隐藏 |
| `smt`（高级） | 允许 SMT | 仅 snp 显示；默认勾 |
| `kernel-hashes`（高级） | 启用内核哈希 | 默认未勾 |

- 提交（字段语义与 API 反向）：
  - debug 未勾 → `no-debug=1`
  - type=snp 且 smt 未勾 → `allow-smt=0`
  - type≠snp 且 key-sharing 未勾 → `no-key-sharing=1`
  - kernel-hashes 勾 → `kernel-hashes=1`
  - 结果 `amd-sev=type=snp,no-debug=1,...`；type 为默认 → `delete=amd-sev`
- 警告：SNP 不能与 EFI pflash（efidisk）同时用、需宿主内核 ≥ 6.11 等提示文本。
- 运行中 pending；**仅 root@pam** 可写。

### 2.15 intel-tdx（Intel TDX）

- 显示：未设置 → 「默认 (已禁用)」；`type=tdx` → `Intel (<原值>)`。
- 编辑器 `PVE.qemu.TdxEdit`：

| 字段 | 默认 | 约束 |
|---|---|---|
| `type` | `__default__` | `__default__` / `tdx` |
| `attestation`（高级） | 勾（1） | uncheckedValue 0 |
| `vsock-cid`（高级） | 2 | ≥ 2；attestation 未勾时禁用 |
| `vsock-port`（高级） | 4050 | ≥ 0；attestation 未勾时禁用 |

- 提交：`intel-tdx=type=tdx[,attestation=0][,vsock-cid=N][,vsock-port=N]`（等于默认的不写）；默认类型 → `delete=intel-tdx`。
- 提示：需宿主内核 ≥ 6.16。
- 运行中 pending；**仅 root@pam**。

### 2.16 hookscript（钩子脚本）

只读展示。只有设置了才出现。修改需 root@pam 用 CLI / API（`hookscript=<storage>:snippets/<file>`）。


---

## 3 VM「硬件」面板（qemu/HardwareView.js）

- 数据：`GET /nodes/{node}/qemu/{vmid}/pending`，每 5 s。
- 编辑 URL：`/nodes/{node}/qemu/{vmid}/config`。
- 运行状态 `isRunning` 取自资源树节点 `data.running`（iOS 用 `GET /nodes/{node}/qemu/{vmid}/status/current` 的 `status == "running"`）。
- 架构 `arch`：`config.arch` 缺省时取节点架构（`getGuestArchitecture`），x86_64 / aarch64；传给所有编辑器用于过滤选项。

### 3.0 行总表

排序：按 group → order → key。

| group | key | header（zh） | defaultValue | 显示 | 编辑器 | never_delete | 前端编辑权限 |
|---|---|---|---|---|---|---|---|
| 0 | `arch` | vCPU Architecture → 「架构」**[fuzzy]**，建议「vCPU 架构」 | 无（仅设置时显示） | `''`/`x86_64` → x86 (64-bit)；`aarch64` → ARM (64-bit)；其他 → 未知 | 无 | 是 | — |
| 2 | `memory`（multiKey `memory`,`balloon`,`shares`,`allow-ksm`） | Memory → 内存 | `'512'` | §3.1.1 | §3.2 | 是 | VM.Config.Memory |
| 3 | `sockets`（multiKey `sockets`,`cpu`,`cores`,`numa`,`vcpus`,`cpulimit`,`cpuunits`,`affinity`） | Processors → 处理器 | `'1'` | §3.1.2 | §3.3 | 是 | VM.Config.CPU 或 VM.Config.HWType |
| 4 | `bios` | BIOS | `''` | §3.1.3 | §3.4 | 是 | VM.Config.Options |
| 5 | `vga` | Display → 显示 | `''` | §3.1.4 | §3.5 | 是 | VM.Config.HWType |
| 6 | `machine` | Machine → 机型 | `''` | §3.1.5 | §3.6 | 是 | VM.Config.HWType |
| 7 | `scsihw` | SCSI Controller → SCSI 控制器 | `''` | §3.1.6 | §3.7 | 是 | VM.Config.Options（前端）/ HWType（后端） |
| 10 | `ide0-3`、`sata0-5`、`virtio0-15`、`scsi0-30` | 硬盘 (key) / CD/DVD 驱动器 (key) / CloudInit 设备 (key) | 无 | 原始配置串（htmlEncode） | 硬盘 §3.8 / CD §3.9 / cloudinit 不可编辑 | 否 | Disk / CDROM |
| 15 | `net0-31` | Network Device → 网络设备 (netN) | 无 | 原始配置串 | §3.10 | 无 Network 权限时是 | VM.Config.Network |
| 20 | `efidisk0` | EFI Disk → EFI 磁盘 | 无 | 原始串 | **无**（`editor: null`） | 无 Disk 权限时是 | — |
| 22 | `tpmstate0` | TPM State → TPM 状态 | 无 | 原始串 | **无** | 无 Disk 权限时是 | — |
| 25 | `usb0-13` | USB Device → USB 设备 (usbN) | 无 | 原始串 | §3.13 | 无 Sys.Console 且无 Mapping.Use 时是 | Sys.Console（节点）或 Mapping.Use |
| 30 | `hostpci0-15` | PCI Device → PCI 设备 (hostpciN) | 无 | 原始串 | §3.14（只列字段） | 同 USB | 同 USB |
| 35 | `serial0-3` | Serial Port → 串行端口 (serialN) | 无 | 原始串 | **无**（只能新增/删除） | 无 Sys.Console 时是 | — |
| 40 | `audio0` | Audio Device → 音频设备 | 无 | 原始串 | §3.15 | 无 HWType 时是 | VM.Config.HWType |
| 45 | `rng0` | VirtIO RNG | 无 | 原始串 | §3.16 | 无 HWType 且无 Mapping.Use 时是 | HWType 或 Mapping.Use |
| 50 | `virtiofs0-9` | Virtiofs (virtiofsN) | 无 | 原始串 | §3.17 | 否 | （前端不检查） |
| 99 | `unused0-255` | Unused Disk → 未使用的磁盘 N | 无 | 原始串（volid） | 附加 §3.8.3 | 否 | VM.Config.Disk |
| 100 | `vmstate` | Hibernation VM State → 休眠虚拟机状态 | 无 | 原始串 | 无 | 否 | — |

隐藏行（`visible:false`，只参与 multiKey）：`cores`、`cpu`、`numa`、`allow-ksm`、`balloon`、`hotplug`、`vcpus`、`cpuunits`、`cpulimit`、`shares`、`ostype`、`meta`、`affinity`。

磁盘行 header 判定（对 pending 叠加后的值）：值匹配 `media=cdrom` → 「CD/DVD 驱动器 (key)」；值匹配 `vm-.*-cloudinit` → 「CloudInit 设备 (key)」；否则「硬盘 (key)」。

### 3.1 显示规则

#### 3.1.1 内存

```
max     = memory ?? 512                 // MiB
balloon = balloon（可能未定义）
res = format_size(max * 1024 * 1024)    // 例 "2.00 GiB"
if balloon > 0:  res = format_size(balloon MiB) + "/" + res
                 if shares: res += " [shares=" + shares + "]"
elif balloon == 0: res += " [balloon=0]"
if allow-ksm 有定义: res += " [allow-ksm=" + allow-ksm + "]"
```

`format_size`：二进制单位（B/KiB/MiB/GiB/TiB/PiB），保留 2 位小数，字节数时 0 位小数。例：`memory=4096,balloon=2048` → 「2.00 GiB/4.00 GiB」。

#### 3.1.2 处理器

```
res = "{sockets*cores} ({sockets} sockets, {cores} cores)"   // sockets、cores 缺省为 1；格式串未 gettext，英文
依次追加（有值才加）：" [" + cpu + "]"、" [numa=N]"、" [vcpus=N]"、" [cpulimit=N]"、" [cpuunits=N]"、" [cpuaffinity=X]"
```

例：`sockets=1,cores=4,cpu=host` → 「4 (1 sockets, 4 cores) [host]」。`cpu` 原样显示（可能是 `x86-64-v2-AES,flags=+aes` 这种 property string）。

iOS 建议本地化为「4 (1 插槽, 4 核心)」。

#### 3.1.3 BIOS（`render_qemu_bios`）

- 空 → 「默认 (SeaBIOS)」；aarch64 本应为「默认 (OVMF (UEFI))」，但 HardwareView 直接把 renderer 挂在列上，第二个参数传进去的是 metaData 对象而不是 arch，所以**按代码推断 aarch64 VM 也显示「默认 (SeaBIOS)」**（§10）。iOS 应按 arch 正确显示。
- `seabios` → SeaBIOS；`ovmf` → OVMF (UEFI)；其他原样。

#### 3.1.4 显示（`render_kvm_vga_driver`）

- 空 → 「默认」。
- 否则解析 `type`（默认键）：`{驱动名} ({原值})`，如 `qxl,memory=32` → 「SPICE (qxl,memory=32)」。
- 驱动名表 `kvm_vga_drivers`：`std` 标准 VGA、`vmware` VMware 兼容、`qxl` SPICE、`qxl2` SPICE dual monitor、`qxl3` SPICE three monitors、`qxl4` SPICE four monitors、`serial0-3` 串行终端 N、`virtio` VirtIO-GPU、`virtio-gl` VirGL GPU、`none` 无。未识别的 type 原样输出整串。完整选项与默认显存见 create-wizard-fields.md §3.3。

#### 3.1.5 机型

1. ostype 是 Windows（`win*`）且 machine 的 type 为空、`pc` 或 `q35` → 显示**隐式版本**：
   - 版本号：`meta` 的 `creation-qemu`（如 `9.2.0`）主次版本 ≥ 9.1 时用它，否则固定 `5.1`。
   - 前缀：type=q35 → `pc-q35`；否则 x86 → `pc-i440fx`，aarch64 → `virt`。
   - 输出 `pc-i440fx-9.2 (implicit)`（`(implicit)` **po 无译文**，建议「（隐式）」），machine 有 `viommu` 再追加 `, viommu=intel`。
2. 否则 `render_qemu_machine`：空 → 「默认 (i440fx)」（aarch64 → 「默认 (virt)」）；其他原样（如 `q35`、`pc-q35-8.1,viommu=virtio`）。

#### 3.1.6 SCSI 控制器（`render_scsihw`）

空 / `__default__` → 「默认 (LSI 53C895A)」；`lsi` LSI 53C895A；`lsi53c810` LSI 53C810；`megasas` MegaRAID SAS 8708EM2；`virtio-scsi-pci` VirtIO SCSI；`virtio-scsi-single` VirtIO SCSI single；`pvscsi` VMware PVSCSI；其他原样。

### 3.2 内存编辑器（qemu/MemoryEdit.js）

字段规则与向导一致，见 create-wizard-fields.md §3.6。编辑场景差异：

- 加载：
  - `memory` = `data.memory` 或 `'512'`；
  - `ballooning` 复选框 = `balloon === 0` ? 不勾 : 勾；
  - `balloon`（最小内存）= `balloon > 0` ? balloon : memory；
  - `allow-ksm` 缺省为勾（true）。
- 字段：`memory` 最小 1、步长 32（MiB）；`balloon` 最小 1、最大 = 当前 memory；`shares` 0–50000，emptyText「默认 (1000)」；`allow-ksm` 复选框（uncheckedValue `'0'`，defaultValue `'1'`，deleteDefaultValue）。
- 提交（PUT）：
  - 总是 `memory=N`；
  - `allow-ksm`：勾 → `delete=allow-ksm`；不勾 → `allow-ksm=0`；
  - 不勾 ballooning → `balloon=0`，并 `delete=shares`；
  - 勾 ballooning 且 `balloon == memory` → `delete=balloon,shares`；
  - 勾 ballooning 且 `balloon < memory` → `balloon=N`；shares 有值 → `shares=N`，否则 `delete=shares`。
- 运行中：
  - memory：hotplug 含 `memory` 时尝试热调整（以 DIMM 为单位增减），失败或未开内存热插拔 → pending；
  - balloon 目标值变化立即（ballooning 原本开启时）；开关 ballooning → pending；
  - shares 立即；allow-ksm pending。
- 窗口标题：编辑: 内存。

### 3.3 处理器编辑器（qemu/ProcessorEdit.js）

字段同向导 CPU 页，见 create-wizard-fields.md §3.5（含 cpu 字符串 printQemuCpu、cpuunits 区间、flags、affinity）。窗口宽 700。

编辑场景差异：

- `cgroupMode` 取自 `GET /cluster/resources` 里该节点的 `cgroup-mode`（1 或 2），决定 cpuunits 默认值与范围：v2 默认 100、范围 1–10000；v1 默认 1024、范围 2–262144（详见向导 §3.5）。
- 加载 `cpu`：
  - x86 且 config 无 `cpu` → 下拉**显示 `kvm64`**（后端真实默认，向导新建时默认是 x86-64-v2-AES，两者不同）；
  - 值等于 `x86-64-v2-AES` → 下拉显示为空（等于前端默认）；
  - `custom-xxx` 模型：若用户没有 `Sys.Audit`（节点）或 `Mapping.Use`/`Mapping.Modify`，显示警告「警告：您无权配置自定义 CPU 类型…」；列表里没有该模型时手动插入一项。
- KVM 开关：`setKvm(data.kvm ?? 1)` 影响 flags 接口 `accel` 参数（`kvm` / `tcg`）。
- 提交：
  - `cpulimit` 为 `0`、`cpuunits` 等于 cgroup 默认值 → 进 `delete`；
  - cputype 为空：x86 → 发 `cpu=x86-64-v2-AES`（**注意：不是 delete**）；aarch64 → `delete=cpu`；
  - `vcpus`：deleteEmpty，最大 = sockets × cores；
  - `affinity`：仅 root@pam 可见，deleteEmpty；
  - `numa`：uncheckedValue 0；
  - `cores` 1–256，`sockets` ≥ 1（前端无上限）；`cpulimit` 0–128（API 上限）。
- 运行中：`vcpus` 在 hotplug 含 cpu 时立即；`cpulimit`、`cpuunits` 立即；其余（cores/sockets/cpu/numa/affinity）pending。
- 权限：CPU 键需要 VM.Config.CPU；前端 editor 在有 CPU **或** HWType 任一时就可打开，但只有 HWType 没有 CPU 的用户保存会 403。

### 3.4 BIOS 编辑器（qemu/QemuBiosEdit.js，`PVE.qemu.BiosEdit`）

- 单个下拉 `QemuBiosSelector`（按 arch 过滤：x86 → `__default__` 默认 (SeaBIOS) / `seabios` / `ovmf`；aarch64 只有 OVMF）。
- 选 `ovmf` 且无 `efidisk0` 时显示提示：「您需要添加一个 EFI 磁盘来存储EFI设置。…」，iOS 可附「添加 EFI 磁盘」快捷入口。
- 提交：`__default__` → `delete=bios`；否则 `bios=seabios|ovmf`。
- 运行中：pending。权限 VM.Config.Options。

### 3.5 显示编辑器（qemu/DisplayEdit.js）

| 字段 | zh | 规则 |
|---|---|---|
| `type`（默认键） | Graphic card → 图形卡 | kvm_vga_drivers 下拉，`deleteEmpty: false` |
| `memory` | 内存 (MiB) | 4–512，步长 4；emptyText 按 type：cirrus 4、std/qxl*/vmware 16、virtio/virtio-gl 256、serialN/none 显示 N/A 且字段**禁用** |
| `clipboard`（高级） | 剪贴板 | `__default__`（默认）/ `vnc`（VNC）；非图形 type（serialN、none）时禁用。选 vnc 时显示两条提示：选了 VNC 剪贴板就不能用默认的 SPICE 剪贴板，且 guest 需安装 spice-tools；机型版本低于 10.1 时用 VNC 剪贴板无法在线迁移 |

- 校验：type 选 `serialN` 时要求配置里 `serialN=socket` 已存在，否则报「串行接口'{0}'未正确配置。」（`Serial interface '{0}' is not correctly configured.`）。
- 提交：`printPropertyString(values, 'type')` → 如 `vga=qxl,clipboard=vnc,memory=32`；type 为默认且无其它项 → `delete=vga`。
- 运行中 pending。权限 HWType。

### 3.6 机型编辑器（qemu/MachineEdit.js）

| 字段 | 说明 |
|---|---|
| `machine` 类型 | x86：`__default__`（默认 (i440fx)）/ `q35`；aarch64：`__default__`（virt） |
| `version`（高级） | 数据来自 `GET /nodes/localhost/capabilities/qemu/machines?arch=<arch>`，返回 `[{id: "pc-q35-9.2", type: "q35"\|"i440fx", version: "9.2"}, ...]`；按当前类型过滤；非 Windows 在列表首插入「最新」（`Latest`，值 `''`）；Windows 不插入（Windows 必须固定版本，默认取隐式版本） |
| 当前版本显示 | `Current Version` → po 为「Ceph 版本」**[fuzzy，错误]**，建议「当前版本」 |
| `viommu`（高级） | q35：`__default__`（无）/ `intel`（「Intel（AMD兼容）」）/ `virtio`；i440fx：`__default__` / `virtio` |

- 切换类型时：非 Windows 版本重置为「最新」。
- 提示：「机型版本的更改可能会影响客户机 OS 中的硬件布局和设置。」；Windows 未固定版本时显示 `No fixed version is set; …` 说明（**po 无译文**）。
- 加载：machine 值是带版本的 id（如 `pc-q35-8.1`）→ 类型取 q35、版本选中该 id，并自动展开高级区。
- 提交：
  - 选了具体版本 → `machine=<版本 id>`；
  - 「最新」+ 类型 q35 → `machine=q35`；
  - 默认类型 + 有 viommu → `machine=pc,viommu=virtio`（aarch64 为 `virt`）；
  - 默认类型 + 无 viommu → `delete=machine`；
  - 有 viommu 则追加 `,viommu=<值>`。
- 运行中 pending。权限 HWType。

### 3.7 SCSI 控制器编辑器（qemu/ScsiHwEdit.js）

- subject「SCSI 控制器类型」；单个 `ScsiHwSelector`（按 arch 过滤）；选项与显示名见 §3.1.6 / create-wizard-fields.md §3.3。
- 提交：`__default__` → `delete=scsihw`；否则 `scsihw=<值>`。
- 运行中 pending。前端以 VM.Config.Options 开放编辑，后端要求 VM.Config.HWType。

### 3.8 硬盘编辑器（qemu/HDEdit.js）

**提交方式：`backgroundDelay: 5` → `POST /config`，带 `background_delay=5` 与 digest。** 返回 null（5 s 内完成）或 UPID（弹任务进度）。

三种模式：

#### 3.8.1 新建（Add → 硬盘）

与向导磁盘页一致：bus/device、存储（`pveDiskStorageSelector`，编辑场景 `autoSelect: false`）、大小、格式、cache、discard、iothread、ssd、只读、备份、跳过复制、aio、带宽限制。见 create-wizard-fields.md §3.4.2、§3.4.3。

- 提交：`<bus><n>=<storage>:<sizeGiB>,<opts>`（如 `scsi1=local-lvm:32,iothread=1,discard=on`）。
- 运行中：hotplug 含 `disk` 且 bus 不是 ide/sata → 立即热插；否则 pending。
- 权限：VM.Config.Disk + 目标存储 Datastore.AllocateSpace。

#### 3.8.2 导入（Add → 导入硬盘，`importDisk: true`）

见 create-wizard-fields.md §3.4.4（`import-from=<volid>`）。

#### 3.8.3 附加未使用磁盘（unusedN 行 → 「附件」按钮）

- 按钮文字：`Attach` → po「附件」**[fuzzy，错误]**，建议「附加」。
- subject「未使用的磁盘」。
- 字段：
  - `unusedId` 下拉：列出所有 `unusedN`，默认选中当前行；
  - bus/device `ControllerSelector`（`selectFree`，自动选第一个空闲槽位）+ 当前 SCSI 控制器类型只读显示；
  - 其余选项同新建（无存储、无大小）。
- 提交：`<bus><n>=<unused 的 volid>,<opts>`；后端 `write_config` 发现该 volid 被重新引用后自动删除对应 `unusedN`。
- 运行中：同新建规则。

#### 3.8.4 编辑已有磁盘

- 只读显示「磁盘映像」（volid）；**不能改 bus、不能改大小**（大小走「调整大小」§3.11.3）。
- 可编辑字段（规则同向导 §3.4.2）：

| 字段 | 加载默认 | 约束 |
|---|---|---|
| cache | `__default__`（无缓存） | |
| discard | 值 `on` → 勾 | |
| iothread | | 仅 virtio / scsi 可用；编辑时不会随 scsihw 自动联动 |
| ssd | | virtio 时禁用 |
| 只读 `ro` | | |
| 备份 `backup` | `parseBoolean(backup, 1)`（缺省视为勾） | |
| 跳过复制 | `!replicate` | |
| aio | | |
| 带宽 `mbps_rd/_wr/iops_rd/_wr` 及 `_max` | | |

- 原有其它键（`size`、`serial`、`wwn`、`format` 等）原样保留（编辑器基于解析后的 drive 对象修改再打印）。
- 提交串规则：`backup` 不勾 → `backup=0`；跳过复制勾 → `replicate=no`；discard → `discard=on`；ssd → `ssd=on`；iothread → `iothread=on`；ro → `ro=on`。
- 运行中（`vmconfig_update_disk`）：
  - 改 `aio`、`discard`、`iothread`、`queues`、`product`、`cache`、`ssd`、`vendor`、`ro` 任一 → **pending**；
  - 只改 `mbps*` / `iops*` 限速 → **立即**（`block_set_io_throttle`）；
  - 只改 `backup`、`replicate` → 立即；
  - 介质类型不能改（disk ↔ cdrom）：后端报错。

### 3.9 CD/DVD 编辑器（qemu/CDEdit.js）

- `backgroundDelay: 5` → POST。subject 硬编码 `CD/DVD Drive`（未 gettext；po 有「CD/DVD 驱动器」可用）。
- 新建时：`ControllerSelector`（不含 virtio；x86 默认 ide2，aarch64 默认 scsi2）。
- 介质单选：

| 值 | zh |
|---|---|
| `iso` | 使用 CD/DVD 光盘镜像文件（ISO）→ 显示存储 + ISO 选择器（`GET /nodes/{node}/storage/{storage}/content?content=iso`） |
| `cdrom` | 使用物理 CD/DVD 驱动器 |
| `none` | 不使用任何介质 |

- 提交：`<key>=<volid|cdrom|none>,media=cdrom`，原有其它键保留。
- 运行中：已有光驱换介质 → **立即**（`change_medium` / eject）；新增光驱 ide/sata → pending。
- 权限：VM.Config.CDROM；选物理光驱还要 `Sys.Console` on `/`。
- iOS 价值高：「换 ISO / 弹出」是常见操作。

### 3.10 网络设备编辑器（qemu/NetworkEdit.js）

- **PUT**（无 backgroundDelay）。
- 新建：confid = 第一个空闲 `netN`（0–31）；`model` 默认取 OSDefaults（按 ostype / arch，通常 virtio）；`firewall` 仅新建时默认勾。
- 编辑：`parseQemuNetwork` 解析，所有字段可改（含 model、MAC）；未知键（如 `trunks`）保留在对象里随提交带回。
- 字段与提交格式（printQemuNetwork）见 create-wizard-fields.md §3.7（去掉「无网络设备」选项）。
- 运行中（`vmconfig_update_net`）：
  - 改 `model`、`macaddr`、`queues`、`mtu`，或 bridge 模式变化 → hotplug 含 network 时**拔插重建**（guest 内网卡会掉线再出现），否则 pending；
  - 改 `bridge`、`tag`、`trunks`、`firewall`、`link_down` → 立即（重新挂 tap）；
  - 改 `rate` → 立即。
  - 新增网卡：hotplug 含 network 时立即，否则 pending。
- 权限：VM.Config.Network + 网桥 SDN.Use。

### 3.11 磁盘操作（Disk Action 菜单：`磁盘操作`）

按钮可用条件：非 pending、有 VM.Config.Disk、不是 cloudinit 盘，且所选行是磁盘（在用或 unused）、`efidisk0`，或 **VM 停止时**的 `tpmstate0`。

#### 3.11.1 移动存储（`Move Storage` → 移动存储）

窗口 `PVE.window.HDMove`（文件 qemu/HDMove.js），标题「移动磁盘」。

- 字段：磁盘（只读）、目标存储（`DiskStorageSelector`，hideSize，content=images；选文件型存储时出现格式下拉 raw/qcow2/vmdk）、删除源（`Delete source` → 删除源，默认不勾）。
- 请求：`POST /nodes/{node}/qemu/{vmid}/move_disk`，参数 `disk=<key>`、`storage=<id>`、`format=<fmt>`（有值才发）、`delete=1`（勾选才发）；可选 `bwlimit`（KiB/s）、`digest`。返回 UPID → 任务查看器。
- 后端拒绝：CD-ROM（`you can't move a cdrom`）；同存储同格式（`you can't move to the same storage with same format`）；有快照且勾删除源（`you can't move a disk with snapshots and delete the source`）。
- 运行中可在线迁移（drive-mirror）；不勾删除源时旧卷变 `unusedN`。

#### 3.11.2 重新分配所有者（`Reassign Owner` → 重新分配所有者）

窗口 `PVE.window.GuestDiskReassign`。不可用：pending、efidisk0、tpmstate0。

- 目标客户机：同节点、同类型（qemu）、排除自己和模板（前端从集群资源列表筛选）。
- 目标磁盘槽位：`ControllerSelector`（含 unused），读取目标 VM `GET /nodes/{node}/qemu/{target}/config` 判断占用。
- 请求：`POST .../move_disk`，参数 `disk=<key>`、`target-vmid=<id>`、`target-disk=<key>`（可选 `target-digest`）。返回 UPID。
- 后端限制：模板不可（`Can't move disks from or to template VMs`）；CD 不可；有快照引用不可；**源 VM 运行中只允许移动 `unusedN`**（`Cannot move disk to another VM while the source VM is running - detach first`）。

#### 3.11.3 调整大小（`Resize` → 调整大小）

窗口 `PVE.window.HDResize`（qemu/HDResize.js），标题「调整磁盘大小」。仅在用磁盘且非 pending。

- 字段：`Size Increment (GiB)` → 增量大小 (GiB)，0–131072，3 位小数。
- 请求：`PUT /nodes/{node}/qemu/{vmid}/resize`，参数 `disk=<key>`、`size=+<n>G`（API 也接受绝对值，正则 `\+?\d+(\.\d+)?[KMGT]?`）、可选 `digest`。返回 UPID → TaskProgress。
- 后端：不能缩小（`shrinking disks is not supported`）；不能对 CD 调整（`you can't resize a cdrom`）。运行中在线生效（guest 内需自行扩分区）。

#### 3.11.4 注册更新的证书（仅 efidisk0）

- 菜单项仅对 efidisk0 显示；可用条件：非 pending、`pre-enrolled-keys=1`、`ms-cert` ≠ `2023k`。
- 点击先弹确认，文案提醒 Windows BitLocker 可能要求恢复密钥，建议先在 guest 执行 `manage-bde -protectors -disable <盘符>`。
- 请求：`POST /nodes/{node}/qemu/{vmid}/config`，参数 `efidisk0=<原值>,ms-cert=2023k`（解析原串、改 ms-cert、重新打印）。返回 null 或 UPID。
- 运行中写入 pending，下次启动生效（efidisk0 不可热插）。

### 3.12 EFI 磁盘 / TPM 状态（只能新增、删除、移动）

**EFI 磁盘（qemu/HDEfi.js）**——Add → EFI 磁盘，最多 1 个：

- `backgroundDelay: 5` → POST。
- 字段：EFI 存储（DiskStorageSelector，hideSize）、格式（文件存储时）、「预注册密钥」（`Pre-Enroll keys`）复选框默认勾。
- bios 不是 ovmf 时显示警告「警告：虚拟机当前不使用 'OVMF (UEFI)' 作为 BIOS。」
- 提交：`efidisk0=<storage>:1,efitype=4m[,pre-enrolled-keys=1][,format=<fmt>]`（`:1` 是占位大小，后端按 efitype 分配）。
- 运行中 pending。权限 VM.Config.Disk。

**TPM 状态（qemu/HDTPM.js）**——Add → TPM 状态，最多 1 个：

- **PUT**。字段：TPM 存储、版本（`v1.2` / `v2.0`，按 arch 过滤，默认 v2.0）。
- 提交：`tpmstate0=<storage>:1[,format=<fmt>],version=v2.0`。
- 后端：创建后不能改版本（`cannot change TPM state version after creation`）。运行中 pending；移动仅在 VM 停止时可用（UI 规则）。

两者行都没有编辑器；删除运行中保持 pending。

### 3.13 USB 设备编辑器（qemu/USBEdit.js）

- 新建 confid = 第一个空闲 `usbN`；上限 `get_max_usb_count(ostype, machine)`：machine 无版本号或版本 ≥ 7.1，且 ostype 为 `l26` 或 `winN`（N > 7）→ 14；否则 5；ostype 未设置 → 5。
- 单选：

| 值 | zh | 附加字段 | 提交 |
|---|---|---|---|
| `spice` | Spice 端口 | | `usbN=spice` |
| `mapped` | Use mapped Device → po「中介设备」（不准确，建议「使用映射设备」） | USB 映射下拉（`/cluster/mapping/usb`） | `usbN=mapping=<id>` |
| `hostdevice` | 使用 USB 供应商/设备 ID | 设备下拉（`GET /nodes/{node}/hardware/usb`） | `usbN=host=vvvv:pppp` |
| `port` | 使用 USB 端口 | 端口下拉 | `usbN=host=1-2.3` |

- `usb3`（使用 USB3）复选框默认勾；最大数量 > 5（新机型）时禁用（新机型统一 xHCI）。勾选追加 `,usb3=1`。
- 加载：`host` 匹配 `^(0x)?[a-zA-Z0-9]{4}:(0x)?[a-zA-Z0-9]{4}$` 视为设备 ID；匹配 `^(\d+)-(\d+(\.\d+)*)$` 视为端口；`spice`（不区分大小写）视为 Spice；`usb3` 缺省为 false。
- **PUT**。运行中：满足 §1.6.1 usb 条件则热插，否则 pending。
- 权限：spice → HWType；mapping → HWType + Mapping.Use；host/端口 → 仅 root。

### 3.14 PCI 设备（qemu/PCIEdit.js，仅列字段）

类型 `mapped`（`mapping=<id>`）/ `raw`（`host=0000:01:00.0`）；`multifunction`（所有功能，勾选时 host 写成不带功能号的 `0000:01:00`，加载时不带 `.N` 的地址视为勾选）；`mdev`；`x-vga`（主 GPU）；`rombar`；`romfile`（仅 root）；`vendor-id`、`device-id`、`sub-vendor-id`、`sub-device-id`；`pcie`（machine 不含 q35 时禁用，标签改为「Q35 only」）。运行中全部 pending。权限：mapping → HWType + Mapping.Use；raw → root。

### 3.15 串行端口（qemu/SerialEdit.js）

- 只有新建：`serialid` 0–3，校验未被占用（「This device is already in use.」**po 无此条**，建议「此设备已被使用。」）；提交 `serialN=socket`。
- 已有串口**没有编辑器**，只能删除。删除需要 Sys.Console（前端）。
- Add 菜单项：初始可用性按 VM.Config.Options，之后刷新按 HWType + 数量上限 4。

### 3.16 音频设备（qemu/AudioEdit.js）

- `device`：`ich9-intel-hda`（默认）/ `intel-hda` / `AC97`；`driver`：`spice`（默认）/ `none`（「无 (虚拟设备)」）。
- 提交：`audio0=device=ich9-intel-hda,driver=spice`。PUT。运行中 pending。权限 HWType。

### 3.17 VirtIO RNG（qemu/RNGEdit.js）

| 字段 | 默认 | 约束 |
|---|---|---|
| `source` | `/dev/urandom` | `/dev/urandom` / `/dev/random` / `/dev/hwrng` |
| `max_bytes`（限制） | 1024 | ≥ 0，emptyText「无限制」；为空提交 0 并显示警告「禁用限制器可能会导致客户机使主机过载。请谨慎操作。」 |
| `period`（毫秒） | 空（=1000） | ≥ 1 |

- `max_bytes=1024` 且 period 为空 → 不写 max_bytes。提交 `rng0=source=/dev/urandom[,max_bytes=N][,period=N]`。PUT。运行中 pending。
- 权限：HWType；`/dev/hwrng` 还要 Mapping.Use on `/mapping/hwrng`。

### 3.18 Virtiofs（qemu/VirtiofsEdit.js）

字段：`dirid`（目录映射，`/cluster/mapping/dir`）、`cache`（`__default__`=auto / `auto` / `always` / `metadata` / `never`）、`expose-xattr`、`expose-acl`、`direct-io`。提交 `virtiofsN=<dirid>[,cache=..][,expose-xattr=1]...`。上限 10。运行中 pending。权限 VM.Config.Disk + Mapping.Use（前端 Add 菜单要求 Sys.Console）。

### 3.19 CloudInit 设备（qemu/CIDriveEdit.js）

Add → CloudInit 设备（已有一个则禁用；需 VM.Config.CDROM + VM.Config.Cloudinit）。字段：bus/device（不含 virtio）、存储、格式。提交 `<bus><n>=<storage>:cloudinit[,format=<fmt>]`。cloudinit 盘行**不可编辑**，可删除（需 Cloudinit 权限）。cloud-init 参数在单独的「Cloud-Init」页，不在本文范围。

### 3.20 硬件面板按钮汇总

**添加（Add → 新增）菜单**：

| 菜单项（zh） | 编辑器 | 禁用条件 |
|---|---|---|
| 硬盘 | HDEdit | 无 VM.Config.Disk |
| 导入硬盘 | HDEdit(importDisk) | 无 VM.Config.Disk |
| CD/DVD 驱动器 | CDEdit | 无 VM.Config.CDROM |
| 网络设备 | NetworkEdit | 无 VM.Config.Network；已有 32 个 |
| EFI 磁盘 | EFIDiskEdit | 无 Disk；已有 efidisk0 |
| TPM 状态 | TPMDiskEdit | 无 Disk；已有 tpmstate0 |
| USB 设备 | USBEdit | 无 HWType（或无 Sys.Console/Mapping.Use）；达到 usb 上限 |
| PCI 设备 | PCIEdit | 无 Sys.Console 且无 Mapping.Use；已有 16 个 |
| 串行端口 | SerialEdit | 无 HWType；已有 4 个 |
| CloudInit 设备 | CIDriveEdit | 无 CDROM 或 Cloudinit；已有 cloudinit 盘 |
| 音频设备 | AudioEdit | 无 HWType；已有 audio0 |
| VirtIO RNG | RNGEdit | 无 HWType 且无 Mapping.Use；已有 rng0 |
| Virtiofs | VirtiofsEdit | 无 Sys.Console（初始）/ 无 Options（刷新后）；已有 10 个 |

**移除（Remove → 移除 / Detach → 分离）**：

- 文字：在用且非 cloudinit 的磁盘显示「分离」，其它显示「移除」。
- 禁用：已处于 delete 状态、`never_delete`、CD 无 CDROM 权限、磁盘无 Disk 权限、cloudinit 无 Cloudinit 权限。
- 确认框：「确定要删除 {0} 吗？」/ 分离时「确定要分离 {0} 吗」（{0} 为行 header 加引号），追加 `del_extra_msg`：unusedN →「这将永久删除所有数据。」；vmstate →「保存的虚拟机状态将永久丢失。」
- 请求：unusedN，或 VM 运行中的磁盘 → `POST /config` `delete=<key>&background_delay=5`（返回 UPID 时弹进度）；其它 → `PUT /config` `delete=<key>`。不带 digest。
- 结果：分离在用磁盘 → 变 `unusedN`（运行中 ide/sata 为 pending）；删除 unusedN → 卷被销毁（protection 时拒绝）。

**编辑（Edit → 编辑 / Attach → 附件）**：禁用于已删除、无 editor、cloudinit、CD 无 CDROM 权限、磁盘无 Disk 权限。

**还原**：§1.4。


## 4 CT「选项」面板（lxc/Options.js）

> 源码版本：pve-manager `e5ac6d6f3d47fa3d780a8ac7c1ef271e136078c3`（2026-11-26，"ui: storage: keep edit window within the viewport"），与 §0 一致。pve-container、proxmox-widget-toolkit、proxmox-i18n 同 §0。
> §0 的源文件清单里写的 `lxc/MemoryEdit.js`、`lxc/CPUEdit.js` 实际不存在：`PVE.lxc.MemoryEdit`、`PVE.lxc.CPUEdit` 都在 `lxc/ResourceEdit.js` 里；另外本节还用到 `lxc/IdMapField.js`、`qemu/HDMove.js`（CT 共用）、`window/GuestDiskReassign.js`、`lxc/MPResize.js`。

- 数据：`GET /nodes/{node}/lxc/{vmid}/pending`，每 5 s（§1.1）。
- 编辑提交：`/nodes/{node}/lxc/{vmid}/config`，CT 只有 **PUT**（§1.6.2），带 digest（§1.5）。
- 工具栏：编辑、还原（§1.4）。双击行等同编辑，但**双击绕过按钮的启用判断**（ObjectGrid `run_editor` 只看 rowdef 有没有 editor），见 §4.10、§4.12。
- 行顺序即下表顺序。pending / delete 显示规则同 §1.3。

### 4.0 行总表

| key | header（英文 → zh_CN） | defaultValue | 显示格式 | 编辑器 | 前端权限（挂 editor 的条件） | 后端权限 |
|---|---|---|---|---|---|---|
| `onboot` | Start at boot → 开机自启动 | `''` | `format_boolean` → 是 / 否 | §4.1 | VM.Config.Options | VM.Config.Options |
| `startup` | Start/Shutdown order → 启动/关机顺序 | `''` | `render_kvm_startup`（同 §2.3） | §4.2 | VM.Config.Options **且** `caps.nodes['Sys.Modify']` | **只要 VM.Config.Options**（与 VM 不同，见 §4.2） |
| `ostype` | OS Type → OS 类型 | `Unknown` → 未知 | **原样**（`debian`、`ubuntu`…，无 renderer，不像 VM 那样翻成「Linux 6.x - 2.6 Kernel」） | 无，只读 | — | 不可删除 |
| `arch` | Architecture → 架构 | `Unknown` → 未知 | 原样（`amd64` / `i386` / `arm64` / `armhf` / `riscv32` / `riscv64`） | 无，只读 | — | — |
| `console` | `/dev/console`（不翻译） | `1` | `format_enabled_toggle` → 已启用 / 已禁用 | §4.3 | VM.Config.Options | VM.Config.Options |
| `tty` | TTY count → TTY 计数 | `2` | 原样数字 | §4.4 | VM.Config.Options | VM.Config.Options |
| `cmode` | Console mode → 控制台模式 | `'tty'` | **原样**（`tty` / `console` / `shell`），不是编辑器里的标签 | §4.5 | VM.Config.Options | VM.Config.Options |
| `protection` | Protection → 保护 | `false` | 是 / 否 | §4.6 | VM.Config.Options | VM.Config.Options |
| `unprivileged` | Unprivileged container → 无特权的容器 | `0` | 是 / 否 | 无，只读 | — | **任何人都不能改/删**（后端 `unable to modify read-only option`） |
| `features` | Features → 功能 | `none` → 无 | **原样** property string（如 `nesting=1,keyctl=1`），未 htmlEncode | §4.7 | 编辑器总是挂着；按钮启用：root@pam，或（VM.Allocate 且无特权容器） | 见 §4.7 |
| `hookscript` | Hookscript → 钩子脚本 | 无 → 仅设置后显示 | htmlEncode 原样（volid） | 无，只读 | — | **仅 root@pam** |
| `entrypoint` | Entrypoint → 入口点 | `'/sbin/init'` | htmlEncode 原样 | §4.8 | VM.Config.Options | VM.Config.Options |
| `env` | Environment → 环境变量 | `none` → 无 | 把 `\0` 换成空格后 htmlEncode，如 `A=1 B=2` | §4.9 | **总是挂着**（不判 caps） | VM.Config.Options |

> CT 选项面板里**没有**：`timezone`（只在创建向导/API）、`debug`、`description`（摘要页）、`tags`（标题栏）、`template`、`lock`、`meta`。

#### 4.0.1 CT 权限总表（后端 `PVE::LXC::check_ct_modify_config_perm`）

`root@pam` 直接放行；其余用户按键检查（delete 和 revert 的键同样检查）：

| 键 | 所需权限 |
|---|---|
| `cores`、`cpulimit`、`cpuunits` | VM.Config.CPU |
| `memory`、`swap` | VM.Config.Memory |
| `rootfs`、`mpN`、`unusedN` | VM.Config.Disk；非删除时：挂载点类型必须是 `volume`（bind / device 挂载**仅 root@pam**）；新建卷（`STORAGE:SIZE`）要 `Datastore.AllocateSpace` on `/storage/{sid}`，已有卷要能访问该卷 |
| `netN` | VM.Config.Network + 新旧网桥/VNet 的 `SDN.Use`（同 §1.7） |
| `hostname`、`nameserver`、`searchdomain` | **VM.Config.Network**（不是 Options） |
| `devN` | **仅 root@pam**（新增、修改、删除都是） |
| `features` | 特权容器：**仅 root@pam**；无特权容器：只改 `nesting` 要 VM.Allocate，改其他任一项 **仅 root@pam** |
| `hookscript` | **仅 root@pam** |
| `tags` | 标签权限（`assert_tag_permissions`） |
| 其余（`onboot`、`startup`、`console`、`tty`、`cmode`、`protection`、`entrypoint`、`env`、`timezone`、`ostype`、`arch`、`description`…） | VM.Config.Options |

后端额外硬限制（与权限无关）：

- 不可删除：`memory`、`rootfs`、`ostype`（`unable to delete required option`）。
- 不可修改/删除：`unprivileged`、`meta`。
- `protection=1` 时：**修改** `rootfs` / `mpN`（包括只改 backup 这类选项）和**删除** `mpN` / `unusedN` 都被拒（`can't update CT {vmid} drive` / `can't remove CT {vmid} drive`）。
- 运行中热应用出错时，**整个 PUT 失败、配置不写入**（API 里 `raise_param_exc($errors)` 在 write_config 之前）。这点和 VM 不同：VM 是失败项留 pending，其余照常写入。

### 4.1 onboot（开机自启动）

- 编辑器：复选框，`uncheckedValue: 0`，`defaultValue: 0`，**没有** `deleteDefaultValue`。
- 提交：勾选 → `onboot=1`；不勾 → **`onboot=0`**（VM 是 `delete=onboot`，见 §2.2；两边行为不一致，iOS 两种都能被后端接受，建议 CT 跟随 WebUI 发 `onboot=0`）。
- 运行中 FASTPLUG，立即生效。窗口标题「编辑: 开机自启动」。

### 4.2 startup（启动/关机顺序）

- 显示与编辑器同 §2.3（同一个 `pveWindowStartupEdit`，只是 onlineHelp 指向 `pct_startup_and_shutdown`）。
- **权限不一致**：前端要 VM.Config.Options + 节点级 Sys.Modify 才挂编辑器；pve-container 后端对 `startup` 走默认分支，**只检查 VM.Config.Options**（qemu-server 才额外要 `/` 的 Sys.Modify）。iOS 若按后端判断，CT 可以放宽为只要 Options。
- 运行中 FASTPLUG。

### 4.3 console（/dev/console）

- 编辑器：复选框，`defaultValue: 1`，`deleteDefaultValue: true`，`checked: true`，标签 `/dev/console`。
- 提交：勾选 → `delete=console`；不勾 → `console=0`。
- 运行中 → pending（下次启动生效）。

### 4.4 tty（TTY 计数）

- 编辑器：整数框，0–6，emptyText「默认」，`deleteEmpty`。
- 提交：`tty=N`；清空 → `delete=tty`（回退显示默认 2）。后端同样 0–6。
- 运行中 → pending。

### 4.5 cmode（控制台模式）

- 编辑器：下拉（`deleteEmpty`，初始 `__default__`）：

| 值 | 下拉标签 | 提交 |
|---|---|---|
| `__default__` | 默认 (tty) | `delete=cmode` |
| `tty` | `/dev/tty[X]` | `cmode=tty` |
| `console` | `/dev/console` | `cmode=console` |
| `shell` | `shell` | `cmode=shell` |

- 注意：选「`/dev/tty[X]`」会显式写 `cmode=tty`，和默认值等价但配置里留了一项。
- 行显示的是原始值，不是标签。运行中 → pending（影响下次打开控制台的方式）。

### 4.6 protection（保护）

- 编辑器：复选框，标签「已启用」，`defaultValue: 0`，`deleteDefaultValue: true`。
- 提交：勾选 → `protection=1`；不勾 → `delete=protection`。运行中 FASTPLUG。
- 生效后影响：不能删 CT、不能删/改挂载点、不能删 unused 卷、不能移动卷（§4.0.1、§5.5）。

### 4.7 features（功能，lxc/FeaturesEdit.js）

窗口 `PVE.lxc.FeaturesEdit`，`autoLoad: true`（打开即 `GET config`），宽 350，标题「编辑: 功能」。

加载：从 config 读 `unprivileged`（缺省按 0 = 特权）放进 viewModel；解析 `features`，其中 `mount=` 按 `[; ]` 拆开，`nfs` / `cifs` 变成两个复选框，其余 fstype 暂存在 `mounts` 数组里原样保留。

| 字段 | 标签（zh） | 可用条件 | 提交到 features 串 |
|---|---|---|---|
| `keyctl` | keyctl → po「按键」（**译错**，建议保留「keyctl」） | **仅无特权容器**；特权容器禁用，右侧 boxLabel「无特权」（po 把 "unprivileged only" 译成「无特权」，建议「仅无特权」） | `keyctl=1` |
| `nesting` | Nesting → 嵌套 | 总是可用 | `nesting=1` |
| `nfs` | NFS | **仅特权容器**；无特权禁用，boxLabel「仅特权」 | 并入 `mount=nfs` |
| `cifs` | SMB/CIFS | **仅特权容器** | 并入 `mount=cifs` |
| `fuse` | FUSE | 总是可用 | `fuse=1` |
| `mknod` | Create Device Nodes → 创建设备节点 | 总是可用（后端描述：只对无特权容器有意义，需内核 ≥ 5.3） | `mknod=1` |

- 未勾选的复选框不提交（Proxmox checkbox 无 uncheckedValue 时返回 null）；禁用的复选框也不提交。
- `mount` = 已保留的其他 fstype + 勾选的 nfs/cifs，用 `;` 连接。
- 结果串为空 → `delete=features`；否则 `features=<串>`（如 `features=fuse=1,mount=nfs;cifs,nesting=1`）。
- **丢字段**：API 里还有 `force_rw_sys`，表单没有对应字段，**在 WebUI 里保存一次就会被删掉**；特权容器上已有的 `keyctl=1` 因复选框禁用也会被删掉。iOS 应解析整串、只改用户动过的键。
- 后端校验：`mount` 正则 `[a-zA-Z0-9_; ]+`。
- 权限（后端，§4.0.1）：特权容器只有 root@pam 能改；无特权容器非 root 只能改 `nesting`（要 VM.Allocate）。前端按钮在「root，或 VM.Allocate 且无特权」时可用，但对非 root 仍然显示全部复选框，勾 keyctl/fuse 等保存会 403（`changing feature flags (except nesting) is only allowed for root@pam`）。双击行绕过按钮判断，任何人都能打开窗口。
- iOS 建议：非 root 只显示 nesting 一项可编辑，其他只读。
- 运行中 → pending。

### 4.8 entrypoint（入口点）

- 编辑器：窗口标题「编辑: 入口点初始化命令」；单个文本框，emptyText `/sbin/init`，`deleteEmpty`；下方提示「更改入口点命令可能导致启动失败！」。
- 提交：`entrypoint=<命令>`；清空 → `delete=entrypoint`。
- 校验：前端无；后端正则 `[^\x00-\x08\x0a-\x1F\x7F]+`（除 Tab 外不能有控制字符）。
- 运行中 → pending。

### 4.9 env（环境变量，lxc/EnvEdit.js）

窗口 `PVE.lxc.EnvEdit`，`autoLoad: true`，宽 720，标题「编辑: 环境变量」，**没有「重置」按钮**（`showReset: false`）。

- 布局：表头「名称」「值」；每行 名称 `=` 值 + 删除（垃圾桶）按钮；底部「添加变量」。
- 加载：`env` 按 `\0+` 拆分，每项 `split('=')` 取前两段。**Bug**：值里带 `=` 的变量（如 `OPTS=a=b`）加载后只剩 `OPTS=a`，保存即丢失后半段。iOS 应按第一个 `=` 切分。
- 行校验：值非空时名称必填；名称为空的行提交时被丢弃。
- 提交：所有非空 `name=value` 用 `\0` 连接 → `env=<串>`；全部删空 → `delete=env`。
- 后端正则：`\w+=[^控制字符]*`，以 `\0` 分隔——**名称只能是字母数字下划线**，前端不校验，填 `MY-VAR` 会被后端拒。
- 权限：前端总挂编辑器（不判 caps），后端要 VM.Config.Options。运行中 → pending。

### 4.10 只读行（ostype / arch / unprivileged / hookscript）

- 无编辑器，编辑按钮灰；`hookscript` 只在设置后出现，改动需 root@pam 走 API / CLI（`hookscript=<storage>:snippets/<file>`），运行中 FASTPLUG。
- `ostype`、`arch` 后端其实可改（VM.Config.Options，`ostype` 不可删），只是 WebUI 不提供；改 ostype 会改变启动时的 setup 脚本，不建议在客户端开放。

---

## 5 CT「资源」面板（lxc/Resources.js）

- 数据：`GET /nodes/{node}/lxc/{vmid}/pending`，**每 2 s**（§1.1）。
- 编辑提交：PUT `/nodes/{node}/lxc/{vmid}/config`（§1.5），所有编辑窗都带 digest。
- 排序：`group` → `order` → key 字母序。
- 前端在打开面板时取一次 caps：`diskCap = VM.Config.Disk`；挂载点编辑器 `mpeditor` 只在有 Disk 权限时挂；设备编辑器只给 root@pam。

### 5.0 行总表

| group | key | header（zh） | defaultValue | 显示 | 编辑器 | 前端权限 |
|---|---|---|---|---|---|---|
| 1 | `memory` | Memory → 内存 | 512 | `format_size(value MiB)`，如「512.00 MiB」「2.00 GiB」 | §5.2 | VM.Config.Memory |
| 2 | `swap` | Swap → Swap | 512 | 同上 | §5.2（同一个窗口） | VM.Config.Memory |
| 3 | `cores` | Cores → 核心 | `''` | 有值显示数字，否则「无限制」；再追加 ` [cpulimit=N]`、` [cpuunits=N]`（取 current 值，有才加） | §5.3 | VM.Config.CPU |
| 4 | `rootfs` | Root Disk → 根磁盘 | `none` → 无 | htmlEncode 原样，如 `local-lvm:vm-101-disk-0,size=8G` | §5.4.3 | VM.Config.Disk |
| 5 | `mp0`…`mp255` | Mount Point (mpN) → 挂载点 (mpN) | 无（仅存在时显示） | 原样，如 `local-lvm:vm-101-disk-1,mp=/data,backup=1,size=32G` | §5.4.4 | VM.Config.Disk（非 root 且为 bind/device 挂载 → 不可编辑） |
| 6 | `unused0`…`unused255` | Unused Disk N → 未使用的磁盘 N | 无 | 原样 volid | §5.4.5（按钮文字变「Attach」） | VM.Config.Disk |
| 7 | `dev0`…`dev255` | Device (devN) → 设备 (devN) | 无 | 原样，如 `/dev/dri/renderD128,gid=104,mode=0660` | §5.6 | **仅 root@pam** |
| — | `cpulimit`、`cpuunits`、`unprivileged` | — | | `visible: false`（参与 cores 行的显示 / 编辑器判断） | | |

- `cores` 行不是 multiKey：还原按钮只发 `revert=cores`，`cpulimit` / `cpuunits` 的 pending 不会在 cores 行显示橙色（它们是隐藏行）。iOS 若想完整显示，需自行把三个键合并。
- 行上的图标（memory/processor/hdd/pci）是 CSS 类，iOS 用 SF Symbols 对应即可。

### 5.1 工具栏按钮与启用条件

| 按钮（zh） | 启用条件 | 行为 |
|---|---|---|
| 新增（`Add`）→ 菜单 | 总是可点开 | 菜单两项见下 |
| ├ 挂载点（`Mount Point`） | VM.Config.Disk | §5.4.2 |
| └ 设备直通（`Device Passthrough`） | root@pam | §5.6 |
| 编辑（`Edit`）/ `Attach` | 选中行有 editor；**不在 delete 状态**；非 root 选中 bind/device 类型的 `mpN` → 禁用 | unusedN 时文字变「Attach」（po「附件」是 **[fuzzy]** 且译错，界面显示英文 Attach，建议「附加」） |
| 移除（`Remove`）/ 分离（`Detach`） | 选中 `rootfs` 以外的 `mpN` / `unusedN` / `devN`；有 VM.Config.Disk；**该行没有 pending / delete** | 在用盘（`mpN`）文字为「分离」，其余「移除」，见 §5.5.4 |
| 卷操作（`Volume Action`）→ 菜单 | 选中 `rootfs` / `mpN` / `unusedN` 且有 VM.Config.Disk。**不判 pending**（VM 的磁盘操作会判） | 三项见下 |
| ├ 移动存储（`Move Storage`） | 非 unusedN | §5.5.1 |
| ├ 重新分配所有者（`Reassign Owner`） | 非 rootfs | §5.5.2 |
| └ 调整大小（`Resize`） | 非 unusedN | §5.5.3 |
| 还原（`Revert`） | 选中行有 pending / delete | §1.4 |

- `devN` 行的「移除」按前端规则只要 VM.Config.Disk 就可点，但后端删除 devN **仅 root@pam**，非 root 会 403。iOS 应对 devN 统一按 root 判断。
- 「卷操作」对 bind / device 挂载点也会亮，但后端移动/调整只支持 `volume` 类型（会报错）。iOS 建议对非 volume 挂载点禁用。

### 5.2 内存 / Swap 编辑器（`PVE.lxc.MemoryEdit`，ResourceEdit.js）

点内存行或 Swap 行打开的是**同一个窗口**，标题「编辑: 内存」，打开时 `GET config`。

| 字段 | 标签 | 类型 | 约束 | 默认 |
|---|---|---|---|---|
| `memory` | 内存 (MiB) | 整数 | ≥ 16，步进 32，必填 | 512 |
| `swap` | Swap (MiB) | 整数 | ≥ 0，步进 32，必填 | 512 |

- 提交：两个字段都发（`memory=N&swap=N`），不会 delete。后端 memory ≥ 16，swap ≥ 0，无上限。
- 运行中：cgroup 热应用，立即生效；若新的限制低于当前实际用量，cgroup 写入可能失败 → 整个请求失败（§4.0.1 末条）。

### 5.3 CPU 编辑器（`PVE.lxc.CPUEdit`，ResourceEdit.js）

标题「编辑: CPU」，打开时 `GET config`。viewModel 的 `cgroupMode` 取自资源树里该节点的 `cgroup-mode`（缺省 2）。

| 字段 | 标签 | 位置 | 类型 / 约束 | emptyText | 提交规则 |
|---|---|---|---|---|---|
| `cores` | 核心 | 常规 | 整数 1–8192 | 无限制 | 空 → `delete=cores`（deleteEmpty） |
| `cpulimit` | CPU 限制 | **高级** | 数字 ≥ 0，步进 1（可填小数，如 1.5），前端无上限 | 无限制 | 空或 `0` → `delete=cpulimit` |
| `cpuunits` | CPU 权重（po 把 "CPU units" 译作「CPU 权重」） | **高级** | 整数，前端 8 – 10000（cgroup v1 时上限 500000） | 100（v1 为 1024） | 空或等于默认（100 / 1024）→ `delete=cpuunits` |

- 后端范围：cores 1–8192；cpulimit 0–8192；cpuunits 0–500000（cgroup v2 下实际钳到 1–10000）。前端 cpuunits 下限 8 与后端 0 不一致。
- 运行中：`cores` FASTPLUG（立即写配置，CPU 集合由 pvestatd 重新分配）；`cpulimit` / `cpuunits` cgroup 立即生效；删除也立即生效（§1.6.2）。

### 5.4 挂载点编辑器（`PVE.lxc.MountPointEdit`，lxc/MPEdit.js）

同一个 InputPanel 处理四种场景。窗口加载 `GET config`，把整份配置给面板（用来找空闲 mpN、读 `unprivileged`），编辑场景再解析 `confid` 对应的值；解析失败弹「Unable to parse mount point options」（未翻译）并关闭。

#### 5.4.1 字段全集

| 字段 | 标签（zh） | 位置 | 说明 |
|---|---|---|---|
| `mpid` | 挂载点ID | 常规 | 0–255；只在「新增」和「附加 unused」时显示；默认第一个空闲的 `mpN`；校验「Mount point is already in use.」（硬编码英文，建议「挂载点已被使用。」） |
| `hdstorage` | 存储 | 常规 | 仅新增；`pveDiskStorageSelector`，content=`rootdir`，`autoSelect`，不显示格式下拉 |
| `disksize` | 磁盘大小 (GiB) | 常规 | 仅新增；0.001–131072，默认 8 |
| `file` | 磁盘映像 | 常规 | 编辑 / 附加时只读显示 volid（或 bind 路径），不提交 |
| `mp` | 路径 | 常规 | rootfs 隐藏；必填；emptyText `/some/path`；前端不校验格式 |
| `backup` | 备份（悬停提示「在备份作业中包括卷」） | 常规 | rootfs 隐藏；bind/device 挂载禁用；新增时默认勾 |
| `quota` | 启用配额 | 高级 | 存储类型为 zfs / zfspool、无特权容器、bind 挂载时禁用（禁用时复位为不勾） |
| `ro` | 只读 | 高级 | rootfs 隐藏 |
| `mountoptions` | 挂载选项 | 高级 | 多选：`discard`、`lazytime`、`noatime`、`nodev`、`noexec`、`nosuid`；**rootfs 去掉 nodev、noexec** |
| `acl` | ACLs | 高级 | 下拉：默认 / 已启用（`1`）/ 已禁用（`0`）；bind 挂载禁用 |
| `replicate` | 跳过复制 | 高级 | **反向复选框**：勾选 = `replicate=0` |
| `keepattrs` | 保留属性（提示「保留挂载点目录的所有权和权限」） | 高级 | rootfs 隐藏 |
| `idmap` | ID 映射（`pveLxcIdMapField`） | 高级 | 见 §5.4.6 |

**不在表单里的字段**：`size`（只读，改大小走 §5.5.3）、`shared`（仅 API / CLI，用于 bind 挂载标记共享）。编辑时它们从原值继承、原样写回（面板把解析结果整体保留，只覆盖表单里的键）。

#### 5.4.2 新增挂载点（Add → 挂载点）

- 标题「创建: 挂载点」（`isCreate`，非 isAdd）。显示：mpid、存储、磁盘大小、路径、备份（默认勾）+ 高级字段。
- 提交：`mpN=<storage>:<sizeGiB>,mp=<路径>[,backup=1][,quota=1][,ro=1][,mountoptions=a;b][,acl=0|1][,replicate=0][,keepattrs=1][,idmap=...]`，例 `mp0=local-lvm:32,mp=/data,backup=1`。
- 复选框不勾 = 不写该键（不是写 0）；acl 选「默认」= 不写。
- 后端：`STORAGE:SIZE` 语法即分配新卷；目标存储必须允许 `rootdir` 内容（`storage 'X' does not allow content type 'rootdir'`）；CT 有复制任务时卷必须可复制（`cannot add non-replicatable volume to a replicated VM`），除非勾了跳过复制。
- 运行中：新卷创建后**热挂载**（hotplug），立即生效；挂载失败会回滚并删除新卷。
- 权限：VM.Config.Disk + 目标存储 Datastore.AllocateSpace。

#### 5.4.3 编辑 rootfs

- 标题「编辑: 挂载点 (rootfs)」。显示：磁盘映像（只读）、启用配额、挂载选项（无 nodev/noexec）、ACLs、跳过复制、ID 映射。
- **不能**改路径、备份、只读、保留属性、大小、存储（存储走移动卷）。
- 提交：`rootfs=<原 volid>,size=<原值>,...`。运行中：只改「跳过复制」（`replicate`）→ 立即生效；改了其他任一项 → 整条 pending。`protection=1` 时被拒。

#### 5.4.4 编辑已有挂载点 mpN

- 标题「编辑: 挂载点 (mpN)」。显示：磁盘映像（只读）、路径、备份 + 全部高级字段。
- 非 root 对 bind / device 挂载点（`mp=/host/path` 形式）编辑按钮直接禁用，后端也拒（`mount point type bind is only allowed for root@pam`）。
- 运行中：只改 `backup`、`replicate` → 立即生效；改了其他任一项（路径、ro、mountoptions、acl、quota、keepattrs、idmap…）→ **整条 pending**，下次启动生效。
- `protection=1` 时任何修改都被拒（包括只改备份）。

#### 5.4.5 附加未使用的卷（unusedN → Attach）

- 标题「创建: 未使用的磁盘」。显示：mpid（默认第一个空闲 mpN）、磁盘映像（只读 volid）、路径、备份 + 高级字段；不显示存储/大小。
- 提交：`mpN=<unused 的 volid>,mp=<路径>,...`。写入后后端在 write_config 时自动把仍被使用的 `unusedN` 条目删掉，无需另发 delete。
- 运行中可直接热挂载（立即生效），不需要停机。

#### 5.4.6 ID 映射（lxc/IdMapField.js）

- 「ID 映射」行一个复选框「Passthrough」（po 的「ID Mapping」「Passthrough」都是 **[fuzzy]** 且译错，界面显示英文；建议「ID 映射」「直通」）。勾选 → `idmap=passthrough`（容器内 ID = 磁盘上 ID），隐藏下方表格。
- 不勾时显示表格，列：ID Type（`u` / `g`）、Container ID、Host ID、Range Size（均 [fuzzy]，建议「类型 / 容器内 ID / 磁盘上 ID / 数量」）+ 删除；按钮「新增」「清除」。空表时显示「No ID maps configured」。
- 只把四列都填了的行拼成 `u:容器ID:磁盘ID:数量;g:...`；全空 → 不写 idmap。
- 后端正则 `passthrough` 或 `[ug]:\d+:\d+:[1-9]\d*(;...)*`，并做冲突校验（`validate_id_maps`）。**特权容器上 idmap 被忽略**（热挂载时只打 warning）。

### 5.5 卷操作与移除

#### 5.5.1 移动存储（Volume Action → 移动存储）

窗口 `PVE.window.HDMove`（qemu/HDMove.js，CT 复用），标题「移动卷」，`method: 'POST'`，完成后弹任务查看器。

- 字段：挂载点（只读，显示 `rootfs` / `mpN`）、目标存储（`DiskStorageSelector`，content=`rootdir`，不显示大小和格式）、删除源（默认不勾）。
- 请求：`POST /nodes/{node}/lxc/{vmid}/move_volume`，`volume=<rootfs|mpN>`、`storage=<id>`、`delete=1`（勾选才发）；API 另有可选 `bwlimit`（KiB/s）、`digest`。返回 UPID。
- **必须停机**：`cannot move volumes of a running container`（VM 可在线迁移，CT 不行）。
- 其他拒绝：`protection=1`（`cannot move volumes of a protected container`）；unusedN（UI 已禁用）；有快照引用且勾删除源（`you can't move a volume with snapshots and delete the source`）。
- 不勾删除源 → 旧卷变 `unusedN`。模板 CT 会移成 base 卷。
- 权限：VM.Config.Disk + 目标存储 Datastore.AllocateSpace。

#### 5.5.2 重新分配所有者（Volume Action → 重新分配所有者）

窗口 `PVE.window.GuestDiskReassign`，标题「重新分配卷」，POST，带进度窗。rootfs 不可用。

| 字段 | 标签 | 说明 |
|---|---|---|
| 源 | 源 | 只读 key |
| `targetVmid` | 目标客户机 | 同节点、type=lxc、非模板、排除自身（前端从资源列表筛） |
| `mpType` | 添加为 | 下拉「挂载点」/「未使用」；源是 unusedN 时固定为「未使用」 |
| `mpId` | （ID） | 默认读目标 CT `GET .../lxc/{target}/config` 后选第一个空闲号；校验不占用 |

- 请求：`POST /nodes/{node}/lxc/{vmid}/move_volume`，`volume=<key>`、`target-vmid=<id>`、`target-volume=<mpN|unusedN>`（WebUI 还多发了一个 `vmid`，无害）；可选 `target-digest`。
- 后端限制：源或目标是 rootfs 不行；unused → mp 不行（`Moving an unused volume to a used one is not possible`）；两个 CT 必须同节点；模板不行；有快照引用不行；bind/device 不行；存储不支持 rename 不行；**源 CT 运行中只能移 unusedN**（`Cannot move in-use volume while the source CT is running - detach or shutdown first`）；目标 CT `protection=1` 不行；目标有复制任务且源存储不可复制不行。
- 前端小 bug：`mpMaxCount` 引用了不存在的 `lxc_mp_counts.mps`，ID 上限校验失效（只剩占用校验）。

#### 5.5.3 调整大小（Volume Action → 调整大小）

窗口 `PVE.window.MPResize`，标题和按钮都是「调整磁盘大小」。

- 字段：磁盘（只读 key）、增量大小 (GiB)：0–131072，3 位小数，默认 0。
- 请求：`PUT /nodes/{node}/lxc/{vmid}/resize`，`disk=<rootfs|mpN>`、`size=+<n>G`；API 也接受绝对值；可选 `digest`。返回 UPID → 任务查看器。
- 后端：不能缩小（`unable to shrink disk size`）；增量 0 报 `disk is already at specified size`（前端允许提交 0，iOS 应要求 > 0）；卷属于别的 CT 拒绝；要 VM.Config.Disk + 存储 Datastore.AllocateSpace。
- **运行中可在线扩容**（loop 设备上的 ext4 会在线 resize2fs，ZFS 子卷改 quota），不需要停机。

#### 5.5.4 移除 / 分离

- 确认框：「确定要删除 {0} 吗？」/ 分离时「确定要分离 {0} 吗」，`{0}` 为带引号的行 header；unusedN 追加「这将永久删除所有数据。」。
- 请求：`PUT /config` `delete=<key>`，**不带 digest**，同步。
- 结果：

| 行 | 停机时 | 运行中 |
|---|---|---|
| `mpN`（分离） | 立即分离，volume 类型变 `unusedN`；bind/device 直接消失 | **pending**（不热拔，下次停机时分离） |
| `unusedN`（移除） | 立即销毁卷 | 立即销毁卷（若卷仍被引用则跳过） |
| `devN`（移除） | 立即删除 | **pending** |

- `protection=1` 时删除 `mpN` / `unusedN` 被拒。删 devN 仅 root@pam。

### 5.6 设备直通（`PVE.lxc.DeviceEdit`，lxc/DeviceEdit.js，仅列字段）

仅 root@pam。新增标题「新增: 设备」，编辑「编辑: 设备 (devN)」。

| 字段 | 标签 | 位置 | 约束 |
|---|---|---|---|
| `devid` | — | 隐藏 | 新增时第一个空闲 devN（0–255） |
| `path` | 设备路径 | 常规 | 必填，须以 `/dev/` 开头（「路径必须以 /dev/ 开头」），emptyText `/dev/xyz` |
| `uid` | CT 中的 UID | 高级 | 整数 ≥ 0，emptyText 0 |
| `gid` | CT 中的 GID | 高级 | 整数 ≥ 0，emptyText 0 |
| `mode` | CT 中的访问模式 | 高级 | `^0[0-7]{3}$` 或空（「访问模式必须是八进制数」），emptyText 0660 |
| `deny-write` | 只读 | 高级 | 复选框 |

提交 `devN=<path>[,uid=N][,gid=N][,mode=0NNN][,deny-write=1]`。新增运行中热插；修改已有 devN → pending。

### 5.7 CT「网络」面板（lxc/Network.js）

**不是** pending 网格（§1.1 里写「见 §6」的引用应改为本节）：普通 GridPanel，数据来自 `GET /nodes/{node}/lxc/{vmid}/config`（无 `current=1`，即 pending 已叠加的值），**只在切到该页时加载一次，不定时刷新**；同时并行请求 `GET /nodes/{node}/lxc/{vmid}/interfaces`（仅运行中有数据，失败忽略）用来显示实时 IP。

#### 5.7.1 列表列

| 列（zh） | 字段 | 显示 |
|---|---|---|
| ID | `netN` | 按 ID 升序 |
| 名称 | `name` | 运行中且按 MAC 匹配到实时接口时，用实时接口名覆盖 |
| 桥接 | `bridge` | 原样 |
| 防火墙 | `firewall` | 是 / 否 |
| VLAN 标签 | `tag` | 原样，空即无 |
| MAC 地址 | `hwaddr` | 原样 |
| IP 地址 | `ip` / `ip6` | 未匹配实时接口：配置值，`dhcp` → `ip: dhcp`，`auto` → `ip6: auto`，静态值原样；匹配到实时接口：列出全部实时地址，每个后缀 `(static)`（与配置的 CIDR 完全一致）或 `(dynamic)`，多行 |
| 网关 | `gw` / `gw6` | 两个都有时换行显示两行 |
| MTU | `mtu` | 原样 |
| 断开 | `link_down` | 是 / 否 |

#### 5.7.2 按钮

| 按钮 | 启用 | 行为 |
|---|---|---|
| 新增 | VM.Config.Network，且网卡数 < 32 | §5.7.3 新增模式 |
| 移除 | 选中行且有 VM.Config.Network | 确认「确定要删除 'netN' 吗？」→ `PUT /config` `delete=netN&digest=<列表加载时的 digest>` |
| 编辑 | 同上（双击同） | §5.7.3 编辑模式 |

- 删除运行中立即生效（拔掉 veth）。没有还原按钮；网络改动几乎都能热应用，但若出现 pending，此页不会显示，只能在 API 里看到。

#### 5.7.3 网卡编辑器（`PVE.lxc.NetworkEdit`）

- 标题：新增「新增: 网络设备 (veth)」；编辑「编辑: 网络设备 (veth)」。
- **不自己加载**：用列表页缓存的 config 填表，digest 也取自列表加载时的值。
- 新增时 netN 分配：从 `net0` 到 `net31` 找第一个在缓存 config（含 pending）里不存在的号。

| 字段 | 标签（zh） | 位置 | 类型 / 校验 | 默认 |
|---|---|---|---|---|
| `name` | 名称 | 常规 | 必填，emptyText `(e.g., eth0)`；与本 CT 其他 netN 的 name 不能重复（「interface name already in use」，硬编码英文）；后端正则 `[-_.\w\d]+` | 编辑：原值；新增：空 |
| `hwaddr` | MAC 地址 | 常规 | `MacAddress` vtype `^([a-fA-F0-9]{2}:){5}[a-fA-F0-9]{2}$`；可空，emptyText `auto` | 空 → 后端用数据中心 `mac_prefix` 随机生成 |
| `bridge` | 桥接 | 常规 | `BridgeSelector`（节点网桥 + SDN VNet），必填 | — |
| `tag` | VLAN 标签 | 常规 | 1–4094，emptyText「无 VLAN」 | 空 |
| `firewall` | 防火墙 | 常规 | 复选框 | **新增时勾**；编辑取原值 |
| `ipv4mode` | IPv4: 静态 / DHCP | 右栏 | 单选 | 原值为 `dhcp` 选 DHCP，否则静态 |
| `ip` | IPv4/CIDR | 右栏 | `IPCIDRAddress`；DHCP 时禁用；emptyText「无」 | |
| `gw` | 网关 (IPv4) | 右栏 | `IPAddress`；DHCP 时禁用 | |
| `ipv6mode` | IPv6: 静态 / DHCP / SLAAC | 右栏 | 单选，SLAAC 值为 `auto` | |
| `ip6` | IPv6/CIDR | 右栏 | `IP6CIDRAddress`；DHCP/SLAAC 时禁用 | |
| `gw6` | 网关 (IPv6) | 右栏 | `IP6Address`；DHCP/SLAAC 时禁用 | |
| `link_down` | 断开 | 高级 | 复选框 | |
| `mtu` | MTU | 高级 | 前端 576–65535（后端 64–65535），emptyText「与网桥相同」 | |
| `rate` | 速率限制 (MB/s) | 高级 | 数字 0–10240，emptyText `unlimited`（未翻译） | |
| `host-managed` | 主机管理 | 高级 | 复选框 | |

- 提交：模式非「静态」时 `ip=dhcp` / `ip6=dhcp|auto` 覆盖地址框；然后 `printLxcNetwork` 只输出非空的已知键，拼成 `netN=name=eth0,bridge=vmbr0,firewall=1,hwaddr=...,ip=dhcp,ip6=auto,tag=10`。复选框不勾 = 不写该键。`PUT /config` `netN=<串>&digest=<缓存 digest>`，同步。
- **丢字段**：前端解析只认 `bridge/hwaddr/mtu/name/ip/ip6/gw/gw6/tag/rate/firewall/link_down/host-managed`，**`trunks` 在 WebUI 里编辑保存一次就会丢失**；`type=veth` 也不写回（后端默认 veth，无影响）。
- **`manual` 无法编辑**：后端支持 `ip=manual` / `ip6=manual`，前端没有这个单选，加载后落到「静态」且 IP 框里是 `manual`，过不了 CIDR 校验，必须改成别的才能保存。iOS 建议加「手动」选项。
- 后端额外校验：MTU 不能大于网桥 MTU（`MTU size 'X' is bigger than bridge MTU 'Y'`）；`host-managed=1` + `ip6=auto`（SLAAC）且未断开 → 拒绝（`SLAAC is not supported for host-managed network configuration.`）。
- 运行中：`update_net` 热应用（改 bridge / tag / firewall / rate / ip / link_down 立即生效，改 name / hwaddr 会重建 veth），新增网卡热插。
- 权限：VM.Config.Network + 新旧网桥的 SDN.Use。

### 5.8 CT「DNS」面板（lxc/DNS.js）

pending 网格，`GET .../lxc/{vmid}/pending` 每 5 s，切换到页面时额外立即刷新一次。工具栏：编辑、还原（§1.4）。

| key | header（zh） | defaultValue | 显示 | 编辑器 | 权限 |
|---|---|---|---|---|---|
| `hostname` | Hostname → 主机名 | `required`，缺省显示资源树里的名字 | 原样 | §5.8.1 | VM.Config.Network |
| `searchdomain` | DNS domain → DNS 域 | `''` | htmlEncode 原样；空 → 「使用主机设置」 | §5.8.2 | VM.Config.Network |
| `nameserver` | DNS server → DNS 服务器 | `''` | htmlEncode 原样（空格分隔的列表）；空 → 「使用主机设置」 | §5.8.2 | VM.Config.Network |

#### 5.8.1 主机名

- 窗口「编辑: 主机名」，文本框 `vtype: 'DnsName'`（正则见 create-wizard-fields.md §1.4），可空，emptyText `CT{vmid}`。
- 提交：`hostname=<值>`；**清空不会 delete，而是发 `hostname=CT{vmid}`**。后端格式 `dns-name`，最长 255。
- 运行中 FASTPLUG：配置立即更新；容器内 `/etc/hostname` 等由启动时的 setup 写入（以实测为准）。

#### 5.8.2 DNS 域 / DNS 服务器（`PVE.lxc.DNSEdit`）

点这两行任一行打开**同一个窗口**，两个字段一起编辑。窗口标题写成了「编辑: 资源」（subject 误用 `Resources`，iOS 应改为「DNS」）。

| 字段 | 标签 | 校验 | emptyText |
|---|---|---|---|
| `searchdomain` | DNS 域 | 前端无；后端 `dns-name-list` | 使用主机设置 |
| `nameserver` | DNS 服务器 | `IP64AddressWithSuffixList`（IPv4/IPv6 列表，允许 `fe80::1%eth0` 这种带接口后缀的链路本地地址；输入掩码 `[A-Fa-f0-9,:.; ]`；提示「示例: 192.168.1.1,192.168.1.2」）；后端 `lxc-ip-with-ll-iface-list` | 使用主机设置 |

- 提交：nameserver 按 `[ ,;]+` 拆分后用**空格**连接；两个字段各自为空 → 收集进 `delete=searchdomain,nameserver`。两个字段总是一起提交（没改的那个也会原值重发）。
- 加载时代码试图把逗号/分号替换成空格，但 `String.replace` 的返回值被丢弃，实际无效（无害，提交时会规范化）。
- 运行中 → pending（下次启动写入容器 resolv.conf）。

---

## 6 建议取舍（手机客户端）

### 6.1 建议只读或不做的条目

| 条目 | 建议 | 理由 |
|---|---|---|
| VM `hostpciN`（PCI 直通，§3.14） | 只读显示；不做新增/编辑 | 需要 root（裸地址）或资源映射 + Mapping.Use；字段多（mdev、rombar、romfile、x-vga、各种 ID），配错 VM 起不来；手机上选 IOMMU 组不现实 |
| VM `usbN`（§3.13） | 只读 + 删除；新增只做「Spice 端口」和「映射设备」两种 | 按供应商/端口直通仅 root，且要读节点 USB 列表；映射设备普通用户也能用 |
| CT `devN`（§5.6） | 只读 | 新增/修改/删除全部仅 root@pam；修改运行中 pending |
| VM `virtiofsN`（§3.18） | 只读 | 依赖目录映射 + Mapping.Use，前端 Add 还要 Sys.Console；运行中 pending |
| VM `hookscript`（§2.16）/ CT `hookscript`（§4.10） | 只读 | 两端 WebUI 都不提供编辑器，仅 root 可经 API 改；脚本内容在节点 snippets 存储里 |
| VM `smbios1`（§2.10） | 只读 | 低频，base64 编码细节多；改错影响 guest 激活/授权 |
| VM `amd-sev` / `intel-tdx`（§2.14、§2.15） | 只读 | 仅 root@pam；依赖宿主 CPU/固件支持，配错直接起不来 |
| VM `spice_enhancements`（§2.12）、`affinity`（§3.3） | 只读 | 仅 root@pam |
| VM `args`、CPU 自定义 flags | 不做 | 仅 root，且 WebUI 也不提供 |
| VM `efidisk0` 证书注册（§3.11.4） | 不做或二次确认 | 会触发 Windows BitLocker 恢复密钥 |
| VM `serialN`（§3.15）、`audio0`、`rng0` | 只读 + 删除，或整体不做 | 低频；真实设备串口仅 root，`/dev/hwrng` 要映射权限 |
| CT `features`（§4.7） | 非 root 只开放 `nesting`；其余只读 | 后端只允许非 root 改无特权容器的 nesting；WebUI 会丢 `force_rw_sys` |
| CT `idmap`（§5.4.6） | 只读 | 只对无特权容器生效、需理解宿主 subuid 范围，表格输入不适合手机 |
| CT bind / device 挂载点 | 只读 | 仅 root；卷操作也不支持 |
| CT `entrypoint` / `env` | 可做，但加警告 | 改错导致无法启动；env 名称须 `\w+` |
| VM/CT 「重新分配所有者」 | 可选做 | 低频且限制多（同节点、非模板、无快照、源 CT 运行中只能移 unused） |

### 6.2 与直觉不一致、实现时要特别处理的点

1. **CT 移动卷必须停机**（§5.5.1），VM 移动磁盘可在线（§3.11.1）；CT 扩容则可在线（§5.5.3）。
2. **CT 运行中热应用失败会让整个 PUT 失败、配置不写入**（§4.0.1）；VM 是失败项留 pending、其余照写（§1.6.1）。
3. **protection 对 CT 挂载点也生效**：开启后连改挂载点的 backup 选项都被拒，删除 mpN / unusedN、移动卷都被拒（§4.0.1）。
4. **权限前后端不一致**：CT `startup` 前端要 Sys.Modify、后端只要 Options（§4.2）；CT `hostname` / DNS 要的是 VM.Config.Network（§5.8）；CT `features` 前端按钮对非 root 放出全部复选框但后端只认 nesting（§4.7）；CT `devN` 删除按钮只判 Disk 权限，后端要 root（§5.1）；VM `vmstatestorage` 前端判 Options、后端要 Disk（§2.0）。iOS 一律按后端判断。
5. **只读字段**：CT `unprivileged`、`ostype`（不可删）、`arch`，VM/CT `hookscript`，挂载点/磁盘的 `size`（只能「调整大小」只增不减），VM TPM 版本创建后不可改（§3.12）。
6. **onboot 提交方式两边不同**：VM 不勾发 `delete=onboot`，CT 不勾发 `onboot=0`（§2.2、§4.1）。
7. **WebUI 保存会丢配置**：CT 网卡的 `trunks`（§5.7.3）、CT features 的 `force_rw_sys`（§4.7）、CT env 值里 `=` 之后的部分（§4.9）、VM hotplug 里的 `cloudinit`（§2.7）。iOS 应「解析整串 → 只改动过的键 → 原样写回其余键」。
8. **pending 与停机**：CT 运行中分离挂载点、修改已有挂载点（除 backup/replicate）、改 rootfs 选项、改 devN、改 nameserver/searchdomain/console/tty/cmode/features/entrypoint/env 都是 pending，需 PVE 层面停止再启动；VM 详见 §1.6.1。
9. **CT 网络页不是 pending 网格、也不自动刷新**（§5.7），iOS 若统一用 pending 接口展示，netN 需自行解析。
10. **CT 主机名清空不是删除**，而是写回 `CT{vmid}`（§5.8.1）；CT DNS 两个字段总是一起提交（§5.8.2）。
11. **翻译坑**：`Attach`（「附件」fuzzy/错）、`keyctl`（「按键」错）、ID 映射相关全部 fuzzy、`unprivileged only`（「无特权」应为「仅无特权」）、DNS 编辑窗标题「编辑: 资源」。
