#!/usr/bin/env bash
#
# 把剛重編的 libkugou_server.so 提交到 build/rust-lib-<目前提交> 分支並開 PR。
#
# 環境變數：
#   RELEASE_TAG  準備建立的發版標籤。標籤還不存在時，HEAD 會移到新提交，
#                讓標籤與原始碼存檔都含新的 .so；已存在的標籤一律不動。
#   BASE_BRANCH  PR 的目標分支，預設 KuPod。
#   GH_TOKEN     開 PR 用。開不了（倉庫未允許 Actions 開 PR）時改留連結。
#
set -euo pipefail
cd "$(git rev-parse --show-toplevel)"

LIB_PATHS=(android/app/src/main/jniLibs kugou_api_server/rust/android_lib_source.sha256)
BASE="${BASE_BRANCH:-KuPod}"
BRANCH="build/rust-lib-$(git rev-parse HEAD | cut -c1-12)"
TITLE='build: 重編 libkugou_server.so'

if git ls-remote --exit-code --heads origin "refs/heads/$BRANCH" >/dev/null; then
  # 重跑發版：沿用上次的 .so，安裝檔才會與分支、標籤一致。
  echo "$BRANCH 已存在，沿用"
  git fetch -q origin "refs/heads/$BRANCH"
  commit="$(git rev-parse FETCH_HEAD)"
  git checkout -q "$commit" -- "${LIB_PATHS[@]}"
  git reset -q
else
  git add "${LIB_PATHS[@]}"
  tree="$(git write-tree)"
  git reset -q
  commit="$(git -c user.name='github-actions[bot]' \
    -c user.email='41898282+github-actions[bot]@users.noreply.github.com' \
    commit-tree "$tree" -p HEAD -m "$TITLE")"
  git push origin "$commit:refs/heads/$BRANCH"
fi

if [ -n "${RELEASE_TAG:-}" ] && ! git rev-parse -q --verify "refs/tags/$RELEASE_TAG" >/dev/null; then
  git reset -q "$commit"
  echo "$RELEASE_TAG 將建立在 $(git rev-parse --short HEAD)"
fi

REPO="${GITHUB_REPOSITORY:-}"
URL="$(gh pr list --repo "$REPO" --head "$BRANCH" --state all --json url --jq '.[0].url // empty' 2>/dev/null || true)"
if [ -z "$URL" ]; then
  URL="$(gh pr create --repo "$REPO" --base "$BASE" --head "$BRANCH" --title "$TITLE" \
    --body '發版時發現入庫的 `libkugou_server.so` 已過期，由發版流程自動重編。請用 merge commit 合併，發版標籤才會留在主線歷史上。' || true)"
fi
if [ -n "$URL" ]; then
  NOTE="重編的 libkugou_server.so 已開 PR，請合併：$URL"
else
  NOTE="重編的 libkugou_server.so 已推到 $BRANCH，但無法自動開 PR，請手動開：${GITHUB_SERVER_URL:-https://github.com}/$REPO/compare/$BASE...$BRANCH?expand=1"
fi
echo "::warning::$NOTE"
if [ -n "${GITHUB_STEP_SUMMARY:-}" ]; then echo "$NOTE" >> "$GITHUB_STEP_SUMMARY"; fi
