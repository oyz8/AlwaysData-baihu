#!/bin/bash
set -u

###########################################
#  白虎面板 GitHub 备份脚本（Deploy Key 版）
#  alwaysdata 容器 / 任意 Linux 均可
#
#  备份方式：本机快照（免面板账号密码，不登录面板）
#    直接在本机打包：sqlite 在线快照 + 脚本目录 + 配置，
#    install.sh 还原时按 zip 内含 baihu.db 识别这种格式。
#    面板运行时也能安全快照（sqlite backup API）。
#    （白虎没有 CLI 备份、内部接口也不生成备份、OpenAPI 令牌不被 /api/v1 认）
#
#  配置来源（优先级：环境变量 > 配置文件）：
#    配置文件默认 ~/.config/baihu-backup.env（install.sh 生成，chmod 600）
#    BACKUP_REPO_SSH  git@github.com:OWNER/REPO.git（或 SSH 别名地址）
#    BACKUP_BRANCH    备份分支，默认 main（不存在时首次备份自动新建）
#    KEEP_BACKUPS     默认 5
#    通知：优先走白虎面板自己的消息推送（面板里配好渠道并生成 Token 后自动生效，
#          脚本从数据库读 notify_token 和启用中的渠道，不用另填）；
#          面板没配通知就不发（NOTIFY_MODE=off 可关）。
#          NOTIFY_MODE=off 可关通知；NOTIFY_TOKEN/NOTIFY_CHANNEL_ID 可手动指定。
###########################################

CONFIG_FILE="${BAIHU_BACKUP_CONFIG:-$HOME/.config/baihu-backup.env}"
# shellcheck disable=SC1090
[ -f "$CONFIG_FILE" ] && . "$CONFIG_FILE"

BAIHU_USER=$(whoami)
WORK_DIR="${BAIHU_DIR:-/home/${BAIHU_USER}/www}"
cd "$WORK_DIR" || { echo "[ERROR] 工作目录不存在: $WORK_DIR" >&2; exit 1; }

BACKUP_BRANCH="${BACKUP_BRANCH:-main}"
KEEP="${KEEP_BACKUPS:-5}"
REPO_DIR="${BACKUP_WORKDIR:-$HOME/baihu-backup-repo}"
SSH_KEY="${BACKUP_SSH_KEY:-$HOME/.ssh/baihu_backup_ed25519}"
export GIT_SSH_COMMAND="ssh -i $SSH_KEY -o IdentitiesOnly=yes -o StrictHostKeyChecking=accept-new"

panel_label() {
    # 通知里标明是哪个面板发的：面板标题（数据库里读）+ 面板地址
    local t
    t=$(python3 - "$WORK_DIR/data/baihu.db" <<'PYEOF' 2>/dev/null
import sqlite3, sys
try:
    c = sqlite3.connect(f"file:{sys.argv[1]}?mode=ro", uri=True)
    r = c.execute("select value from baihu_settings where section='site' and key='title'").fetchone()
    print(r[0] if r and r[0] else "")
except Exception:
    print("")
PYEOF
)
    echo "${t:-白虎面板} https://$(whoami).alwaysdata.net"
}

notify_panel() {
    # 走面板自己的消息推送：POST /api/v1/notify/send（notify-token 头鉴权）
    # token 和渠道默认从 baihu.db 读（面板「消息推送」页生成 Token 后自动生效），
    # 也可用 NOTIFY_TOKEN / NOTIFY_CHANNEL_ID / BH_NOTIFY_TOKEN 覆盖。
    local token="${NOTIFY_TOKEN:-${BH_NOTIFY_TOKEN:-}}" channels="${NOTIFY_CHANNEL_ID:-}" channel_total=0
    if [ -z "$token" ] || [ -z "$channels" ]; then
        local db_info
        db_info=$(python3 - "$WORK_DIR/data/baihu.db" <<'PYEOF' 2>/dev/null
import sqlite3, sys
try:
    c = sqlite3.connect(f"file:{sys.argv[1]}?mode=ro", uri=True)
    tok = c.execute("select value from baihu_settings where section='notify' and key='notify_token'").fetchone()
    rows = c.execute("select id, enabled from baihu_notify_ways order by created_at").fetchall()
    # enabled 可能是 1 / '1' / 'true' / NULL（默认开），只有 0/'0'/'false' 算关
    ids = [r[0] for r in rows if r[1] not in (0, '0', 'false', 'False', False)]
    print((tok[0] if tok else "") + "|" + ",".join(ids) + "|" + str(len(rows)))
except Exception:
    print("||0")
PYEOF
)
        [ -z "$token" ] && token="${db_info%%|*}"
        if [ -z "$channels" ]; then
            local _rest="${db_info#*|}"
            channels="${_rest%%|*}"
            channel_total="${_rest#*|}"
        fi
    fi
    if [ -z "$token" ]; then
        echo "[提示] 面板还没生成通知 Token，这次备份通知发不出去。请到面板「消息推送 > 脚本」里点「生成 Token」，以后备份完成就能收到通知。"
        return 1
    fi
    if [ -z "$channels" ]; then
        if [ "${channel_total:-0}" != "0" ]; then
            echo "[提示] 面板「消息推送」里有通知渠道但都没启用，这次备份通知发不出去。把渠道启用后就能收到。"
        else
            echo "[提示] 面板「消息推送」里还没有配任何通知渠道，这次备份通知发不出去。配好渠道（如 PushPlus、Telegram）并启用后就能收到。"
        fi
        return 1
    fi
    local port
    port=$(grep -oiE 'port[^0-9]*[0-9]+' "$WORK_DIR/configs/config.ini" 2>/dev/null | grep -oE '[0-9]+' | head -1)
    port="${port:-8100}"
    local base ok=1
    for base in "http://127.0.0.1:$port" "https://$(whoami).alwaysdata.net"; do
        local cid
        IFS=',' read -ra _cids <<< "$channels"
        for cid in "${_cids[@]}"; do
            [ -n "$cid" ] || continue
            local payload
            payload=$(python3 -c "import json,sys; print(json.dumps({'channel_id':sys.argv[1],'title':'白虎面板备份','text':sys.argv[2]}))" "$cid" "$1" 2>/dev/null)
            if curl -s --max-time 10 -X POST "$base/api/v1/notify/send" \
                -H 'Content-Type: application/json' -H "notify-token: $token" \
                -d "$payload" 2>/dev/null \
                | grep -q '"code":200'; then
                ok=0
            fi
        done
        [ "$ok" = "0" ] && return 0
    done
    return 1
}

notify() {
    [ "${NOTIFY_MODE:-}" = "off" ] && return 0
    notify_panel "$1" || true
}

fail() {
    echo "[ERROR] $*" >&2
    notify "备份失败
面板: $(panel_label)
原因: $*
时间: $(date '+%Y-%m-%d %H:%M:%S')"
    exit 1
}

[ -n "${BACKUP_REPO_SSH:-}" ] || fail "缺少 BACKUP_REPO_SSH（面板变量或 $CONFIG_FILE）"
[ -f "$SSH_KEY" ] || fail "Deploy Key 私钥不存在: $SSH_KEY（先跑 install.sh 生成，并把公钥加到备份仓库）"

# ---------- 本机快照打包 ----------
echo "[INFO] 开始备份..."
[ -f "$WORK_DIR/data/baihu.db" ] || fail "未找到数据库: $WORK_DIR/data/baihu.db"
SNAP_DIR=$(mktemp -d)
trap 'rm -rf "$SNAP_DIR"' EXIT
BACKUP_FILE="backup_$(date +%Y%m%d_%H%M%S).zip"
BACKUP_PATH="$SNAP_DIR/$BACKUP_FILE"
python3 - "$WORK_DIR" "$BACKUP_PATH" <<'PYEOF' || fail "快照打包失败"
import os, sqlite3, sys, zipfile
work, out = sys.argv[1], sys.argv[2]
snap = os.path.join(os.path.dirname(out), "baihu.db")
src = sqlite3.connect(f"file:{work}/data/baihu.db?mode=ro", uri=True)
dst = sqlite3.connect(snap)
src.backup(dst)
dst.close(); src.close()
with zipfile.ZipFile(out, "w", zipfile.ZIP_DEFLATED) as z:
    z.writestr(".baihu-raw-backup", "raw snapshot: baihu.db + data/scripts + configs\n")
    z.write(snap, "baihu.db")
    for base, arc in ((f"{work}/data/scripts", "data/scripts"), (f"{work}/configs", "configs")):
        if os.path.isdir(base):
            for root, _, files in os.walk(base):
                for f in files:
                    p = os.path.join(root, f)
                    z.write(p, os.path.join(arc, os.path.relpath(p, base)))
print("[INFO] 打包完成:", out)
PYEOF
BACKUP_SIZE=$(du -sh "$BACKUP_PATH" | cut -f1)
echo "[INFO] 备份文件: $BACKUP_FILE ($BACKUP_SIZE)"

# ---------- 通过 Deploy Key 推送到 GitHub ----------
echo "[INFO] 连接备份仓库（分支: $BACKUP_BRANCH）..."
# 备份仓库历史里全是旧 zip，全量克隆会把免费版磁盘配额撑爆（实测 2026-12-06：
# fetch-pack 时 Disk quota exceeded）。只浅克隆最新一份，够用就行。
# 上次克隆中断留下的半成品目录先清掉重克隆。
if [ -d "$REPO_DIR/.git" ] && ! git -C "$REPO_DIR" rev-parse --verify -q HEAD >/dev/null 2>&1 \
    && ! git -C "$REPO_DIR" rev-parse -q --verify "refs/remotes/origin/$BACKUP_BRANCH" >/dev/null 2>&1; then
    echo "[INFO] 检测到上次中断的半成品克隆，清理后重新克隆"
    rm -rf "$REPO_DIR"
fi
if [ ! -d "$REPO_DIR/.git" ]; then
    if ! git clone --depth 1 --single-branch --branch "$BACKUP_BRANCH" "$BACKUP_REPO_SSH" "$REPO_DIR" 2>/dev/null; then
        # 分支还不存在：先浅克隆仓库默认分支，下面会把目标分支建出来
        git clone --depth 1 "$BACKUP_REPO_SSH" "$REPO_DIR" \
            || fail "克隆备份仓库失败（Deploy Key 是否已添加到仓库并勾选 Allow write access？）"
    fi
fi
cd "$REPO_DIR" || fail "无法进入备份仓库目录"
git config user.name "baihu-backup" >/dev/null 2>&1 || true
git config user.email "baihu-backup@localhost" >/dev/null 2>&1 || true
git fetch --depth 1 origin >/dev/null 2>&1 || true
if git show-ref --verify --quiet "refs/remotes/origin/$BACKUP_BRANCH"; then
    # 备份仓库内容以远端为准，本地对齐到远端最新（本地未推送的备份会在下次重新打包）
    git checkout -B "$BACKUP_BRANCH" "origin/$BACKUP_BRANCH" >/dev/null 2>&1 || fail "切换到备份分支失败: $BACKUP_BRANCH"
elif git show-ref --verify --quiet "refs/heads/$BACKUP_BRANCH"; then
    git checkout "$BACKUP_BRANCH" >/dev/null 2>&1 || fail "切换到备份分支失败: $BACKUP_BRANCH"
else
    echo "[INFO] 分支 $BACKUP_BRANCH 还不存在，首次备份时自动新建"
    git checkout -b "$BACKUP_BRANCH" >/dev/null 2>&1 || git checkout --orphan "$BACKUP_BRANCH" >/dev/null 2>&1 || fail "新建备份分支失败: $BACKUP_BRANCH"
fi

cp "$BACKUP_PATH" "./$BACKUP_FILE" || fail "复制备份文件失败"

cat > README.md <<EOF
# 白虎面板备份

**最新备份:** \`$BACKUP_FILE\`
**备份时间:** $(TZ='Asia/Shanghai' date '+%Y-%m-%d %H:%M:%S')
**文件大小:** $BACKUP_SIZE
EOF

echo "[INFO] 清理旧备份（保留 $KEEP 个）..."
ls -1 backup_*.zip 2>/dev/null | sort -r | tail -n +$((KEEP + 1)) | while read -r old_file; do
    echo "[INFO] 删除: $old_file"
    rm -f "$old_file"
done

git add -A
if git diff --cached --quiet; then
    echo "[INFO] 无变化，跳过提交"
else
    git commit -m "备份: $BACKUP_FILE ($BACKUP_SIZE)" >/dev/null || fail "提交失败"
    git push -u origin "$BACKUP_BRANCH" || fail "推送失败（Deploy Key 写权限？）"
    echo "[SUCCESS] 备份已推送 ✓"
fi

# 清理本地仓库旧对象：旧备份 zip 的 git 对象不回收会越滚越大、吃满磁盘配额
git reflog expire --expire=now --all >/dev/null 2>&1 || true
git gc --prune=now --quiet >/dev/null 2>&1 || true

rm -rf "$SNAP_DIR"
echo "[SUCCESS] 备份完成: $BACKUP_FILE 🎉"
# 成功不通知，只有失败才通知（见 fail）
