# 白虎面板 AlwaysData 一键安装脚本

> ⭐ **如果对你有帮助，欢迎点个 Star 支持一下！**
> 👉 注册地址：[https://admin.alwaysdata.com/](https://admin.alwaysdata.com/)

一键在 **AlwaysData 免费主机** 部署白虎面板：SSH 里一条命令跑完下载、配置、站点切换和 GitHub 备份（Deploy Key），不用再进后台逐项设置。

---

## ✨ 项目特性

* 🚀 SSH 一条命令装完（免交互，环境变量驱动）
* 🔐 自动获取默认管理员密码
* 🌐 站点自动改成 User program 并重启（API Key / 后台密码二选一自动完成）
* 📦 内置 SQLite，开箱即用
* 🔑 备份改走 GitHub Deploy Key，不再用 `GH_TOKEN`，面板里不用填一堆 `GH_*` 变量
* 🧹 重跑即升级：保留 `data/` 和 `configs/`，只换主程序
* 🛠️ 自动装好 mise（面板「语言依赖」要用），全新装后按免费版规格自动调好面板系统设置并生成通知 Token
* 🔔 备份失败自动通知：走面板自己的消息推送（PushPlus、Telegram 等 16 种渠道），成功不打扰

---

## 📦 安装方式

先在 AlwaysData 后台开启 SSH 并加好你的 SSH 公钥（Remote access → SSH/SFTP → SSH keys），然后 SSH 登录执行：

```bash
bash <(curl -sL https://raw.githubusercontent.com/oyz8/AlwaysData-baihu/main/install.sh)
```

脚本是公用的，**备份仓库每人不同**：先问是否开启自动备份，开启后让你输入你自己的仓库（`owner/repo`，必须填，输入 `s` 才取消备份），再问备份分支（回车用 `main`，填新名字会自动新建）。

交互终端里运行会先出菜单：

```
1) 全新安装（可选版本，旧数据会备份到 www_backup_* 目录）
2) 备份还原安装（可选版本，全新装 + 从备份仓库拉最新备份还原）
3) 从备份还原（不重装，只把备份数据覆盖到现有安装）
4) 升级（保留 data/configs，只换主程序）
5) 卸载（删除面板程序与数据）
```

没装过时 3/4/5 不可用。选「全新安装」或「备份还原安装」时还会列出最近几个白虎版本让你挑（回车=最新版，选 0 手动输入版本号）。全新安装不还原旧备份（还原走 2 或 3）；选 2 时会先预检：确认覆盖、验证备份仓库可达且真有备份，都过了才下载安装，预检不过不改动现有安装。装完主程序后会问是否开启自动备份，开启才继续问备份仓库、生成 Deploy Key 并验证仓库可达（不可达会停下来让你先加公钥，回车只重试验证）。改站点那步会问自动修改还是手动操作，选自动才询问后台邮箱/密码（密码不回显）。免交互时用环境变量选模式：`INSTALL_MODE=fresh|restore|restore_only|upgrade|uninstall`，版本用 `BAIHU_VERSION=vX.Y.Z` 指定。

想免交互一次跑完，也可以把参数带在命令里：

```bash
# 有 API Key（Profile → Tokens 生成，需先开 2FA）时，站点也自动改好
AD_API_KEY=你的APIKey BACKUP_REPO=你的owner/你的repo \
bash <(curl -sL https://raw.githubusercontent.com/oyz8/AlwaysData-baihu/main/install.sh)

# 没有 API Key 时，用后台邮箱密码自动改站点
AD_ADMIN_EMAIL=you@example.com AD_ADMIN_PASSWORD=你的后台密码 BACKUP_REPO=你的owner/你的repo \
bash <(curl -sL https://raw.githubusercontent.com/oyz8/AlwaysData-baihu/main/install.sh)
```

两个都不给也能装，最后会打印手动改站点的步骤，补上后再重跑同一条命令即可自动完成。

脚本会依次做完：

1. 下载最新版白虎面板到 `~/www`，生成 `configs/config.ini` 和 `start.sh`（启动时把 AlwaysData 分配的 `PORT` 同步进配置）
2. 自动装好 mise 到 `~/.local/bin`（面板「语言依赖」要用；`MISE_INSTALL=0` 可关）
3. 首次启动抓取默认管理员密码
4. 生成备份用 Deploy Key（`~/.ssh/baihu_backup_ed25519`），写好 `backup.sh` 和 `~/.config/baihu-backup.env`
5. 把站点改成 **User program**（Command `./start.sh`，Working directory `www`）并重启
6. 健康检查 `https://你的用户名.alwaysdata.net`
7. 站点自动配置成功且填了备份仓库时，自动在面板里建好「本机备份」定时任务（每天 04:00）
8. 全新安装时按免费版规格（256MB 内存 / 0.25 CPU）自动调好面板系统设置，并自动生成通知 Token（`BAIHU_TUNE_SETTINGS=0` / `BAIHU_NOTIFY_TOKEN=0` 可关；还原/升级不动已有设置）

## 🔑 备份（Deploy Key）

安装结束会打印一把公钥。把它加到备份仓库：

```
备份仓库 → Settings → Deploy keys → Add deploy key
Title: baihu-backup
Key:   （粘贴脚本打印的公钥）
☑ Allow write access
```

站点自动配置成功时，脚本已经帮你在面板建好「本机备份」任务；没自动建成的（手动改站点的情况），自己建一个：

```
名称: 本机备份
命令: bash backup.sh
定时规则: 0 0 4 * * *   （每天 04:00）
```

`backup.sh` 用 Deploy Key 通过 git 推送到备份仓库（保留最近 5 份，可用 `KEEP_BACKUPS` 改），并更新仓库 README。备份分支默认 `main`，安装时可以现场填别的分支名（不存在会自动新建），免交互用 `BACKUP_BRANCH=分支名` 指定；多台机共用一个备份仓库时，建议每台机用不同分支，互不覆盖。配置都在 `~/.config/baihu-backup.env`（权限 600）：

* **本机快照（免账号密码）**：直接在本机打包数据库（sqlite 在线快照）+ 脚本 + 配置，不登录面板，备份配置里不保存任何面板凭据，改面板账号密码也不影响备份。

恢复：面板原生 zip 可在面板系统设置里恢复或用 `baihu restore` 命令；本机快照 zip（含 `baihu.db`）由 `install.sh` 还原时自动识别并解包覆盖，不用手动处理。

备份用浅克隆拉仓库，仓库历史再大也不会把免费版磁盘配额撑爆。

### 🔔 备份失败通知

备份**成功不通知，只有失败才通知**。通知走面板自己的「消息推送」：在面板里配好渠道（PushPlus、Telegram、钉钉、企业微信、飞书等）并启用，失败时就会收到带面板地址和失败原因的消息。通知 Token 全新安装时脚本会自动生成；老安装没生成的话，备份任务日志里会打印提示，去面板「消息推送 > 脚本」点「生成 Token」即可。`NOTIFY_MODE=off` 可关通知。

## ♻️ 从备份仓库直接还原安装

换新账号/新主机时，不用从零配：菜单选「2) 备份还原安装」（或免交互 `INSTALL_MODE=restore`），脚本会先预检备份仓库可达且真有备份，再用 Deploy Key 拉取仓库里最新的 `backup_*.zip` 并还原（任务、脚本、环境变量、设置全回来），然后照常建好备份任务。全新安装（菜单 1）不还原旧备份。

```bash
INSTALL_MODE=restore BACKUP_REPO=你的owner/你的repo bash install.sh  # 还原安装
INSTALL_MODE=restore_only BACKUP_REPO=... bash install.sh            # 不重装，只还原数据
RESTORE_BACKUP=1 BACKUP_REPO=... bash install.sh                     # 已有数据时强制覆盖还原
```

注意：Deploy Key 每台机一把、互不通用（私钥只在那台机上，可单独吊销）。全新账号第一次装时，新生成的公钥还没进备份仓库，脚本会停下来打印公钥等你加好（Settings → Deploy keys，勾 Allow write access），按回车后当场重试还原，一次跑完；非交互运行时则降级全新安装，加好公钥重跑即可。还原后是原面板的账号密码（忘了可用 `baihu resetpwd admin` 重置）。备份走本机快照，不需要面板密码，脚本不再询问原密码。想多台机共用一把钥匙也可以：装之前把旧机的 `~/.ssh/baihu_backup_ed25519` 拷到新机同路径，脚本会直接复用。

## 🔑 默认登录信息

安装完成后终端会显示：

```
用户名: admin
密码:   自动生成（脚本输出）
```

没抓到密码时看日志：`tail ~/www/logs/baihu-init.log`

## ⚙️ 手动改站点（兜底）

没给 API Key / 后台密码时，手动一次即可：

1. 打开 https://admin.alwaysdata.com/site/ → 站点 **Edit**
2. Type 选 **User program**，Command 填 `./start.sh`，Working directory 填 `www`
3. **Submit** 保存，再点 **Restart**

## 📁 目录说明

```
~/www/
├── baihu            # 主程序
├── start.sh         # 启动包装（同步 PORT 到配置）
├── backup.sh        # Deploy Key 备份脚本
├── configs/config.ini
├── data/            # 数据库、脚本、备份
└── logs/
~/.config/baihu-backup.env   # 备份配置（600，勿提交）
~/.ssh/baihu_backup_ed25519  # 备份 Deploy Key 私钥（勿外传）
```

## ❗ 常见问题

* **面板打不开**：确认站点已 Restart，等 1~2 分钟；看 `~/www/logs/`。
* **备份推送失败**：多半是公钥没加到备份仓库或没勾 Allow write access；手动跑一次 `bash ~/www/backup.sh` 看报错。
* **改了面板密码后备份失败**：备份走本机快照，不需要面板账号密码，改密码不影响备份；若仍失败看任务日志里的报错（多半是 Deploy Key 或仓库问题）。
* **备份成功没收到通知**：正常，成功不通知、只有失败才通知。失败也没收到时看任务日志：没生成通知 Token 或没启用渠道时日志里会打印提示，照提示去面板「消息推送」里生成 Token / 启用渠道。
* **升级面板**：重跑安装命令选「升级」即可，只换主程序、不动本地数据，备份配置沿用已有（不询问不改动）；最后选自动重启（输后台邮箱密码）或手动去后台点 Restart（免交互用 `INSTALL_MODE=upgrade`，全新装 `INSTALL_MODE=fresh`）。
* **卸载面板**：重跑安装命令选「卸载」（或 `INSTALL_MODE=uninstall`），会删程序与数据并提示把站点 Type 改回 PHP；备份仓库里的备份不受影响。

## ⭐ 支持项目

点个 **Star ⭐** 就是最大的支持！

## ⚖️ 免责声明

本项目仅供学习与研究使用。使用本脚本产生的任何后果由使用者自行承担，请遵守 AlwaysData 的相关服务条款。
