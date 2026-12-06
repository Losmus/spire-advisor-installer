# SpireAdvisor Installer

**中文** | [English](README.en.md)

一键命令行安装、更新与卸载脚本，用于快速部署 [YuuLuo/spire-advisor](https://github.com/YuuLuo/spire-advisor)（游戏内 AI 顾问与自动爬塔 Mod）及其配套模型 [YuuLuo/spirenet](https://github.com/YuuLuo/spirenet)。

无需克隆本仓库或上游源码，直接拉取官方 Release 预编译包并校验 SHA-256。

## 特性

- **零依赖**：Windows 仅使用系统自带 PowerShell 5.1；macOS / Linux 使用 POSIX `sh` + `curl`。
- **自动定位游戏目录**：Windows 自动读取 Steam 注册表与 `libraryfolders.vdf` 遍历多盘符库目录；macOS/Linux 检查默认 Steam 路径。
- **游戏版本强校验**：安装前核对 `release_info.json`（如 `v0.114.0`），不匹配时中止安装，避免版本错配导致闪退。
- **断点续传与 SHA-256 校验**：优先调用 `curl -C -` 断点续传，并从 Release 说明自动提取 SHA-256 校验文件完整性；支持 `-Mirror` 镜像前缀加速且不牺牲校验安全性。
- **按角色按需下载**：支持全 6 角色整合包（`all`），也支持只下载指定角色权重（如 `ironclad,silent`），大幅减少下载体积。
- **无破坏幂等更新与智能检测**：安装前校验本地 Mod 核心文件与版本号、核对权重 SHA-256。若文件缺损或有新版则自动修复/升级；若已是最新，交互模式下提供 `1/2/3` 菜单（保持现状 / 强制修复重装 / 卸载），零命令行基础也能直接操作。
- **自动双语提示**：根据系统语言自动切换中文 / 英文提示（也可用 `-Lang zh|en` 手动指定）。

---

## 快速使用

### Windows（PowerShell）

**一行命令安装（默认自动探测游戏目录并安装全 6 角色权重）：**

```powershell
irm https://raw.githubusercontent.com/Losmus/spire-advisor-installer/main/install.ps1 | iex
```

**常用带参数用法（先下载脚本或本地运行）：**

```powershell
# 只安装铁甲战士与静默猎手权重
.\install.ps1 -Roles ironclad,silent

# 使用 GitHub 下载镜像加速（仍会校验官方 SHA-256）
.\install.ps1 -Mirror "https://gh-proxy.com/"

# 手动指定游戏目录
.\install.ps1 -GameDir "G:\SteamLibrary\steamapps\common\Slay the Spire 2"

# 使用本地已下载好的离线包安装
.\install.ps1 -LocalAdvisorZip ".\SpireAdvisor-v1.7.4-STS2-v0.114.0.zip" -LocalWeightsPath ".\STS2-v0.114.0-A10-six-roles-1207ctrl-20261203.zip"

# 卸载 Mod（保留权重与配置；加 -PurgeData 可一并清理 %LOCALAPPDATA%\SpireAdvisor）
.\install.ps1 -Uninstall
```

### macOS / Linux

```sh
curl -fsSL https://raw.githubusercontent.com/Losmus/spire-advisor-installer/main/install.sh | sh
```

常用参数：`--game-dir`、`--roles ironclad,silent`、`--mirror <prefix>`、`--local-advisor-zip`、`--local-weights`、`--uninstall`、`--purge-data`。

---

## 参数说明（`install.ps1`）

| 参数 | 默认值 | 说明 |
|---|---|---|
| `-GameDir` | 自动探测 | 手动指定《杀戮尖塔2》安装目录 |
| `-ModelsDir` | `%LOCALAPPDATA%\SpireAdvisor\models` | 指定 `.pt` 模型存放目录 |
| `-Roles` | `all` | `all`、`none`（不装权重），或逗号分隔角色：`ironclad,silent,defect,regent,necrobinder,fool` |
| `-AdvisorTag` | `latest` | 指定 `spire-advisor` Release 标签（如 `v1.7.4`） |
| `-WeightsTag` | `latest` | 指定 `spirenet` Release 标签（如 `v2.2`） |
| `-Mirror` | 空 | 可选 GitHub 下载加速前缀（如 `https://gh-proxy.com/`） |
| `-LocalAdvisorZip` | 空 | 离线安装时指定本地 Mod 压缩包 |
| `-LocalWeightsPath` | 空 | 离线安装时指定本地权重压缩包、`.pt` 文件或目录 |
| `-Lang` | 自动检测 | 界面提示语言（`zh` 或 `en`） |
| `-Force` | `$false` | 强制重新下载并覆盖安装（即使已是最新版本） |
| `-SkipVersionCheck` | `$false` | 跳过 `release_info.json` 版本检查 |
| `-Uninstall` | `$false` | 卸载 `mods\SpireAdvisor` |
| `-PurgeData` | `$false` | 配合 `-Uninstall` 一并删除 `%LOCALAPPDATA%\SpireAdvisor` |
| `-Yes` | `$false` | 非交互模式（自动探测失败时直接报错） |

---

## 本地测试

运行离线冒烟测试（在临时目录模拟游戏安装、配置文件保留、版本拦截与卸载，不访问网络也不改动真实游戏目录）：

```powershell
powershell -ExecutionPolicy Bypass -File .\tests\test_install.ps1
```
