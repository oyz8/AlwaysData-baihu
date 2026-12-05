#!/bin/bash
set -u

###########################################
#  白虎面板 GitHub 备份脚本（Deploy Key 版）
#  alwaysdata 容器 / 任意 Linux 均可
#
#  配置来源（优先级：环境变量 > 配置文件）：
#    配置文件默认 ~/.config/baihu-backup.env（install.sh 生成，chmod 600）
#    BACKUP_REPO_SSH  git@github.com:OWNER/REPO.git（或 SSH 别名地址）
#    BACKUP_BRANCH    默认 main
#    KEEP_BACKUPS     默认 5
#    ADMIN_USERNAME   默认 admin
#    ADMIN_PASSWORD   面板管理员密码（可选；填了走面板 API 生成原生备份 zip，
#                     不填走本机快照模式：直接打包数据库+脚本+配置，不需要登录）
#    PUSHPLUS_TOKEN   可选，填了才推送结果
###########################################

CONFIG_FILE="${BAIHU_BACKUP_CONFIG:-$HOME/.config/baihu-backup.env}"
# shellcheck disable=SC1090
[ -f "$CONFIG_FILE" ] && . "$CONFIG_FILE"

BAIHU_USER=$(whoami)
WORK_DIR="${BAIHU_DIR:-/home/${BAIHU_USER}/www}"
cd "$WORK_DIR" || { echo "[ERROR] 工作目录不存在: $WORK_DIR" >&2; exit 1; }

USERNAME="${ADMIN_USERNAME:-admin}"
BACKUP_BRANCH="${BACKUP_BRANCH:-main}"
KEEP="${KEEP_BACKUPS:-5}"
REPO_DIR="${BACKUP_WORKDIR:-$HOME/baihu-backup-repo}"
SSH_KEY="${BACKUP_SSH_KEY:-$HOME/.ssh/baihu_backup_ed25519}"
export GIT_SSH_COMMAND="ssh -i $SSH_KEY -o IdentitiesOnly=yes -o StrictHostKeyChecking=accept-new"

notify() {
    [ -n "${PUSHPLUS_TOKEN:-}" ] || return 0
    curl -s -X POST "https://www.pushplus.plus/send" \
        -H 'Content-Type: application/json' \
        -d "{\"token\":\"$PUSHPLUS_TOKEN\",\"title\":\"白虎面板备份\",\"content\":\"$1\"}" >/dev/null 2>&1 || true
}

fail() {
    echo "[ERROR] $*" >&2
    notify "备份失败: $*"
    rm -f cookies.txt
    exit 1
}

[ -n "${BACKUP_REPO_SSH:-}" ] || fail "缺少 BACKUP_REPO_SSH（面板变量或 $CONFIG_FILE）"
[ -f "$SSH_KEY" ] || fail "Deploy Key 私钥不存在: $SSH_KEY（先跑 install.sh 生成，并把公钥加到备份仓库）"

BACKUP_PATH=""
if [ -z "${ADMIN_PASSWORD:-}" ]; then
    # ---------- 本机快照模式（免密码） ----------
    # 白虎没有 CLI 备份、内部接口也不生成备份、OpenAPI 令牌不被 /api/v1 认，
    # 所以直接在本机打包：sqlite 在线快照 + 脚本目录 + 配置。install.sh 还原时
    # 按 zip 内含 baihu.db 识别这种格式。面板运行时也能安全快照（sqlite backup API）。
    echo "[INFO] 本机快照模式（未配置面板密码，不走 API 登录）..."
    [ -f "$WORK_DIR/data/baihu.db" ] || fail "未找到数据库: $WORK_DIR/data/baihu.db"
    SNAP_DIR=$(mktemp -d)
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
print("[INFO] 快照完成:", out)
PYEOF
    BACKUP_SIZE=$(du -sh "$BACKUP_PATH" | cut -f1)
    echo "[INFO] 备份文件: $BACKUP_FILE ($BACKUP_SIZE)"
fi

if [ -z "$BACKUP_PATH" ]; then
# ---------- 查找 baihu 面板 API 地址 ----------
# AlwaysData 的 SSH 会话与站点进程网络不互通，本机地址可能探不到，
# 所以依次探：ss 监听地址 → 127.0.0.1 → [::1] → 公网域名，哪个通了用哪个。
echo "[INFO] 正在查找白虎面板 API 地址..."
DETECTED_PORT="${PORT:-}"
SS_URL=""
BAIHU_PID=$(pgrep -f "baihu server" 2>/dev/null | head -1)
if [ -n "$BAIHU_PID" ]; then
    SS_URL=$(ss -tlnp 2>/dev/null | awk -v pid="$BAIHU_PID" '
        $0 ~ pid {
            addr = $4
            n = split(addr, parts, ":")
            port = parts[n]
            sub(/:[0-9]+$/, "", addr)
            gsub(/^\[|\]$/, "", addr)
            if (addr ~ /:/) print "http://[" addr "]:" port
            else print "http://" addr ":" port
            exit
        }')
    [ -n "$SS_URL" ] && DETECTED_PORT=$(echo "$SS_URL" | sed 's/.*://')
fi
DETECTED_PORT="${DETECTED_PORT:-8100}"

API_URL=""
for cand in "$SS_URL" "http://127.0.0.1:${DETECTED_PORT}" "http://[::1]:${DETECTED_PORT}" "https://${BAIHU_USER}.alwaysdata.net"; do
    [ -n "$cand" ] || continue
    BODY=$(curl -s --max-time 8 "$cand/" 2>/dev/null || true)
    # 必须确认是白虎面板前端（SPA 挂载点），避免误认其他服务的响应
    if echo "$BODY" | grep -q 'id="app"'; then API_URL="$cand"; break; fi
done
[ -n "$API_URL" ] || fail "无法连通白虎面板（本机与公网地址均无响应）"
echo "[INFO] API 地址: $API_URL"

# ---------- 登录并触发备份 ----------
echo "[INFO] 开始登陆..."
LOGIN_RESP=$(curl -c cookies.txt -s "$API_URL/api/v1/auth/login" \
    -H 'content-type: application/json' \
    --data-raw "{\"username\":\"$USERNAME\",\"password\":\"$ADMIN_PASSWORD\"}" || true)
echo "$LOGIN_RESP" | grep -qE '"code":[[:space:]]*200' \
    || fail "面板登录失败：用户名/密码不对（改过面板账号密码？同步更新 $CONFIG_FILE 的 ADMIN_USERNAME/ADMIN_PASSWORD，或清空 ADMIN_PASSWORD 走本机快照模式）"

MARKER=$(mktemp)
echo "[INFO] 请求生成备份..."
curl -b cookies.txt -s -X POST "$API_URL/api/v1/settings/backup" \
    -H 'content-type: application/json' >/dev/null || fail "备份请求失败"

echo "[INFO] 等待备份生成..."
BACKUP_PATH=""
for _ in $(seq 1 30); do
    CANDIDATE=$(find "$WORK_DIR/data/backups" -maxdepth 1 -name 'backup_*.zip' -newer "$MARKER" 2>/dev/null | head -n 1)
    if [ -n "$CANDIDATE" ]; then BACKUP_PATH="$CANDIDATE"; break; fi
    sleep 2
done
rm -f "$MARKER"
if [ -z "$BACKUP_PATH" ]; then
    # 兜底：取最新文件（部分版本不更新 mtime 时）
    latest_file=$(ls -t "$WORK_DIR/data/backups" 2>/dev/null | head -n 1)
    [ -n "$latest_file" ] || fail "未找到备份文件"
    BACKUP_PATH="$WORK_DIR/data/backups/$latest_file"
fi
BACKUP_FILE=$(basename "$BACKUP_PATH")
BACKUP_SIZE=$(du -sh "$BACKUP_PATH" | cut -f1)
echo "[INFO] 备份文件: $BACKUP_FILE ($BACKUP_SIZE)"
fi

# ---------- 通过 Deploy Key 推送到 GitHub ----------
echo "[INFO] 准备备份仓库..."
if [ ! -d "$REPO_DIR/.git" ]; then
    git clone --branch "$BACKUP_BRANCH" "$BACKUP_REPO_SSH" "$REPO_DIR" \
        || fail "克隆备份仓库失败（Deploy Key 是否已添加到仓库并勾选 Allow write access？）"
fi
cd "$REPO_DIR" || fail "无法进入备份仓库目录"
git config user.name "baihu-backup" >/dev/null 2>&1 || true
git config user.email "baihu-backup@localhost" >/dev/null 2>&1 || true
git pull --ff-only origin "$BACKUP_BRANCH" || fail "拉取备份仓库失败"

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
    git push origin "$BACKUP_BRANCH" || fail "推送失败（Deploy Key 写权限？）"
    echo "[SUCCESS] 备份已推送 ✓"
fi

rm -f "$WORK_DIR/cookies.txt" "$BACKUP_PATH"
[ -n "${SNAP_DIR:-}" ] && rm -rf "$SNAP_DIR"
echo "[SUCCESS] 备份完成: $BACKUP_FILE 🎉"
notify "备份完成: $BACKUP_FILE ($BACKUP_SIZE)"
