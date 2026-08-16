# npm-closure.nix — Fixed-output derivation: the pinned npm dependency closure of @deepseek-ai/dsh.
#
# 职责边界: 只负责把 `npmDir` (package.json + package-lock.json) 声明的闭包
# 从 registry 下载成一棵 `node_modules` 树 (`--ignore-scripts`, 不执行任何
# 生命周期脚本 — 唯一需要编译的 node-pty 由上层 derivation 在沙箱内处理).
#
# 契约:
# - 输入: npmDir (flake 内 ./npm 目录), pname/version (用于命名), cpu
#   (目标架构: x64 / arm64 — npm ci 用 --os/--cpu 显式过滤 optional 平台包,
#   使闭包内容不依赖构建主机架构, 从根本上保证 per-cpu FOD 可交叉声明)
# - 输出: $out/node_modules — 由 lockfile 完整性校验的字节级确定性闭包
# - 更新流程: 改 npm/package.json 的版本 pin → 重新生成 lock → 刷新 hash
#   (置空 → 构建报 got: sha256-xxx → 回填; per-cpu 各一个 hash)
{
  lib,
  stdenv,
  nodejs,
}:
{
  pname,
  version,
  npmDir,
  cpu,
  hash,
}:
stdenv.mkDerivation {
  name = "${pname}-${version}-npm-closure";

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
    # 过滤, 而非按构建主机 — 同一份 lock 在不同 cpu 参数下产出不同的确定性闭包.
    npm ci --ignore-scripts --loglevel=error \
      --os=linux --cpu=${cpu}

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
