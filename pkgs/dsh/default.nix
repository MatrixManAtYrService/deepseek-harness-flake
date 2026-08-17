# default.nix (pkgs/dsh/) — dsh 包族的组装入口.
#
# 职责边界: 接线 fetcher 与构建, 把 nix system 映射到 npm cpu 与对应闭包
# hash; 版本 SSOT 是仓库根 npm/package.json (eval 期读取, 无双写). 上游
# 版本前进时只改 npm/package.json, 再刷新下方对应 cpu 的 closureHash.
{
  pkgs,
}:
let
  npmClosure = import ./npm-closure.nix { inherit (pkgs) lib stdenv nodejs; };
  dshPackage = import ./dsh.nix {
    inherit (pkgs)
      lib
      stdenv
      makeWrapper
      nodejs
      python3
      pnpm
      ;
  };

  # 版本 SSOT: npm/package.json 中 @deepseek-ai/dsh 的 pin
  npmDir = ../../npm;
  version =
    (builtins.fromJSON (builtins.readFile (npmDir + "/package.json"))).dependencies."@deepseek-ai/dsh";

  # per-cpu npm 闭包 hash — 升级上游后置空 → nix build 报 got: sha256-xxx → 回填.
  # (x64 与 arm64 的 optional 平台包不同, hash 必然不同; lockless 模式下
  # hash 即 lockfile — 它锁定整个 semver 解析快照)
  closureHash = {
    x64 = "sha256-QpFz2DZiydJ7G+6dz37ipAHQblydBuA4MW5kRBduTs4=";
    arm64 = "";
  };

  # nix system → npm cpu
  cpuOf = {
    x86_64-linux = "x64";
    aarch64-linux = "arm64";
  };
in
{
  # per-system 包工厂: flake.nix 以 `dshPkgs.dsh system` 求值
  dsh =
    system:
    let
      cpu = cpuOf.${system} or (throw "dsh flake: unsupported system ${system}");
    in
    dshPackage {
      pname = "dsh";
      inherit version;
      closure = npmClosure {
        pname = "dsh";
        inherit version npmDir cpu;
        hash = closureHash.${cpu};
      };
    };
}
