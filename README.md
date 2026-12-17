# eNSP Client Fix

一次性修复旧版 eNSP 的窗口拖动效果、剪贴板释放问题和 USG6000V 启动等待超时。修复后使用原来的 eNSP 快捷方式即可。

- **窗口拖动效果**：保留 Windows“拖动时显示窗口内容”的设置。
- **剪贴板释放**：读取文本失败时也释放剪贴板，避免其他软件持续无法复制粘贴。
- **USG6000V 启动等待**：遇到控制连接暂时超时时继续等待，避免 USG 在慢启动环境中被提前判定为启动失败。

## 窗口拖动效果对比

左侧为原版，右侧为修复后。

<p>
<img src="https://raw.githubusercontent.com/jeoor/ensp-client-fix/main/assets/window-drag-before.gif?v=5" alt="原版 eNSP：拖动窗口时只显示线框" width="50%"><img src="https://raw.githubusercontent.com/jeoor/ensp-client-fix/main/assets/window-drag-after.gif?v=5" alt="修复后：拖动时完整显示窗口内容" width="50%">
</p>

## 快速使用

1. 从 [Releases](https://github.com/jeoor/ensp-client-fix/releases) 下载压缩包并完整解压，保存实验、退出 eNSP。
2. 双击 **检查.bat** 查看状态，双击 **修复.bat** 应用修复；需要还原时，双击 **还原.bat**。
3. 修复执行一次即可；写程序目录时会请求 Windows 管理员权限。
4. 保留工具目录下的 backups/，供还原使用。

窗口会明确显示“检查完成”“修复成功”或“还原成功”，并分别列出窗口拖动、剪贴板和 USG 启动等待的状态。重复操作时会提示“无需修复”或“无需还原”；失败时会显示原因。

也可以使用 Windows 自带的 PowerShell：

~~~powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File ".\Repair-eNSP.ps1" -Mode Check
powershell.exe -NoProfile -ExecutionPolicy Bypass -File ".\Repair-eNSP.ps1" -Mode Apply
powershell.exe -NoProfile -ExecutionPolicy Bypass -File ".\Repair-eNSP.ps1" -Mode Restore
~~~

默认操作三项修复。单独处理一项时，使用 -Fix：

~~~powershell
.\Repair-eNSP.ps1 -Mode Apply -Fix Clipboard
.\Repair-eNSP.ps1 -Mode Restore -Fix Clipboard
.\Repair-eNSP.ps1 -Mode Apply -Fix VisualEffects
.\Repair-eNSP.ps1 -Mode Apply -Fix USGBootWait
~~~

脚本自动读取安装信息和桌面快捷方式。无法定位或存在多个安装时，指定程序或安装目录：

~~~powershell
.\Repair-eNSP.ps1 -Mode Apply -EnspPath 'E:\教学 软件\eNSP'
~~~

## USG6000V 启动等待修复

VirtualBox 在 Hyper-V 或 WSL2 开启时会通过 Windows Hypervisor Platform 运行，USG6000V 首次启动可能很慢。eNSP 在配置上传后等待控制连接；如果收到一次 WSAETIMEDOUT（10060），原分支会立刻把 USG 标记为启动失败。

此修复只在启动阶段收到 10060 时重新加载控制 socket 句柄并返回 `recv` 继续等待。其他错误仍按原逻辑标记启动失败（该错误分支不再额外写入原来的超时日志），正常数据、连接关闭和停止状态保持原逻辑。修复不会加快 USG 本身启动；在 WHP 环境中首次启动仍可能需要数分钟，期间不要关闭 eNSP 或设备窗口。

补丁区覆盖了原代码中的两个绝对地址。本次修复同时清除 PE 重定位表中的对应条目，避免 Windows ASLR 重定位后在运行时改写修补字节。旧版 `v0.2.0-beta.1` 留下的 USG 补丁可被识别为旧版异常状态，可直接执行修复升级，或还原回原版。

当前支持经过核对的 **eNSP 1.3.00.100 USG 插件**，`NGFW_Plugin.dll` 大小为 393,216 字节。

| 状态 | SHA256 |
|---|---|
| 原版 | a71b488ed31c038aae39863d47f253de8c7c46c2881f52d7868a83809defa14a |
| USG 启动等待修复 | 0b174104d2404a512225331fab3f1a172ea818868ab5f65439ab65fc09ac37ed |

修改范围为 `NGFW_Plugin.dll` 偏移 `0x620F` 至 `0x623D` 的 47 字节启动错误分支，并清除文件偏移 `0x5935A` 处对应 `0x6217`、`0x621D` 的重定位项。应用前检查完整文件哈希、原始字节、相邻标记和重定位项，写入时取得独占句柄，写后再次核对完整哈希；写入失败时恢复原字节。

已在 Windows 11、VirtualBox 7.2.22、Hyper-V 开启、WHP 后端和 eNSP 1.3.00.100 下验证：USG6000V 在原始 **1 个 vCPU、800 MB 内存**的虚拟机配置下完成启动并进入命令行，eNSP_VBoxServer 未再崩溃。旧版补丁缺少重定位清理，ASLR 加载后可能崩溃。脚本只修改插件，不修改 VirtualBox 配置；如果之前手动改过 USG 快照的 CPU 或内存，请先恢复为原始配置再测试。

## 支持范围

使用 Windows PowerShell 5.1 和系统自带 .NET。验证环境及覆盖项目见下表。

当前支持经过核对的 **eNSP 1.3.00.100** 客户端，文件大小为 3,547,136 字节。版本号相同但文件哈希不同也会拒绝修改。

| 状态 | SHA256 |
|---|---|
| 原版 | e2cdd4c77eaca23fbc84c9e466e6847988cc42a349df3ede0b65c1c1f8080b7e |
| 窗口拖动修复 | 8bf1ad0d35310905020b20f0ffef419e34f685c90666162de762006df176d20f |
| 剪贴板修复 | e567ddfabd65000b440211dd5e5a3b149b36e766c7619daaf0fdcd0ea65e230b |
| 两项均修复 | 50e64999d0f3e9937fb8131066dd22615eda90c64b7bbdd64d5b4b937d2e4ed7 |

## 修改原理

| 修复 | 文件偏移 | 字节修改 | 作用 |
|---|---|---|---|
| 窗口拖动 | 0x3BE2B | 74 → EB | 跳过启动时关闭完整窗口拖动的调用 |
| 剪贴板 | 0xD5A90 | B6 → 7A | 读取文本失败后，先执行 CloseClipboard 再返回 |

剪贴板缺陷位于文本粘贴路径：OpenClipboard 成功后，如果 GetClipboardData(CF_TEXT) 返回空句柄，原分支直接退出，跳过 CloseClipboard。复制图片、文件等内容后粘贴，可能触发这个分支。

修改前检查完整文件哈希和周围指令，写入时获取独占句柄，写后再次核对完整哈希。失败时尝试恢复原字节并校验。三项修复可以分别应用和还原。

## 备份与还原

首次修复会在工具目录的 backups/ 下保存经过校验的原版文件，按电脑和安装路径分开存放。
还原时使用同一份工具并保留对应备份。单独还原一项时保留另一项的状态。

## 开发验证

| 环境 | 验证项目 |
|---|---|
| Actions：Windows Server 2022 x64 | 脚本语法、未知文件拒绝、发布包和三个 BAT |
| Actions：Windows Server 2025 x64 | 脚本语法、未知文件拒绝、发布包和三个 BAT |
| 本机：Windows 11 x64 | 真实文件的 12 种修补组合、还原、备份及独占锁、隔离剪贴板对照 |
| 本机：Windows 11 x64 + VirtualBox 7.2.22 | USG 插件完整修补闭环、重定位与旧版升级测试，以及真实 USG6000V 启动（1 vCPU / 800 MB） |

USG6000V 插件修复的语法、未知文件拒绝、修补、还原和解码跳转目标测试：

~~~powershell
.\tests\Test-USGRepair.ps1 -OriginalFile '完整路径\eNSP_Client.original.exe' -OriginalPluginFile '完整路径\NGFW_Plugin.dll'
~~~

测试使用临时副本，覆盖只读检查、重复执行、备份损坏、文件占用拒绝、PE 重定位清理以及旧版异常补丁升级。

以下测试脚本位于仓库源码的 tests/ 目录。

~~~powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File ".\tests\Test-Repair.ps1"
~~~

默认测试语法和未知文件拒绝机制。使用本机原版文件可运行完整测试：

~~~powershell
.\tests\Test-Repair.ps1 -OriginalFile '完整路径\eNSP_Client.original.exe'
~~~

完整测试覆盖四种文件状态与三种修复选择、重复执行、只读检查、损坏备份和文件占用，并解码实际跳转目标，验证剪贴板读取失败路径会到达 CloseClipboard。

测试使用临时副本。

在管理员 Windows PowerShell 5.1 中，可以运行隔离剪贴板对照测试：

~~~powershell
.\tests\Test-ClipboardFailure.ps1 -EnspPath '完整路径\eNSP_Client.exe'
~~~

它从本机客户端提取目标函数，在独立窗口站中执行原版和修补后的失败分支，并调用真实 Windows 剪贴板 API。已验证原分支会阻止其他线程访问剪贴板，修补分支会正常释放；打开剪贴板失败时也保持正确行为。

当前验证覆盖文件修补和目标函数失败路径，完整 GUI 使用场景仍待复测。

## 来源与许可

窗口拖动修补原理参考 [Yish：禁止华为 ENSP 启动时关闭 Windows 窗口动画](https://cmxz.top/2541/)。
剪贴板释放缺陷由本项目对客户端粘贴路径的反汇编定位。Windows 剪贴板调用约定见 [Microsoft：OpenClipboard](https://learn.microsoft.com/en-us/windows/win32/api/winuser/nf-winuser-openclipboard)。

脚本采用 [MIT License](LICENSE)。项目仅分发脚本、BAT 入口、测试和文档；eNSP 程序文件由使用者自行安装。
