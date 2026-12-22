#!/bin/bash
# ============================================================
# 灵犀代码 (LingxiCode) - macOS x64（Intel 处理器）一键编译脚本
# 运行环境: Win11 WSL2 Ubuntu（x64），交叉编译出 macOS x64 程序
# 用法:
#   ./build-macos-x64.sh                  # 编译（默认）
#   ./build-macos-x64.sh --full           # 全量编译（清理后重新开始）
#   ./build-macos-x64.sh --full --clean-only  # 仅清理，不编译
#   ./build-macos-x64.sh --skip-parsers   # 跳过解析器检查
#   ./build-macos-x64.sh --reuse-web-ui   # 网页界面没有变化时，跳过编译
#   ./build-macos-x64.sh --no-sync        # 不同步 Windows 侧的最新提交
#
# 编译完成后，在 Windows 侧运行 build-macos-x64-release-package.ps1 打包。
# ============================================================

set -eo pipefail

# ---- 配置 ----
REQUIRED_BUN_VERSION="1.4.4"
BINARY_NAME="opencode"
BUILD_TARGET="cli-darwin-x64"        # 构建产物的目录名
CUSTOM_TARGET="darwin-x64"           # 传给构建脚本的目标平台
BUN_BASE_NAME="bun-darwin-x64"     # 交叉编译基底，即目标平台的 Bun 可执行文件
HOST_BUN_PACKAGE="@oven/bun-linux-x64"
BASE_BUN_PACKAGE="@oven/bun-darwin-x64"
NPM_REGISTRY="https://registry.npmmirror.com"

# ---- 颜色输出 ----
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[0;33m'
CYAN='\033[0;36m'
GRAY='\033[0;90m'
NC='\033[0m'

info()  { echo -e "${YELLOW}$1${NC}"; }
ok()    { echo -e "${GREEN}$1${NC}"; }
err()   { echo -e "${RED}$1${NC}"; }
step()  { echo -e "${CYAN}$1${NC}"; }
dim()   { echo -e "${GRAY}$1${NC}"; }

# ---- 解析参数 ----
FULL_BUILD=false
CLEAN_ONLY=false
SKIP_PARSERS=false
REUSE_WEB_UI=false
SKIP_WEB_UI=false
SYNC_SOURCE=true

for arg in "$@"; do
    case "$arg" in
        --full)         FULL_BUILD=true ;;
        --clean-only)   CLEAN_ONLY=true ;;
        --skip-parsers) SKIP_PARSERS=true ;;
        --reuse-web-ui) REUSE_WEB_UI=true ;;
        --skip-web-ui)  SKIP_WEB_UI=true ;;
        --no-sync)      SYNC_SOURCE=false ;;
        --help|-h)
            echo "用法: $0 [选项]"
            echo ""
            echo "选项:"
            echo "  --full                全量编译（清理所有产物后重新编译）"
            echo "  --clean-only          仅清理，不编译"
            echo "  --skip-parsers        跳过解析器检查（已有缓存时）"
            echo "  --reuse-web-ui        网页界面没有变化时，跳过编译"
            echo "  --skip-web-ui         不嵌入网页界面（仅用于调试）"
            echo "  --no-sync             不同步 Windows 侧的最新提交"
            echo "  --help                显示帮助"
            exit 0
            ;;
    esac
done

# ---- 确定项目目录 ----
SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"

if [ -f "$SCRIPT_DIR/package.json" ] && [ -f "$SCRIPT_DIR/bun.lock" ]; then
    PROJECT_DIR="$SCRIPT_DIR"
else
    PROJECT_DIR=$(cd "$SCRIPT_DIR/.." && pwd)
fi

echo ""
echo "============================================================"
step "  灵犀代码 - macOS x64（Intel 处理器）编译"
echo "============================================================"
echo ""
echo "  模式:   $([ "$FULL_BUILD" = true ] && echo '全量编译' || echo '增量编译')"
echo "  目标:   $BUILD_TARGET"
echo "  目录:   $PROJECT_DIR"
echo ""

# ============================================================
# 步骤 1: 环境检查与安装
# ============================================================
step "[1/5] 环境检查..."

# 检查 WSL2
if ! grep -qi microsoft /proc/version 2>/dev/null; then
    dim "  (非WSL2环境，继续执行)"
fi

# 从国内 npm 镜像获取 Bun 的程序包，核对完整性校验值后安装到指定位置
fetch_bun_package() {
    local package="$1" version="$2" dest="$3"
    local work tarball integrity actual
    work="$(mktemp -d /tmp/bun-install-XXXXXX)"
    curl -fsS --max-time 60 "$NPM_REGISTRY/$package/$version" -o "$work/meta.json"
    tarball="$(grep -o '"tarball":"[^"]*"' "$work/meta.json" | head -1 | cut -d'"' -f4 || true)"
    integrity="$(grep -o '"integrity":"[^"]*"' "$work/meta.json" | head -1 | cut -d'"' -f4 || true)"
    curl -fsSL --max-time 900 "$tarball" -o "$work/pkg.tgz"
    actual="sha512-$(openssl dgst -sha512 -binary "$work/pkg.tgz" | base64 -w0)"
    if [ "$actual" != "$integrity" ]; then
        rm -rf "$work"
        err "  $package@$version 的完整性校验不一致，停止"
        exit 1
    fi
    tar -xzf "$work/pkg.tgz" -C "$work"
    mkdir -p "$(dirname "$dest")"
    cp "$work/package/bin/bun" "$dest"
    chmod +x "$dest"
    rm -rf "$work"
}

# 检查 Bun
BUN_PATH="$HOME/.bun/bin/bun"
if ! [ -x "$BUN_PATH" ] || ! "$BUN_PATH" --version >/dev/null 2>&1; then
    info "  Bun 未安装，从国内镜像安装 $REQUIRED_BUN_VERSION..."
    fetch_bun_package "$HOST_BUN_PACKAGE" "$REQUIRED_BUN_VERSION" "$BUN_PATH"
fi

BUN_VER=$("$BUN_PATH" --version 2>/dev/null || echo "unknown")
if [ "$BUN_VER" != "$REQUIRED_BUN_VERSION" ]; then
    err "  Bun 版本不匹配: $BUN_VER (需要 $REQUIRED_BUN_VERSION)"
    err "  请删除 $BUN_PATH 后重新运行本脚本"
    exit 1
fi
ok "  Bun $BUN_VER"
export PATH="$HOME/.bun/bin:$PATH"

# 同步 Windows 侧的最新提交
# WSL2 中的工程只用于构建。构建脚本每次运行时会清空输出目录，连带删除其中已入库的文件，
# 所以这里让工作区与 Windows 仓库的同一分支保持一致（取当前所在的分支），本地的改动会被覆盖。
cd "$PROJECT_DIR"
if [ "$SYNC_SOURCE" = true ]; then
    if git rev-parse --git-dir >/dev/null 2>&1; then
        BEFORE=$(git rev-parse HEAD 2>/dev/null || echo "")
        BRANCH=$(git rev-parse --abbrev-ref HEAD 2>/dev/null || echo "")
        if [ -n "$BRANCH" ] && git fetch origin "$BRANCH" > /dev/null 2>&1 && git reset --hard "origin/$BRANCH" > /dev/null 2>&1; then
            AFTER=$(git rev-parse HEAD)
            dim "  已与 Windows 仓库的 $BRANCH 分支保持一致（${AFTER:0:8}）"
            # 提交发生变化时，本脚本自身也可能被更新了。重新加载脚本后再继续，
            # 避免脚本在执行过程中被改写而导致后面的内容错乱。
            if [ "$BEFORE" != "$AFTER" ]; then
                exec bash "$SCRIPT_DIR/$(basename "$0")" "$@"
            fi
        else
            err "  同步 Windows 侧的提交失败（Windows 侧的工程暂时无法访问）"
            err "  确认使用当前代码时，可以加上 --no-sync 重新运行"
            exit 1
        fi
    else
        dim "  当前目录不是 git 仓库，跳过同步"
    fi
fi

# 读取版本号（与 packages/cli/package.json 保持一致）
VERSION=$("$BUN_PATH" -e "console.log(require('./packages/cli/package.json').version)")
if [ -z "$VERSION" ]; then
    err "  无法读取版本号（packages/cli/package.json）"
    exit 1
fi
ok "  版本: $VERSION（提交: $(git rev-parse --short HEAD 2>/dev/null || echo 未知)）"

# ============================================================
# 步骤 2: 清理（仅全量模式）
# ============================================================
step "[2/5] 清理检查..."

if [ "$FULL_BUILD" = true ]; then
    info "  全量模式: 清理旧构建产物..."
    # 注意: offline-cache 中存放着解析器缓存和交叉编译基底，不清理
    rm -rf packages/cli/dist
    rm -rf packages/app/dist
    rm -rf packages/cli/.cache
    rm -rf node_modules
    ok "  清理完成"
elif [ -f "packages/cli/dist/$BUILD_TARGET/bin/$BINARY_NAME" ]; then
    dim "  增量模式: 已有产物 $(du -h "packages/cli/dist/$BUILD_TARGET/bin/$BINARY_NAME" | cut -f1)，将重新编译"
else
    dim "  增量模式: 没有已有产物"
fi

if [ "$CLEAN_ONLY" = true ]; then
    ok "  仅清理模式，退出"
    exit 0
fi

# ============================================================
# 步骤 3: 安装依赖
# ============================================================
step "[3/5] 安装依赖..."

if [ "$FULL_BUILD" = true ] || [ ! -d "node_modules" ]; then
    info "  安装依赖（连同全部平台的原生组件），需要几分钟到几十分钟..."
    NPM_CONFIG_REGISTRY="$NPM_REGISTRY" ELECTRON_SKIP_BINARY_DOWNLOAD=1 HUSKY=0 \
        "$BUN_PATH" install --frozen-lockfile --os="*" --cpu="*" --libc="*"
    ok "  依赖安装完成"
else
    dim "  依赖已存在（如需重新安装使用 --full）"
fi

# 检查 macOS x64 的原生组件是否就位
# 用文件名通配来查找。这里不用“列出目录再搜索”的写法：搜索一找到结果就会退出，
# 列出目录的命令可能因此被中断，在本脚本启用的严格模式下会被误判为没有找到。
MACOS_NATIVE_OK=true
for package in "@opencode+pty-darwin-x64@" "@parcel+watcher-darwin-x64@" "@lydell+node-pty-darwin-x64@" "@opentui+core-darwin-x64@"; do
    if ! compgen -G "node_modules/.bun/${package}*" > /dev/null; then
        MACOS_NATIVE_OK=false
        dim "  缺少原生组件: ${package//@/}"
    fi
done
if [ "$MACOS_NATIVE_OK" = true ]; then
    ok "  macOS x64 原生组件已就位"
else
    err "  macOS x64 的原生组件不完整。请使用 --full 重新安装依赖"
    exit 1
fi

# 检查交叉编译基底
BUN_BASE="$PROJECT_DIR/offline-cache/bun/bun-v$REQUIRED_BUN_VERSION/$BUN_BASE_NAME/bun"
if ! [ -f "$BUN_BASE" ]; then
    info "  没有找到交叉编译基底，从国内镜像获取..."
    fetch_bun_package "$BASE_BUN_PACKAGE" "$REQUIRED_BUN_VERSION" "$BUN_BASE"
fi
BUN_BASE_TYPE=$(file -b "$BUN_BASE")
case "$BUN_BASE_TYPE" in
    *"Mach-O"*"x86_64"*) ok "  交叉编译基底: $BUN_BASE_NAME" ;;
    *)
        err "  交叉编译基底的架构不正确: ${BUN_BASE_TYPE:0:60}"
        exit 1
        ;;
esac

# ============================================================
# 步骤 4: 解析器
# ============================================================
step "[4/5] 解析器..."

PARSERS_DIR="$PROJECT_DIR/offline-cache/parsers"
if [ "$SKIP_PARSERS" = true ]; then
    dim "  跳过解析器检查（--skip-parsers）"
elif [ -f "$PARSERS_DIR/manifest.json" ]; then
    ok "  解析器缓存已存在（$(find "$PARSERS_DIR" -name "*.wasm" | wc -l) 个语言文件）"
else
    info "  没有找到解析器缓存，尝试下载（需要访问 GitHub）..."
    if "$BUN_PATH" run script/offline-cache-parsers.ts; then
        ok "  解析器已下载"
    else
        err "  解析器下载失败。解析器缓存随工程一起提供，请检查 offline-cache/parsers 目录"
        exit 1
    fi
fi

# ============================================================
# 步骤 5: 类型检查与编译
# ============================================================
step "[5/5] 类型检查与编译 $BUILD_TARGET..."

info "  正在做类型检查..."
if ! (cd packages/cli && "$BUN_PATH" check --no-script -b); then
    err "  类型检查未通过，已停止，没有执行编译"
    exit 1
fi
ok "  类型检查通过"

BUILD_ARGS="--skip-install"
if [ "$REUSE_WEB_UI" = true ]; then
    BUILD_ARGS="$BUILD_ARGS --reuse-web-ui"
    dim "  网页界面没有变化时将跳过编译（--reuse-web-ui）"
fi
if [ "$SKIP_WEB_UI" = true ]; then
    BUILD_ARGS="$BUILD_ARGS --skip-web-ui"
    info "  不嵌入网页界面（--skip-web-ui）"
fi

BUILD_LOG="$HOME/lingxicode-build-macos-x64.log"
info "  开始编译，完整的输出同时写入 $BUILD_LOG"
cd packages/cli

OPENCODE_VERSION="$VERSION" OPENCODE_CHANNEL=latest OPENCODE_TARGET="$CUSTOM_TARGET" \
    BUN_COMPILE_RELEASE="bun-v$REQUIRED_BUN_VERSION" \
    "$BUN_PATH" run script/build.ts $BUILD_ARGS 2>&1 | tee "$BUILD_LOG"

cd "$PROJECT_DIR"

# 验证编译产物
BINARY_PATH="packages/cli/dist/$BUILD_TARGET/bin/$BINARY_NAME"
if [ ! -f "$BINARY_PATH" ]; then
    err "  编译失败: 未找到产物 $BINARY_PATH"
    exit 1
fi

BINARY_FILE=$(file -b "$BINARY_PATH")
BINARY_SIZE=$(du -h "$BINARY_PATH" | cut -f1)

case "$BINARY_FILE" in
    *"Mach-O"*"x86_64"*) ok "  编译成功: Mach-O x86_64, $BINARY_SIZE" ;;
    *)
        err "  编译产物架构异常: $BINARY_FILE"
        exit 1
        ;;
esac

# 查看产物是否带有代码签名。与 arm64 不同，x86-64 的 macOS 程序没有签名也可以运行，
# 所以这里只作提示：有签名时说明签名数据存在且结构完整，没有签名时也不停止。
# 签名是否被系统接受，需要在 Mac 上实际运行确认。
BINARY_SIGNATURE=$(LINGXI_BINARY="$BINARY_PATH" "$BUN_PATH" -e '
const b = require("fs").readFileSync(process.env.LINGXI_BINARY)
const be = (at) => b.readUInt32BE(at)
if (be(0) === 0xcafebabe) {
  console.log("universal")
  process.exit(0)
}
const swapped = be(0) === 0xcffaedfe
const word = (at) => (swapped ? b.readUInt32LE(at) : be(at))
const count = word(16)
let at = 32
for (let i = 0; i < count; i++) {
  const cmd = word(at)
  const size = word(at + 4)
  if (cmd === 0x1d) {
    const offset = word(at + 8)
    const length = word(at + 12)
    const intact = length > 0 && offset + length <= b.length && be(offset) === 0xfade0cc0
    console.log(intact ? "signed" : "broken")
    process.exit(0)
  }
  if (size < 8) break
  at += size
}
console.log("unsigned")
' 2>/dev/null) || BINARY_SIGNATURE="unknown"
case "$BINARY_SIGNATURE" in
    signed) ok "  产物带有代码签名（是否被系统接受，需要在 Mac 上实际运行确认）" ;;
    universal) dim "  产物是通用二进制文件，没有检查签名，需要在 Mac 上实际运行确认" ;;
    broken) dim "  产物的签名数据不完整（x86-64 的程序没有签名也可以运行），需要在 Mac 上实际运行确认" ;;
    *) dim "  产物没有代码签名（x86-64 的程序没有签名也可以运行），需要在 Mac 上实际运行确认" ;;
esac

# 记录编译信息
cat > "packages/cli/dist/$BUILD_TARGET/build-info.json" << BIEOF
{
  "version": "$VERSION",
  "commit": "$(git rev-parse HEAD 2>/dev/null || echo 未知)",
  "buildTarget": "$BUILD_TARGET",
  "buildMode": "$([ "$FULL_BUILD" = true ] && echo 'full' || echo 'incremental')",
  "buildDate": "$(date -u '+%Y-%m-%dT%H:%M:%SZ')",
  "bunVersion": "$BUN_VER",
  "bunBase": "$BUN_BASE_NAME",
  "bunBaseSha256": "$(sha256sum "$BUN_BASE" | cut -c1-64)",
  "binarySha256": "$(sha256sum "$BINARY_PATH" | cut -c1-64)",
  "binarySize": "$BINARY_SIZE",
  "platform": "darwin-x64",
  "targetOS": "macOS (Intel)"
}
BIEOF
dim "  构建信息: packages/cli/dist/$BUILD_TARGET/build-info.json"
echo ""
# 输出函数会解释字符串中的转义符，路径里的反斜杠要写成四个才能原样显示一个
info "  接下来: 在 Windows 侧运行 script\\\\build-macos-x64-release-package.ps1 完成打包"
echo ""
