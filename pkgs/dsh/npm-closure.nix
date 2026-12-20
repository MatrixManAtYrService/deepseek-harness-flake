# npm-closure.nix — Fixed-output derivation: the npm dependency closure of @deepseek-ai/dsh.
#
# 职责边界: 只负责把 `npmDir` (package.json) 声明的闭包从 registry 下载成一棵
# `node_modules` 树 (`--ignore-scripts`, 不执行任何生命周期脚本 — 唯一需要
# 编译的 node-pty 由上层 derivation 在沙箱内处理).
#
# lockless 设计 (仓库不维护 package-lock.json):
# - 输入只有 package.json 的精确版本 pin (如 "0.1.0-rc.6"), 无 range —
#   闭包的 semver 解析发生在本 FOD 沙箱内 (npm install), 其结果由
#   outputHash **整体锁定**: 任何传递依赖的任何版本漂移都会导致 hash
#   mismatch, 构建失败. 即 FOD hash 承担了 lockfile 的职责, 仓库无需
#   维护数百 KB 的 lock 文件.
# - 实验依据: 同 pin 两次独立安装 (隔离 cache) 产出字节级一致的
#   node_modules 树 — npm 解析是 registry 快照 + 确定性算法, 时点可复现
#   (这是 FOD hash 可用的前提).
# - 代价是跨时可复现性: 无 substituter 的 from-scratch 重建会在沙箱内
#   重新解析当前 registry, 自 hash 记录后任何传递依赖在 semver 范围内
#   发布新版本都会 hash mismatch (fail-closed, 非静默漂移), 需人工刷新
#   hash. 缓解: 把 FOD 推到自建 binary cache, 或接受偶发刷新.
#
# 契约:
# - 输入: npmDir (flake 内 ./npm 目录), pname/version (用于命名), os/cpu
#   (目标平台: linux / darwin, x64 / arm64 — npm install 用 --os/--cpu 显式
#   过滤 optional 平台包, 使闭包内容不依赖构建主机平台)
# - 输出: $out/node_modules — 由 outputHash 校验的确定性闭包
# - 更新流程: 改 npm/package.json 的版本 pin → 置空 default.nix 中对应
#   平台的 hash → 构建报 got: sha256-xxx → 回填; 每个 os-cpu 各一个 hash
{
  lib,
  stdenv,
  nodejs,
}:
{
  pname,
  version,
  npmDir,
  os,
  cpu,
  hash,
}:
stdenv.mkDerivation {
  name = "${pname}-${version}-${os}-${cpu}-npm-closure";

  src = npmDir;

  nativeBuildInputs = [ nodejs ];

  # FOD: 沙箱内允许访问网络 (npm registry); 代理变量按 nixpkgs fetcher 惯例透传.
  impureEnvVars = lib.fetchers.proxyImpureEnvVars;

  buildPhase = ''
    runHook preBuild

    export HOME="$TMPDIR/npm-home"
    export npm_config_cache="$TMPDIR/npm-cache"
    export npm_config_update_notifier=false
    export npm_config_fund=false
    export npm_config_audit=false
    export npm_config_progress=false

    # --os/--cpu: optional 平台包 (landlock-run/koffi/sharp 等) 按目标架构
    # 过滤, 而非按构建主机 — 同一份 pin 在不同 os/cpu 参数下产出不同的确定性闭包.
    npm install --ignore-scripts --loglevel=error \
      --os=${os} --cpu=${cpu}

    runHook postBuild
  '';

  installPhase = ''
    runHook preInstall
    mkdir -p "$out"
    cp -a node_modules "$out/node_modules"
    runHook postInstall
  '';

  # fixup (patchShebangs/strip) 会向输出注入 store 路径引用, 违反 FOD 约束.
  dontFixup = true;

  outputHashMode = "recursive";
  outputHashAlgo = "sha256";
  outputHash = hash;
}
