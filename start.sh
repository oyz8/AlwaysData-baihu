#!/bin/bash
# 白虎面板 AlwaysData 启动包装
# AlwaysData User program 会注入 PORT 环境变量；白虎 v1.7 实测不认 BH_* 环境变量，
# 只认 configs/config.ini，所以启动前把 PORT 同步进配置文件。
set -eu
cd "$(dirname "$0")"
if [ -n "${PORT:-}" ] && [ -f configs/config.ini ]; then
    sed -i "s/^port = .*/port = ${PORT}/" configs/config.ini
fi
exec ./baihu server
