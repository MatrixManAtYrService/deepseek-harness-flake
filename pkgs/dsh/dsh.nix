# dsh.nix — the @deepseek-ai/dsh CLI as a Nix package, built from the pinned npm release.
#
# 职责边界: 组合三个关注点 —
#   1. npm 闭包 (closure 参数, 由 npm-closure.nix 产出的 FOD) — 所有纯 JS
#      依赖 + 预编译平台二进制 (landlock-run 静态 musl 二进制 等)
#   2. node-pty 现场编译 — npm 闭包里唯一需要源码编译的原生 addon
#      (npm 的 Linux 发布不带 prebuilt; Linux 只需 pty.node, spawn-helper
#      是 macOS-only 的 gyp target)
#   3. bin wrapper — `node --expose-internals` 启动: cordis loader 的 HMR
#      服务需要访问 Node 内部模块加载器, node-addon-require-builtin 的预编译
#      addon 在当前 node 22/24 上不可用, --expose-internals 是上游代码中
#      显式支持的第一条通道 (vendor/loader/src/internal.ts)
#
# 契约:
# - 运行时依赖闭包 = npm 闭包 + nodejs + landlock 静态二进制 (无动态链接)
# - dsh 运行时经 $DSH_HOME (默认 ~/.dsh) 读写 profile — 用户数据, 不进 store
# - koffi 的 install 脚本被跳过是安全的: dsh 中 koffi 仅被 win32 代码路径
#   引用, Linux 上是死代码
{
  lib,
  stdenv,
  makeWrapper,
  nodejs,
  python3,
  pnpm,
}:
{
  pname,
  version,
  closure,
}:
let
  # npm 自带的 node-gyp (nodejs 输出内已含 headers, --nodedir 离线编译).
  # 这是 npm 包的内部布局, 跨 node 大版本可能变化 — preBuild 有前置校验.
  nodeGyp = "${nodejs}/lib/node_modules/npm/node_modules/node-gyp/bin/node-gyp.js";
in
stdenv.mkDerivation {
  inherit pname version;

  dontUnpack = true;
  dontConfigure = true;

  nativeBuildInputs = [
    makeWrapper
    nodejs
    python3
  ];

  buildPhase = ''
    runHook preBuild

    # 前置校验: node-gyp 内嵌路径假设失效时给出自解释错误 (而非 module-not-found)
    test -f "${nodeGyp}" \
      || { echo "ERROR: bundled node-gyp not found at ${nodeGyp} — npm 内部布局可能已变化, 请更新 dsh.nix 中的 nodeGyp 路径"; exit 1; }

    export HOME="$TMPDIR"
    export npm_config_cache="$TMPDIR/npm-cache"
    export npm_config_update_notifier=false
    export npm_config_loglevel=warn

    # ── 1. npm 闭包复制到输出位 (后续编译原位进行, 避免二次全量复制) ──────
    mkdir -p "$out/lib/dsh/node_modules"
    cp -a ${closure}/node_modules/. "$out/lib/dsh/node_modules/"
    chmod -R u+w "$out/lib/dsh/node_modules"

    # ── 2. node-pty: install 脚本被 FOD 的 --ignore-scripts 跳过, 在此编译 ─
    cd "$out/lib/dsh/node_modules/node-pty"
    # prebuild.js 在无 Linux prebuilt 时 exit 1 → 直接走 node-gyp rebuild
    node scripts/prebuild.js || true
    node "${nodeGyp}" rebuild --nodedir="${nodejs}"

    # Linux 产物: build/Release/pty.node (spawn-helper 是 macOS-only)
    test -f build/Release/pty.node \
      || { echo "ERROR: node-pty pty.node was not built"; exit 1; }

    runHook postBuild
  '';

  installPhase = ''
    runHook preInstall

    # node_modules 已在 buildPhase 原位就绪
    mkdir -p "$out/bin"
    # PATH 携带 node + pnpm: `dsh plugin` 子命令把参数转发给 profile 目录里的
    # pnpm (nix 环境下 profile 安装的是普通 pnpm, 非 corepack shim)
    makeWrapper "${nodejs}/bin/node" "$out/bin/dsh" \
      --add-flags "--expose-internals" \
      --add-flags "$out/lib/dsh/node_modules/@deepseek-ai/dsh/lib/bin.js" \
      --prefix PATH : "${
        lib.makeBinPath [
          nodejs
          pnpm
        ]
      }"

    runHook postInstall
  '';

  # 闭包主体是 JS/JSON; strip 对其无意义且耗时
  dontStrip = true;

  meta = {
    description = "DeepSeek Harness (dsh) — agent harness by DeepSeek AI (npm release packaging)";
    homepage = "https://github.com/deepseek-ai/deepseek-harness";
    license = lib.licenses.mit;
    mainProgram = "dsh";
    # landlock 预编译二进制只覆盖这两个平台; node-pty/其余 JS 无平台约束
    platforms = [
      "x86_64-linux"
      "aarch64-linux"
    ];
  };
}
