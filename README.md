# 白虎面板 AlwaysData 一键安装脚本

> ⭐ **如果对你有帮助，欢迎点个 Star 支持一下！**
> 👉 注册地址：[https://admin.alwaysdata.com/](https://admin.alwaysdata.com/)

SSH 一条命令在 **AlwaysData 免费主机** 装好白虎面板：下载、配置、站点切换、GitHub 备份全自动，不用进后台逐项设置。

---

## 📦 安装

先在 AlwaysData 后台开启 SSH 并加好 SSH 公钥（Remote access → SSH/SFTP → SSH keys），SSH 登录后执行：

```bash
bash <(curl -sL https://raw.githubusercontent.com/oyz8/AlwaysData-baihu/main/install.sh)
```

交互终端会先出菜单：

```
1) 全新安装（可选版本，旧数据备份到 www_backup_*）
2) 备份还原安装（可选版本，全新装 + 拉最新备份还原）
3) 从备份还原（不重装，只覆盖数据）
4) 升级（保留 data/configs，只换主程序）
5) 卸载
```

免交互用环境变量选模式：`INSTALL_MODE=fresh|restore|restore_only|upgrade|uninstall`，版本用 `BAIHU_VERSION=vX.Y.Z`。

脚本自动做完：下载白虎到 `~/www` → 装 mise → 抓默认管理员密码 → 生成备份 Deploy Key → 站点改 **User program** 并重启 → 健康检查 → 建「本机备份」任务（每天 04:00）。全新安装还会按免费版规格调好面板系统设置并生成通知 Token。

改站点一步可选自动（给 API Key，或给后台邮箱密码，密码不回显）或手动；免交互示例：

```bash
AD_API_KEY=你的APIKey BACKUP_REPO=你的owner/你的repo \
bash <(curl -sL https://raw.githubusercontent.com/oyz8/AlwaysData-baihu/main/install.sh)
```

都不给也能装，最后会打印手动步骤，补上后重跑同一条命令即可。

## 🔑 备份

备份走 GitHub Deploy Key（不用 `GH_TOKEN`、不用面板密码）：本机打包数据库+脚本+配置，git 推到你自己的备份仓库，保留最近 5 份（`KEEP_BACKUPS` 可改）。安装时问仓库（`owner/repo`，必须填，输 `s` 取消）和分支（回车=`main`，新名字自动新建；多台机共用一个仓库时每台用不同分支）。配置在 `~/.config/baihu-backup.env`（600）。

安装结束会打印公钥，加到备份仓库：

```
备份仓库 → Settings → Deploy keys → Add deploy key
Title: baihu-backup
Key:   （粘贴脚本打印的公钥）
☑ Allow write access
```

没自动建成的「本机备份」任务自己建一个：命令 `bash backup.sh`，规则 `0 0 4 * * *`。

**失败通知**：备份成功不通知、失败才通知，走面板「消息推送」（PushPlus、Telegram 等 16 种渠道，配好并启用即可，通知 Token 全新装时已自动生成；老安装没生成的，备份日志里会提示去生成）。`NOTIFY_MODE=off` 可关。

## ♻️ 还原

菜单选 2（或 `INSTALL_MODE=restore`）：先预检仓库可达且真有备份，再拉最新 `backup_*.zip` 还原（任务、脚本、设置全回来），还原后用原面板密码登录（忘了可用 `baihu resetpwd admin` 重置）。菜单 3 是不重装只还原数据。全新安装不还原旧备份。

Deploy Key 每台机一把；想共用就把旧机的 `~/.ssh/baihu_backup_ed25519` 拷到新机同路径，脚本会复用。

## 🔑 默认登录

用户名 `admin`，密码安装结束时打印（没抓到看 `tail ~/www/logs/baihu-init.log`）。

## ⚙️ 手动改站点（兜底）

https://admin.alwaysdata.com/site/ → 站点 **Edit** → Type 选 **User program**，Command 填 `./start.sh`，Working directory 填 `www` → **Submit** → **Restart**。

## 📁 目录

```
~/www/                      # 主程序、start.sh、backup.sh、configs/、data/、logs/
~/.config/baihu-backup.env  # 备份配置（600，勿提交）
~/.ssh/baihu_backup_ed25519 # 备份私钥（勿外传）
```

## ❗ 常见问题

* **面板打不开**：确认站点已 Restart，等 1~2 分钟；看 `~/www/logs/`。
* **备份推送失败**：多半公钥没加或没勾 Allow write access；手动跑 `bash ~/www/backup.sh` 看报错。改面板密码不影响备份。
* **备份成功没收到通知**：正常，成功不通知。失败也没收到时看任务日志里的提示（没生成 Token / 没启用渠道）。
* **升级**：重跑安装命令选「升级」，只换主程序，备份配置不动。
* **卸载**：重跑选「卸载」，删程序与数据，备份仓库里的备份不受影响。

## ⚖️ 免责声明

本项目仅供学习与研究使用。使用本脚本产生的任何后果由使用者自行承担，请遵守 AlwaysData 的相关服务条款。
