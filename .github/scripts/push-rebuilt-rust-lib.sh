#!/usr/bin/env bash
#
# 把剛重編的 libkugou_server.so 推成 build/rust-lib-<原始碼雜湊> 分支。
#
# 只建立提交物件，不移動 HEAD：後續步驟會在 HEAD 建立發版標籤，
# 標籤必須留在原本的提交上。
#
set -euo pipefail
cd "$(git rev-parse --show-toplevel)"

BRANCH="build/rust-lib-$(cut -c1-12 kugou_api_server/rust/android_lib_source.sha256)"
BASE="${BASE_BRANCH:-KuPod}"

if git ls-remote --exit-code --heads origin "refs/heads/$BRANCH" >/dev/null; then
  echo "$BRANCH 已存在，沿用"
else
  git add android/app/src/main/jniLibs kugou_api_server/rust/android_lib_source.sha256
  tree="$(git write-tree)"
  git reset -q
  commit="$(git -c user.name='github-actions[bot]' \
    -c user.email='41898282+github-actions[bot]@users.noreply.github.com' \
    commit-tree "$tree" -p HEAD -m 'build: 重編 libkugou_server.so')"
  git push origin "$commit:refs/heads/$BRANCH"
fi

URL="${GITHUB_SERVER_URL:-https://github.com}/${GITHUB_REPOSITORY:-}/compare/$BASE...$BRANCH?expand=1"
echo "::warning::重編的 libkugou_server.so 已推到 $BRANCH，請開 PR 合併：$URL"
if [ -n "${GITHUB_STEP_SUMMARY:-}" ]; then
  echo "重編的 \`libkugou_server.so\` 已推到 \`$BRANCH\`，[按這裡開 PR]($URL)。" >> "$GITHUB_STEP_SUMMARY"
fi
