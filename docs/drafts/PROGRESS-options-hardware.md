# 进度备忘：VM/CT 选项页与完整硬件页（WIP，暂停于 2026-12-02）

分支：claude/project-thread-il5nxd（基于 dev @ d9197ff，#7 合并提交）。未合入 dev。

## 已完成
- 确认 dev 已含 #6/#7，可直接在此分支开发。
- 本地 PVEKit 构建：`dockerd &` 后 `docker run --rm -v $PWD/Packages/PVEKit:/pkg -w /pkg swift:6.2-noble bash -c "swift build && swift test"`（与 CI 同镜像，114 测试通过）。
- PVEKit：`Models/ConfigPatch.swift`
  - `PropertyList`：保留未知键与顺序的属性串编辑（改 net0/scsi0 单项不丢其他键）。
  - `ConfigPatch`：set / delete / revert / digest，稳定参数顺序。
  - `GuestConfigUpdate` + `PVEClient.updateConfig(_:_:mode:)`：PUT（同步）或 VM 的 POST（异步，返回 UPID）。
  - 尚无单元测试。
- 字段清单草稿：`docs/drafts/options-hardware-fields.wip.md`（未完成）。已写完：§0 来源、§1 通用机制（pending、revert、编辑窗、何时 pending、权限）、§2 VM 选项面板全部条目、§3 VM 硬件面板的前半（行总表、显示规则、内存编辑器起头）。
  源码 commit：pve-manager e5ac6d6f3d47、proxmox-widget-toolkit 9aa9f1f9d054、qemu-server 2f13e34784c5、pve-container 44a1c931b6e6、proxmox-i18n 74bec9a5d8eb。

## 下一步
1. 续写字段清单：§3 VM 硬件剩余编辑器（处理器、BIOS/显示/机型/SCSI 控制器、HDEdit 编辑与新增、HDMove、HDResize、HDReassign、CDEdit、NetworkEdit、USB/串口/音频/RNG/EFI/TPM、unused 重新挂载/删除、PCI 只读），§4 CT 选项，§5 CT 资源（rootfs/mp、MPEdit、move_volume）、网络、DNS，§6 建议取舍与不一致项。完成后移到 docs/options-hardware-fields.md，给协调线程简短回报（规模、需用户拍板的取舍）。
2. 合并最新 dev，确认巡检线已落地的规则（确认类交互一律居中 alert）与 CI 截图回传孤儿分支。
3. PVEKit：ConfigPatch/PropertyList 单测；VM/CT 选项模型（读 pending→行模型→patch）；硬件设备模型与各编辑器的 patch 生成 + 单测。
4. App：GuestDetailView「更多」加「选项」入口；HardwareView 扩成完整硬件页（添加菜单、各编辑器 sheet、pending 徽标、还原）；不可逆操作（删磁盘/网卡等）始终用居中 alert 确认。
5. 演示数据 + XCUITest：每页、每编辑器每步每个按钮点前点后截图，含取消/确认路径；CI 截图逐张查。
6. VERSION 改 0.4；测试与截图都过后 `git merge --no-ff` 合回 dev 并 push。不碰 main/tag/Release。
