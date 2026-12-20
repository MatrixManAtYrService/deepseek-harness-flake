# dsh.nix — the @deepseek-ai/dsh CLI as a Nix package, built from the pinned npm release.
#
# 职责边界: 组合三个关注点 —
#   1. npm 闭包 (closure 参数, 由 npm-closure.nix 产出的 FOD) — 所有纯 JS
#      依赖 + 预编译平台二进制 (landlock-run 静态 musl 二进制 等)
#   2. node-pty 现场编译 — npm 闭包里唯一需要源码编译的原生 addon
#      (统一用 nixpkgs 工具链从源码编译, 不依赖 npm 包内的 prebuilt;
#      Linux 只需 pty.node, macOS 另需 spawn-helper — 均在 build/Release,
#      node-pty 的 loader 优先于 prebuilds/ 加载)
#   3. bin wrapper — `node --expose-internals` 启动: cordis loader 的 HMR
#      服务需要访问 Node 内部模块加载器, node-addon-require-builtin 的预编译
#      addon 在当前 node 22/24 上不可用, --expose-internals 是上游代码中
#      显式支持的第一条通道 (vendor/loader/src/internal.ts)
#   4. dsh-app-boot 补丁 — 0.3.x 的 profile 解析 (internalModules) 只走
#      node-addon-require-builtin, 没有 --expose-internals 回退; 该 addon 的
#      getter 特征匹配在 nixpkgs 的 node 上失败 ("no-getter"). 在构建期补上与
#      cordis-plugin-loader 相同的 --expose-internals 优先通道
#
# 契约:
# - 运行时依赖闭包 = npm 闭包 + nodejs + landlock 静态二进制 (无动态链接)
# - macOS: 沙箱走系统的 seatbelt (`/usr/bin/sandbox-exec`, 按 PATH 查找),
#   wrapper 以 --suffix 兜底追加 /usr/bin; landlock 二进制在 darwin 闭包中不存在
# - dsh 运行时经 $DSH_HOME (默认 ~/.dsh) 读写 profile — 用户数据, 不进 store
# - koffi 的 install 脚本被跳过是安全的: dsh 中 koffi 仅被 win32 代码路径
#   引用, Linux/macOS 上是死代码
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

    # 产物: build/Release/pty.node; macOS 另有 build/Release/spawn-helper
    # (unixTerminal.js 以 pty.node 所在目录查找 spawn-helper)
    test -f build/Release/pty.node \
      || { echo "ERROR: node-pty pty.node was not built"; exit 1; }
  ''
  + lib.optionalString stdenv.hostPlatform.isDarwin ''
    test -x build/Release/spawn-helper \
      || { echo "ERROR: node-pty spawn-helper was not built"; exit 1; }
  ''
  + ''

    # ── 3. dsh-app-boot: 为 internalModules 补 --expose-internals 通道 ────
    # (--replace-fail: 上游改写这段时构建报错, 提醒复核补丁是否仍需要)
    cd "$out/lib/dsh/node_modules/@deepseek-ai/dsh-app-boot/lib"
    for f in index.js worker/profile-resolution-bootstrap.js; do
      substituteInPlace "$f" --replace-fail \
        'const addon = createRequire(import.meta.url)("node-addon-require-builtin");' \
        'const addon = process.execArgv.includes("--expose-internals") ? { requireBuiltin: createRequire(import.meta.url) } : createRequire(import.meta.url)("node-addon-require-builtin");'
    done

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
      }" \
      ${lib.optionalString stdenv.hostPlatform.isDarwin ''--suffix PATH : /usr/bin''}

    runHook postInstall
  '';

  # 闭包主体是 JS/JSON; strip 对其无意义且耗时
  dontStrip = true;

  # 单独构建闭包以刷新 hash: nix build .#dsh.closure
  passthru = { inherit closure; };

  meta = {
    description = "DeepSeek Harness (dsh) — agent harness by DeepSeek AI (npm release packaging)";
    homepage = "https://github.com/deepseek-ai/deepseek-harness";
    license = lib.licenses.mit;
    mainProgram = "dsh";
    # Linux: landlock 预编译二进制只覆盖 x64/arm64; macOS: 系统 seatbelt
    platforms = [
      "x86_64-linux"
      "aarch64-linux"
      "aarch64-darwin"
    ];
  };
}
