# 界面规则

所有新界面和改动都要遵守这里的规则。改动界面后，push 到 `dev` 或 `claude/*` 分支会自动跑截图巡检（见 README「CI 与产物」），截图推到 `ci-shots` 分支。

## 弹窗

### 确认类交互一律用居中的 alert

需要用户确认的操作（放弃填写、删除、回滚、电源操作、转模板、扩容、覆盖恢复、开启防火墙、忘记证书、删除服务器……）**一律用 `.alert`**（屏幕居中的系统对话框），**不要用 `.confirmationDialog`**：在 iOS 26 上它会变成锚在触发按钮上的气泡，位置随按钮漂移，容易被误认成菜单。

写法：

```swift
.alert("删除快照", isPresented: $confirming, presenting: target) { snapshot in
    Button("取消", role: .cancel) {}
    Button("删除“\(snapshot.name)”", role: .destructive) { … }
} message: { snapshot in
    Text("快照“\(snapshot.name)”将被永久删除，无法恢复。")
}
```

- **必须写出取消按钮**（`role: .cancel`）。`.alert` 不会像 `.confirmationDialog` 那样自动补一个取消。
- 只是告知、没有可选操作的（例如“该备份受保护，不能删除”），只放一个「好」，不放取消。
- 破坏性按钮用 `role: .destructive`，文案写清楚动作和对象（「删除“xxx”」「扩容到 32 GiB」），不要只写「确定」。
- 标题写成问题或动作名，`message` 写后果（不可撤销、会丢什么）。
- 放弃向导这类「取消」会和工具栏按钮同名的，取消按钮写「继续编辑」。

### 左滑删除

- 左滑「删除」之后要弹居中确认的，滑动按钮用普通按钮加 `.tint(.red)`，不要给它 `role: .destructive`：
  带这个角色时列表会在回答之前就把行拿掉，点「取消」后行可能就不见了（备份作业列表出过这个问题）。

```swift
.swipeActions(edge: .trailing, allowsFullSwipe: false) {
    Button("删除", systemImage: "trash") { deleteTarget = item }
        .tint(.red)
}
```

- 每个左滑删除都要有一条 UI 断言：左滑「删除」→ 确认框点「取消」→ 行数不变、这一行还完整显示
  （见 `App/UITests/SwipeDeleteTests.swift`，新列表照着加一条）。
- 快照、备份、存储内容三个列表还是 `role: .destructive` 的写法，2027-01 在 CI 模拟器上测过，取消后行都还在，
  暂不改；新写的按上面的写法。
- 确认框里的删除按钮照旧用 `role: .destructive`，长按菜单里的删除也照旧，它们不会先拿掉行。

### 什么时候还能用 confirmationDialog / Menu

只有「从几个并列动作里选一个」、本身不是确认的场合（例如官方模板行上的「下载 / 复制下载链接」）可以继续用锚定在行上的 `.confirmationDialog` 或 `Menu`。拿不准就用 alert。

### 错误提示

操作失败统一用 `.alert("操作未完成", …)` + 一个「好」。

## 截图巡检要求

- 新增的可点控件尽量加 `accessibilityIdentifier`（小写、短横线，如 `backup-now`），巡检截图会用它命名；没有标识符时退回用文字标签，难以分辨。
- 新页面要在演示模式（`-ChelateDemo`）下有 fixture 数据，否则巡检只能截到空页面。
- 新页面要加进 `App/UITests/TourTests.swift` 的页面清单，否则巡检不会走到。
