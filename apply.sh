#!/bin/bash
# 把本目录下的定制文件覆盖到 OpenWRT-CI 仓库（fork 后的本地克隆）
# 用法：./apply.sh /path/to/your/OpenWRT-CI
set -euo pipefail

TARGET="${1:-.}"
if [ ! -f "$TARGET/.github/workflows/WRT-CORE.yml" ]; then
	echo "错误：$TARGET 不是 OpenWRT-CI 仓库根目录（缺少 .github/workflows/WRT-CORE.yml）"
	echo "用法：$0 /path/to/OpenWRT-CI"
	exit 1
fi

TARGET="$(cd "$TARGET" && pwd)"
SRC="$(cd "$(dirname "$0")" && pwd)"

echo "目标仓库：$TARGET"
echo "建议先 git commit 保存原状，方便用 git diff 核对改动。"
echo

cd "$SRC"
find . -type f ! -name 'apply.sh' -print | sed 's|^\./||' | while read -r f; do
	mkdir -p "$TARGET/$(dirname "$f")"
	cp -vf "$f" "$TARGET/$f"
done

echo
echo "完成。请执行 git diff 检查后 commit && push，再到 Actions 里运行 QCA-ALL。"
