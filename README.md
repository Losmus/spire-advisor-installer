# SpireAdvisor Installer

**中文** | [English](README.en.md)

一键命令行安装、更新与卸载脚本，用于快速部署 [YuuLuo/spire-advisor](https://github.com/YuuLuo/spire-advisor)（游戏内 AI 顾问与自动爬塔 Mod）及其配套模型 [YuuLuo/spirenet](https://github.com/YuuLuo/spirenet)。

无需克隆本仓库或上游源码，直接拉取官方 Release 预编译包并校验 SHA-256。

## 特性

- **零依赖**：Windows 仅使用系统自带 PowerShell 5.1；macOS / Linux 使用 POSIX `sh` + `curl`。
- **自动定位游戏目录**：Windows 自动读取 Steam 注册表与 `libraryfolders.vdf` 遍历多盘符库目录；macOS/Linux（含 Flatpak / Steam Deck）同样自动解析 `libraryfolders.vdf`。
- **游戏版本强校验**：安装前核对 `release_info.json`（如 `v0.115.0`），不匹配时中止安装，避免版本错配导致闪退。
- **RSA 签名校验与多镜像容灾**：安装前使用内置 RSA-2048 公钥验证 `checksums.json` / `checksums.json.sig` 签名，再核对每个下载资产的 SHA-256；根据系统区域自动在 Hugging Face 官方源与 `hf-mirror.com` 之间选择最优顺序，缺失或哈希不一致时自动回退 GitHub 原地址及内置加速镜像（`gh-proxy.com` / `v4.gh-proxy.org` / `ghfast.top` / `ghproxy.net`），支持断点续传。
- **按角色按需下载**：支持全 6 角色整合包（`all`），也支持只下载指定角色权重（如 `ironclad,silent`），升级时自动清理同角色旧版 `.pt` 与过期缓存包。
- **无破坏幂等更新与智能检测**：安装前校验本地 Mod 核心文件、版本号与权重 SHA-256。升级时先进行进程占用/DLL 锁检测并采用原子重命名替换以保护 `SpireAdvisor.config.json`；若已是最新，交互模式下提供 `1-5` 菜单（保持现状 / 强制修复重装 / 移动模型目录 / 仅卸载模型 / 卸载 SpireAdvisor），并支持选择模型安装位置（默认用户目录 / 游戏 Mod 目录 / 自定义目录）。
- **本地离线包自动识别**：交互模式下会自动扫描脚本同目录的 `.zip`（通过内部索引区分 Mod 包与模型包）和 `.pt` 文件，检测到后提示选择「使用本地文件安装（跳过下载）」或「仍从远程下载」。
- **自动双语提示**：根据系统语言自动切换中文 / 英文提示（也可用 `-lang zh|en` 手动指定）。
- **纯小写参数**：所有命令行参数统一为纯小写，无需区分大小写。

---

## 快速使用

### 推荐方式：从 Releases 下载独立压缩包（适合普通玩家 / 手机端转发）

前往 [GitHub Releases](https://github.com/Losmus/spire-advisor-installer/releases) 选择对应语言压缩包下载并**完整解压**：

- **Windows 简体中文版**：`SpireAdvisor-Installer-Windows-简体中文.zip`（内含 `安装或更新.bat`、`卸载.bat`、`install.ps1`、`使用说明.txt`）
- **Windows English**：`SpireAdvisor-Installer-Windows-English.zip`
- **macOS / Linux 简体中文版**：`SpireAdvisor-Installer-macOS-Linux-简体中文.zip`
- **macOS / Linux English**：`SpireAdvisor-Installer-macOS-Linux-English.zip`

解压后直接双击「`安装或更新.bat`」即可运行，无需单独拉取 `install.ps1`。

### Windows（双击 `install.bat` 或 PowerShell）

**双击运行 `install.bat`**：若同目录存在 `install.ps1` 则直接本地调用，否则仅从官方 GitHub 源拉取 `install.ps1`（不使用第三方反代执行脚本，也不无条件请求管理员权限）。

**一行命令安装（默认自动探测游戏目录并安装全 6 角色权重）：**

```powershell
irm https://raw.githubusercontent.com/Losmus/spire-advisor-installer/main/install.ps1 | iex
```

**常用带参数用法（先下载脚本或本地运行）：**

```powershell
# 只安装铁甲战士与静默猎手权重
.\install.ps1 -roles ironclad,silent

# 使用指定的 GitHub 下载镜像加速（未指定时直连失败会自动切换内置镜像）
.\install.ps1 -mirror "https://gh-proxy.com/"

# 手动指定游戏目录
.\install.ps1 -gamedir "G:\SteamLibrary\steamapps\common\Slay the Spire 2"

# 使用本地已下载好的离线包安装（也可直接把原版 .zip / .pt 放到脚本同目录后运行，自动提示识别）
.\install.ps1 -localadvisorzip ".\SpireAdvisor-v1.9.0-STS2-v0.115.0.zip" -localweightspath ".\STS2-v0.114.0-A10-six-roles-1207ctrl-20261203.zip"

# 卸载 Mod（保留权重与配置；加 -purgedata 可一并清理 %LOCALAPPDATA%\SpireAdvisor）
.\install.ps1 -uninstall
```

### macOS / Linux

```sh
curl -fsSL https://raw.githubusercontent.com/Losmus/spire-advisor-installer/main/install.sh | sh
```

常用参数（与 `install.ps1` 保持一致，双横杠形式）：`--gamedir`、`--roles ironclad,silent`、`--mirror <prefix>`、`--localadvisorzip`、`--localweightspath`、`--uninstall`、`--purgedata`。

---

## 参数说明（`install.ps1` 使用 `-参数`，`install.sh` 使用 `--参数`）

| 参数 | 默认值 | 说明 |
|---|---|---|
| `-gamedir` | 自动探测 | 手动指定《杀戮尖塔2》安装目录 |
| `-modelsdir` | `%LOCALAPPDATA%\SpireAdvisor\models` | 指定 `.pt` 模型存放目录 |
| `-roles` | `all` | `all`、`none`（不装权重），或逗号分隔角色：`ironclad,silent,defect,regent,necrobinder,fool` |
| `-advisortag` | `latest` | 指定 `spire-advisor` Release 标签（如 `v1.9.0`） |
| `-weightstag` | `latest` | 指定 `spirenet` Release 标签（如 `v2.2`） |
| `-mirror` | 自动容灾 | 指定 GitHub 下载镜像前缀（留空时直连失败会自动切换内置镜像） |
| `-localadvisorzip` | 空 | 离线安装时指定本地 Mod 压缩包 |
| `-localweightspath` | 空 | 离线安装时指定本地权重压缩包、`.pt` 文件或目录 |
| `-lang` | 自动检测 | 界面提示语言（`zh` 或 `en`） |
| `-force` | `$false` | 强制重新下载并覆盖安装（即使已是最新版本） |
| `-skipversioncheck` | `$false` | 跳过 `release_info.json` 版本检查 |
| `-uninstall` | `$false` | 卸载 `mods\SpireAdvisor` |
| `-purgedata` | `$false` | 配合 `-uninstall` 一并删除 `%LOCALAPPDATA%\SpireAdvisor` |
| `-yes` | `$false` | 非交互模式（自动探测失败时直接报错） |

---

## 本地测试

运行离线冒烟测试（在临时目录模拟游戏安装、配置文件保留、版本拦截与卸载，不访问网络也不改动真实游戏目录）：

```powershell
powershell -ExecutionPolicy Bypass -File .\tests\test_install.ps1
```

macOS / Linux 离线冒烟测试：

```sh
sh ./tests/test_install.sh
```
