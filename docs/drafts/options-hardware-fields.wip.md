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
- CT：`lxc/Options.js`、`lxc/FeaturesEdit.js`、`lxc/EnvEdit.js`、`lxc/Resources.js`、`lxc/MemoryEdit.js`、`lxc/CPUEdit.js`、`lxc/MPEdit.js`、`lxc/MPResize.js`、`lxc/DeviceEdit.js`、`lxc/Network.js`、`lxc/DNS.js`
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

刷新周期：VM 选项 / 硬件 / CT 选项 / DNS 每 **5 s**；CT 资源每 **2 s**（`interval: 2000`）。CT 网络面板**不是** pending 网格（见 §6）。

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

